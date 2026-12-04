import ArgumentParser
import EngramKit
import EngramModels
import Foundation
import Lattice

@main
struct EngramDaemon: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "memory-sync",
        abstract: "Engram sync daemon — relays memory changes to the cloud via WSS.",
        subcommands: [ExposeCommand.self, GroupsCommand.self,
                      WhoamiCommand.self, AcceptInviteCommand.self,
                      CompactServerHistoryCommand.self,
                      MigrateEmbeddingsCommand.self,
                      RepairAuditCommand.self]
    )

    @Option(name: .long, help: "Lattice log level: off, error, warning, info, debug")
    var logLevel: String?

    @Option(name: .long, help: "Sync server endpoint (default: https://engramdb.io)")
    var endpoint: String?

    @Flag(name: .long, help: "Nuclear compaction: wipe all sync state and re-sync from scratch")
    var nuclearCompact: Bool = false

    func run() async throws {
        // Route the sync engine's own diagnostics into the daemon log (B5).
        // During the Aug 2026 audit-explosion incident the core emitted the
        // warning that would have named the problem outright — "upload floor
        // stalled below audit id N for >5min" — and it went to a stderr
        // nobody was reading, while the daemon log showed only healthy-
        // looking upload counters. Warnings and errors now land in the same
        // file as everything else the daemon says; --log-level still opts
        // into the noisier levels.
        openDaemonLogForLattice()
        Lattice.setLogLevel(.warn)
        if let logLevel {
            switch logLevel.lowercased() {
            case "debug": Lattice.setLogLevel(.debug)
            case "info": Lattice.setLogLevel(.info)
            case "warn", "warning": Lattice.setLogLevel(.warn)
            case "error": Lattice.setLogLevel(.error)
            case "off": Lattice.setLogLevel(.off)
            default: log("Unknown log level '\(logLevel)', using default")
            }
        }

        let claudeDir = NSHomeDirectory() + "/.claude"

        // 1. Acquire process-level flock — only one daemon instance at a time
        let lockPath = claudeDir + "/engram-sync.lock"
        let lockFd = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard lockFd >= 0 else {
            log("Failed to open lock file: \(lockPath)")
            throw ExitCode.failure
        }
        guard flock(lockFd, LOCK_EX | LOCK_NB) == 0 else {
            log("Another sync daemon is already running, exiting.")
            close(lockFd)
            throw ExitCode.success
        }

        // 2. Read auth credentials — with retry. The daemon is commonly
        // launched (by launchd, at login) BEFORE the user signs in via the
        // Visualizer, so an immediate success-exit here meant the daemon
        // stayed dead until the next login even after sign-in. Poll the
        // keychain for up to 10 minutes (20 × 30s) before giving up.
        var credentials: SyncCredentials?
        let credRetryLimit = 20
        credentialPoll: for attempt in 0..<credRetryLimit {
            switch readCredentials(claudeDir: claudeDir, endpointOverride: endpoint) {
            case .found(let c):
                credentials = c
                break credentialPoll

            case .timedOut:
                // A wedged keychain read is NOT "not signed in yet". The
                // blocked thread can never be reclaimed (SecItemCopyMatching
                // is not cancellable), so retrying would leak one stuck
                // thread per attempt across ten minutes and still never
                // produce a token. Diagnose loudly, publish a state the
                // visualizer can render, and exit NON-ZERO so launchd
                // restarts us on its ThrottleInterval backoff instead of
                // leaving a silent zombie process behind.
                log("Keychain read BLOCKED. \(keychainBlockedDiagnostic())")
                DaemonStatus.write(state: "keychain_blocked",
                                   detail: keychainBlockedSummary)
                flock(lockFd, LOCK_UN)
                close(lockFd)
                throw ExitCode.failure

            case .notFound:
                if attempt == 0 {
                    DaemonStatus.write(state: "waiting_for_auth",
                                       detail: "No credentials yet — sign in via the Visualizer.")
                    log("No auth credentials found — polling keychain (up to 10 min)...")
                }
                sleep(30)
            }
        }
        guard let credentials else {
            log("No auth credentials after \(credRetryLimit) attempts. Exiting; relaunch after sign-in.")
            DaemonStatus.write(state: "stopped", detail: "No credentials after 10 min.")
            flock(lockFd, LOCK_UN)
            close(lockFd)
            throw ExitCode.success  // Exit cleanly — launchd won't restart on successful exit
        }
        log("Auth loaded (endpoint: \(credentials.endpoint))")
        DaemonStatus.write(state: "starting", detail: "Credentials loaded.")

        // 3. Unified Sync v2 store (`memory-v2.sqlite`, Lattice 4.0.0 ScopedLattice +
        //    8,192-row bounded header-only AuditLog ring < 640 KiB).
        let dbPath = SyncService.unifiedDbPath(claudeDir: claudeDir)

        // Fetch group memberships + selfUserId FIRST so migration and Sync v2
        // scope subscriptions know `"personal:<uid>"` and `"group:<gid>"`.
        // A fetch failure falls back to cached groups.json (offline); ONLY an
        // authoritative fetch may evict departed group scopes.
        var memberships: [GroupDirectorySync.Membership] = []
        var selfUserId: UUID?
        var membershipsAuthoritative = false
        do {
            let snapshot = try await GroupDirectorySync.fetch(
                endpoint: credentials.endpoint, token: credentials.token)
            try? GroupDirectorySync.write(snapshot, claudeDir: claudeDir)
            memberships = snapshot.groups
            selfUserId = snapshot.selfUserId
            membershipsAuthoritative = true
            log("Groups: \(memberships.count) membership(s) fetched")
        } catch GroupDirectorySync.FetchError.unauthorized {
            let cached = GroupDirectory.load(from: URL(fileURLWithPath:
                (SyncService.syncedDbPath(claudeDir: claudeDir) as NSString)
                    .deletingLastPathComponent + "/groups.json"))
            memberships = (cached?.groups ?? []).map {
                GroupDirectorySync.Membership(id: $0.id, name: $0.name, parentId: $0.parentId,
                                              myRole: $0.myRole, root: $0.root ?? false)
            }
            selfUserId = cached?.selfUserId
            log("Groups: unauthorized — keeping cached directory (\(memberships.count) group(s)); NOT evicting group scopes")
        } catch {
            let cached = GroupDirectory.load(from: URL(fileURLWithPath:
                (SyncService.syncedDbPath(claudeDir: claudeDir) as NSString)
                    .deletingLastPathComponent + "/groups.json"))
            memberships = (cached?.groups ?? []).map {
                GroupDirectorySync.Membership(id: $0.id, name: $0.name, parentId: $0.parentId,
                                              myRole: $0.myRole, root: $0.root ?? false)
            }
            selfUserId = cached?.selfUserId
            log("Groups: fetch failed (\(error)) — using cached directory (\(memberships.count) group(s))")
        }

        // Non-destructive, idempotent copy-forward migration from legacy
        // `memory.sqlite` / `sync/memory-synced.sqlite` / `sync/group-*.sqlite`
        // into `memory-v2.sqlite` (legacy files stay strictly read-only/untouched).
        do {
            let report = try EngramV2Migrator.migrateIfNeeded(
                claudeDir: claudeDir,
                userId: selfUserId,
                migration: engramMigrations,
                log: log
            )
            if report.status == .migrated {
                log("Migrated legacy stores -> memory-v2.sqlite: \(report.memoriesCopied) memories, \(report.edgesCopied) edges, scopes=\(report.scopesPopulated)")
            }
        } catch {
            log("Legacy -> memory-v2.sqlite migration failed: \(error)")
            flock(lockFd, LOCK_UN)
            close(lockFd)
            throw ExitCode.failure
        }

        if nuclearCompact {
            log("Nuclear compaction: resetting Sync v2 watermarks & vacuuming memory-v2.sqlite...")
            do {
                let compactLattice = try EngramUnifiedStore.open(
                    fileURL: URL(fileURLWithPath: dbPath),
                    migration: engramMigrations
                )
                compactLattice.forceCompactHistory()
                compactLattice.vacuum()
                compactLattice.checkpoint()
                compactLattice.close()
                log("Nuclear compaction complete")
            } catch {
                log("Failed to open database for compaction: \(error)")
                flock(lockFd, LOCK_UN)
                close(lockFd)
                throw ExitCode.failure
            }
        }

        // Personal entitlement decides whether `"personal:<uid>"` is subscribed.
        let personalSyncEnabled = await GroupDirectorySync.fetchPersonalSyncEnabled(
            endpoint: credentials.endpoint, token: credentials.token) ?? true

        if !personalSyncEnabled && memberships.isEmpty {
            do {
                let sweepLattice = try EngramUnifiedStore.open(
                    fileURL: URL(fileURLWithPath: dbPath),
                    migration: engramMigrations
                )
                let report = try await EmbeddingMigration.runIfNeeded(on: sweepLattice, log: log)
                if report.reembedded > 0 {
                    log("Embedding migration (idle path): re-embedded \(report.reembedded) memories")
                }
                sweepLattice.close()
            } catch {
                log("Embedding migration (idle path) failed (will retry next start): \(error)")
            }
            log("No personal subscription and no group memberships — idling until entitlements change")
            DaemonStatus.write(state: "idle",
                               detail: "No active subscription or group membership.")
            while true {
                sleep(300)
                let groupsNow = (try? await GroupDirectorySync.fetch(
                    endpoint: credentials.endpoint, token: credentials.token))?.groups ?? []
                let personalNow = await GroupDirectorySync.fetchPersonalSyncEnabled(
                    endpoint: credentials.endpoint, token: credentials.token) ?? false
                if personalNow || !groupsNow.isEmpty {
                    log("Entitlements changed (personal: \(personalNow), groups: \(groupsNow.count)) — restarting")
                    flock(lockFd, LOCK_UN)
                    close(lockFd)
                    Darwin.exit(1)
                }
            }
        }
        if !personalSyncEnabled {
            log("Personal sync disabled (no active personal subscription) — running GROUP-ONLY with \(memberships.count) scope(s)")
        }

        // 4. Open ONE unified `memory-v2.sqlite` (`localHistory: .boundedHeaderRing(maxRows: 8_192)`).
        let unifiedLattice: Lattice
        do {
            unifiedLattice = try SyncService.openUnifiedLattice(
                claudeDir: claudeDir,
                userId: selfUserId,
                migrateLegacy: false,
                log: log
            )
        } catch {
            log("Failed to open unified database at \(dbPath): \(error)")
            flock(lockFd, LOCK_UN)
            close(lockFd)
            throw ExitCode.failure
        }
        unifiedLattice.onQueryError { message in
            log("unified query failed (degraded to empty result): \(message)")
        }

        // 4b. Embedding-space convergence across all scopes in ONE sweep.
        do {
            let report = try await EmbeddingMigration.runIfNeeded(on: unifiedLattice, log: log)
            if report.reembedded > 0 {
                DaemonStatus.write(state: "starting",
                                   detail: "Re-embedded \(report.reembedded) memories (space v\(EmbeddingSpace.currentVersion)).")
            }
        } catch {
            log("Embedding migration failed (will retry next start): \(error)")
        }

        // 5. Evaluate per-group billing entitlements and prepare active Sync v2 scopes.
        //    `"local:private"` is NEVER subscribed on Sync v2.
        var permittedGroupIds: [UUID] = []
        var startupPermitted: [UUID: Bool] = [:]
        var groupNamesById: [UUID: String] = [:]
        for membership in memberships {
            groupNamesById[membership.id] = membership.name
            let billing = await GroupDirectorySync.fetchGroupSubscriptionStatus(
                endpoint: credentials.endpoint, token: credentials.token, groupId: membership.id)
            let permitted = GroupDirectorySync.groupSyncPermitted(status: billing)
            startupPermitted[membership.id] = permitted
            guard permitted else {
                log("Group scope SKIPPED (billing \(billing ?? "unknown")): \(membership.name)")
                DaemonStatus.writeSpoke(groupId: membership.id, name: membership.name,
                                        state: "payment_required",
                                        detail: "Team sync paused — subscription \(billing ?? "inactive")")
                continue
            }
            permittedGroupIds.append(membership.id)
            // Backstop: upsert GroupProjectMap directly into `group:<gid>` scope for exposed projects.
            if let me = selfUserId {
                let gidString = membership.id.uuidString
                let groupScoped = unifiedLattice.scoped(.group(membership.id))
                for config in unifiedLattice.objects(SyncConfig.self).snapshot()
                    where config.exposedGroups.contains(gidString) || config.exposedGroups.contains(gidString.lowercased()) {
                    GroupProjectMapWriter.upsert(into: groupScoped, me: me,
                                                 localProject: config.project) { log($0) }
                }
            }
            DaemonStatus.writeSpoke(groupId: membership.id, name: membership.name,
                                    state: billing == "past_due" ? "past_due" : "connected",
                                    detail: billing == "past_due"
                                        ? "Subscription past due — sync continues during the grace period"
                                        : nil)
        }

        // Evict departed group scopes locally (`EVICT != DELETE` — zero upstream deletes)
        // ONLY when the membership list came authoritatively from the server.
        if membershipsAuthoritative {
            do {
                let evicted = try EngramScopeManager.evictDepartedGroups(
                    activeGroupIds: Set(memberships.map(\.id)),
                    in: unifiedLattice
                )
                for (gid, result) in evicted {
                    log("Evicted departed group scope group:\(gid.uuidString.lowercased()) (\(result.totalRowsDeleted) local rows)")
                }
            } catch {
                log("Failed to evict departed group scopes: \(error)")
            }
        } else {
            log("Skipping departed group eviction — membership list is cached, not authoritative")
        }

        // Reconcile any pending SyncConfig scope assignments before connecting Sync v2.
        if let moved = try? EngramScopeManager.reconcileAllScopes(in: unifiedLattice, userId: selfUserId), moved > 0 {
            log("Reconciled \(moved) memory scope assignment(s) before Sync v2 connect")
        }

        // 6. Wire Sync v2 callbacks & enable binary Sync v2 (`lattice.sync.v2`)
        //    over ONE multiplexed WebSocket (`/sync/v2`).
        let groupNamesSnapshot = groupNamesById
        unifiedLattice.onSyncV2Error { error in
            log("Sync v2 error: \(error)")
            DaemonStatus.write(state: "error", detail: error)
        }
        unifiedLattice.onSyncV2StateChange { state in
            log("Sync v2 state: \(state)")
            switch state {
            case .ready:
                DaemonStatus.write(state: "connected", detail: nil, didSync: true)
            case .connecting, .awaitingHelloAck:
                DaemonStatus.write(state: "starting", detail: "Connecting Sync v2...")
            case .disconnected, .closing, .closed:
                DaemonStatus.write(state: "disconnected", detail: nil)
            }
        }
        unifiedLattice.onSyncV2ScopeState { event in
            log("Sync v2 scope \(event.scopeKey): status=\(event.status) seq=\(event.watermarkSeq) \(event.errorMessage)")
            if case .group(let gid) = EngramScope(key: event.scopeKey) {
                let name = groupNamesSnapshot[gid] ?? gid.uuidString
                let state = event.status.isDenied ? "error" : "connected"
                let detail = event.errorMessage.isEmpty ? nil : event.errorMessage
                DaemonStatus.writeSpoke(groupId: gid, name: name, state: state, detail: detail)
            }
        }

        let clientId = "engram-daemon-\(Host.current().localizedName ?? "mac")"
        do {
            try SyncService.enableUnifiedSyncV2(
                on: unifiedLattice,
                endpoint: credentials.syncV2Endpoint,
                authToken: credentials.token,
                clientId: clientId,
                userId: selfUserId,
                personalSyncEnabled: personalSyncEnabled,
                permittedGroupIds: permittedGroupIds
            )
            let scopes = SyncService.initialSyncV2Scopes(
                userId: selfUserId,
                personalSyncEnabled: personalSyncEnabled,
                permittedGroupIds: permittedGroupIds
            )
            log("Sync v2 enabled (endpoint: \(credentials.syncV2Endpoint), db: \(dbPath), scopes: \(scopes.joined(separator: ", ")))")
        } catch {
            log("Failed to enable Sync v2: \(error)")
            flock(lockFd, LOCK_UN)
            close(lockFd)
            throw ExitCode.failure
        }

        // 7. Observe SyncConfig changes — reconcile `scopeKey` moves dynamically.
        let observedUserId = selfUserId
        let unifiedRef = unifiedLattice.sendableReference
        let syncConfigObserver = unifiedLattice.observe(SyncConfig.self) { _ in
            guard let lattice = unifiedRef.resolve() else { return }
            do {
                let moved = try EngramScopeManager.reconcileAllScopes(in: lattice, userId: observedUserId)
                if moved > 0 {
                    log("SyncConfig changed — moved \(moved) memory row(s) across scopes")
                }
            } catch {
                log("SyncConfig scope reconciliation failed: \(error)")
            }
        }

        // 8. Dynamic membership poll — subscribes new groups (and deferred personal
        //    scope if booted offline with selfUserId == nil), unsubscribes billing-paused
        //    groups, and evicts departed groups IN PLACE over Sync v2 (zero process restart).
        startMembershipPoll(claudeDir: claudeDir,
                            credentials: credentials,
                            unifiedRef: unifiedRef,
                            personalSyncEnabled: personalSyncEnabled,
                            subscribedPersonalUserId: personalSyncEnabled ? selfUserId : nil,
                            knownGroupIds: Set(memberships.map(\.id)),
                            startupPermitted: startupPermitted)

        // Handle graceful shutdown
        signal(SIGTERM, SIG_IGN)
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler {
            log("SIGTERM received, shutting down...")
            try? unifiedRef.resolve()?.disableSyncV2()
            DaemonStatus.write(state: "stopped", detail: "SIGTERM")
            flock(lockFd, LOCK_UN)
            close(lockFd)
            Darwin.exit(0)
        }
        termSource.resume()

        signal(SIGINT, SIG_IGN)
        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSource.setEventHandler {
            log("SIGINT received, shutting down...")
            try? unifiedRef.resolve()?.disableSyncV2()
            flock(lockFd, LOCK_UN)
            close(lockFd)
            Darwin.exit(0)
        }
        intSource.resume()

        // 9. File watchdog — detect if unified memory-v2.sqlite is deleted/renamed and restart
        let watchdogFd = Darwin.open(dbPath, O_RDONLY)
        if watchdogFd >= 0 {
            let watchdog = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: watchdogFd,
                eventMask: [.delete, .rename],
                queue: .main
            )
            watchdog.setEventHandler {
                let events = watchdog.data
                if events.contains(.delete) || events.contains(.rename) {
                    log("CRITICAL: Unified memory-v2.sqlite was deleted/renamed — restarting daemon")
                    DaemonStatus.write(state: "restarting", detail: "unified DB deleted")
                    Darwin.close(watchdogFd)
                    flock(lockFd, LOCK_UN)
                    Darwin.close(lockFd)
                    Darwin.exit(1)
                }
            }
            watchdog.setCancelHandler {
                Darwin.close(watchdogFd)
            }
            watchdog.resume()
        } else {
            log("Warning: Could not open unified DB for file monitoring")
        }

        log("Sync v2 daemon running (PID \(ProcessInfo.processInfo.processIdentifier))")
        DaemonStatus.write(state: "running",
                           detail: "PID \(ProcessInfo.processInfo.processIdentifier)")

        // 10. Sit forever — bounded header ring keeps AuditLog < 640 KiB forever;
        //     hourly pass only runs bounded WAL checkpoint + pinned-WAL self-diagnosis.
        while true {
            try await Task.sleep(for: .seconds(3600))
            withExtendedLifetime(syncConfigObserver) {}
            _ = unifiedLattice.checkpointBounded()
            diagnoseWalPinned(dbPath: dbPath)
        }
    }
}

// MARK: - WAL Self-Diagnosis

/// A WAL past 1GB whose `nBackfill` sits far below `mxFrame` means the
/// hourly checkpoints are NOT reclaiming frames: some process is pinning a
/// read mark the checkpointer cannot pass (orphaned read keepers in idle
/// MCP/hook processes held the hub WAL at 16GB, twice). The wal-index
/// header read is two file reads of the `-shm` — no SQLite API, no locks —
/// so this is safe to run on every hourly pass. When pinned, log a LOUD
/// warn naming the WAL size, the backfill lag, and every PID `lsof` sees
/// holding the database, and surface the same summary on DaemonStatus.
private func diagnoseWalPinned(dbPath: String) {
    let walSizeThreshold: UInt64 = 1 << 30  // 1GB
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: dbPath + "-wal"),
          let walSize = (attrs[.size] as? NSNumber)?.uint64Value,
          walSize > walSizeThreshold else {
        DaemonStatus.setWalWarning(nil)
        return
    }
    guard let snapshot = WalIndex.read(shmPath: dbPath + "-shm") else {
        // Missing/short/unstable header (a writer mid-update): not a
        // verdict either way — keep any prior warning and retry next pass.
        log("WAL diagnosis: WAL is \(walSize >> 20)MB but the -shm header was unreadable — retrying next pass")
        return
    }
    // "Far below": less than half the WAL backfilled. A healthy WAL sits at
    // nBackfill == mxFrame moments after every checkpoint; a pinned one
    // stalls while mxFrame keeps climbing.
    guard snapshot.mxFrame > 0, snapshot.nBackfill < snapshot.mxFrame / 2 else {
        DaemonStatus.setWalWarning(nil)
        return
    }
    let holders = lsofPids(dbPath: dbPath)
    let summary = "hub WAL pinned: \(walSize >> 20)MB, nBackfill \(snapshot.nBackfill)/\(snapshot.mxFrame) frames"
        + " — a reader is holding a WAL read mark checkpoints cannot pass; holder PIDs: "
        + (holders.isEmpty ? "none visible to lsof" : holders.joined(separator: ", "))
    log("WARN: \(summary)")
    DaemonStatus.setWalWarning(summary)
}

/// PIDs holding the database open (main file, `-wal`, or `-shm`), via
/// `lsof -t`. Best-effort: an lsof failure just means an empty list.
private func lsofPids(dbPath: String) -> [String] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    process.arguments = ["-t", dbPath, dbPath + "-wal", dbPath + "-shm"]
    let stdout = Pipe()
    process.standardOutput = stdout
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return [] }
    process.waitUntilExit()
    let text = String(data: stdout.fileHandleForReading.readDataToEndOfFile(),
                      encoding: .utf8) ?? ""
    let pids = Set(text.split(whereSeparator: \.isNewline).map(String.init))
    return pids.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
}

// MARK: - Daemon Status File

/// Health surface for the Visualizer / user: a small JSON file the daemon
/// updates on every state transition. Content-based (not just "is the process
/// alive") so the UI can distinguish waiting-for-auth from connected-and-idle
/// from error. Best-effort — a failed write never affects sync.
enum DaemonStatus {
    private static let path = NSHomeDirectory() + "/.claude/sync-daemon-status.json"
    // lastSyncAt is sticky across writes that don't themselves sync.
    // Guarded by `lock` on every access, so the unsafe global is sound.
    nonisolated(unsafe) private static var lastSyncAt: String?
    private static let lock = NSLock()

    /// Per-group spoke state, surfaced to the visualizer's sidebar.
    /// `payment_required` is a first-class state, distinct from `error`:
    /// the UI renders it as a billing banner (with a checkout link for
    /// owners), never as a red failure.
    nonisolated(unsafe) private static var spokes: [String: [String: Any]] = [:]

    static func writeSpoke(groupId: UUID, name: String, state: String, detail: String? = nil) {
        lock.lock()
        var entry: [String: Any] = ["name": name, "state": state]
        if let detail { entry["detail"] = detail }
        spokes[groupId.uuidString] = entry
        lock.unlock()
        // Re-publish so the change lands in the file immediately; the
        // top-level state is unchanged by a per-spoke update.
        write(state: lastKnownState ?? "connected", detail: lastKnownDetail)
    }

    nonisolated(unsafe) private static var lastKnownState: String?
    nonisolated(unsafe) private static var lastKnownDetail: String?

    /// H4: sticky WAL-pinned warning from the hourly self-diagnosis.
    /// Present in the status file while the condition holds; cleared (and
    /// re-published) when a pass finds the WAL healthy again.
    nonisolated(unsafe) private static var walWarning: String?

    static func setWalWarning(_ warning: String?) {
        lock.lock()
        let changed = walWarning != warning
        walWarning = warning
        let state = lastKnownState
        let detail = lastKnownDetail
        lock.unlock()
        // Re-publish only on transitions — the healthy hourly pass must not
        // rewrite the file just to keep saying "no warning".
        guard changed else { return }
        write(state: state ?? "running", detail: detail)
    }

    static func write(state: String,
                      detail: String?,
                      pendingUpload: Int? = nil,
                      didSync: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        let now = ISO8601DateFormatter().string(from: Date())
        if didSync { lastSyncAt = now }
        lastKnownState = state
        lastKnownDetail = detail
        var obj: [String: Any] = [
            "state": state,
            "updatedAt": now,
            "pid": ProcessInfo.processInfo.processIdentifier,
        ]
        if let detail { obj["detail"] = detail }
        if let pendingUpload { obj["pendingUpload"] = pendingUpload }
        if let lastSyncAt { obj["lastSyncAt"] = lastSyncAt }
        if let walWarning { obj["walWarning"] = walWarning }
        if !spokes.isEmpty { obj["groups"] = spokes }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: [.atomic])
    }
}

// MARK: - Credential Loading

struct SyncCredentials {
    let token: String
    let endpoint: String
    /// ws(s):// base — group channels append /sync/group/<id>.
    var httpBase: URL {
        let ws = endpoint
            .replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        return URL(string: ws)!
    }
    var wssEndpoint: URL {
        let ws = endpoint
            .replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        return URL(string: "\(ws)/sync")!
    }
    var syncV2Endpoint: URL {
        SyncService.syncV2Endpoint(from: endpoint)
    }
}

/// Outcome of a bounded Keychain read.
///
/// `.timedOut` is deliberately NOT collapsed into `.notFound`: the daemon's
/// startup poll waits ten minutes for a sign-in, and reading a wedged
/// keychain as "no token yet" would spin up twenty permanently-blocked
/// threads and still end in the same nothing. See `keychainLoad`.
enum KeychainReadResult {
    case found(String)
    case notFound
    case timedOut
}

/// Same three states, one level up.
enum CredentialsResult {
    case found(SyncCredentials)
    case notFound
    case timedOut
}

/// How long the daemon waits for securityd before declaring the read wedged.
/// Unattended: nobody can answer an authorization prompt, so a read that
/// hasn't returned by now never will.
let keychainReadDeadline: TimeInterval = 10

/// Interactive subcommands (`whoami`, `accept-invite`, …) run in a real UI
/// session where the authorization prompt CAN appear — leave a human time to
/// click Allow rather than bailing out from under them.
let keychainInteractiveDeadline: TimeInterval = 60

func readCredentials(claudeDir: String, endpointOverride: String?,
                     timeout: TimeInterval = keychainReadDeadline) -> CredentialsResult {
    switch keychainLoad(service: "io.engram.app", account: "auth_token", timeout: timeout) {
    case .found(let token):
        let endpoint = endpointOverride ?? "https://engramdb.io"
        return .found(SyncCredentials(token: token, endpoint: endpoint))
    case .notFound:
        return .notFound
    case .timedOut:
        return .timedOut
    }
}

/// One line for the status file / sidebar, which truncates hard.
let keychainBlockedSummary =
    "Keychain read blocked — code signature vs. keychain ACL mismatch. Reinstall from the signed DMG."

/// The full story, for the log — this failure mode is invisible otherwise.
func keychainBlockedDiagnostic() -> String {
    let binary = ProcessInfo.processInfo.arguments.first ?? "<memory-sync>"
    return """
        SecItemCopyMatching did not return within \(Int(keychainReadDeadline))s. \
        That happens when the running binary's code signature does not satisfy the ACL on the \
        keychain item: macOS wants to show an authorization prompt, and under launchd there is no \
        UI session to show it in, so the call never comes back. Likeliest cause: this daemon is an \
        ad-hoc-signed local build, or the keychain item was written by a differently-signed copy of \
        the app. Fix: reinstall from the signed DMG (or re-sign this build with the same identity), \
        or delete the 'io.engram.app' keychain item and sign in again. Inspect the signature with: \
        codesign -dv --verbose=4 \(binary)
        """
}

/// Minimal Keychain read (no dependency on KeychainHelper from Visualizer),
/// with a hard deadline.
///
/// `SecItemCopyMatching` is a synchronous, NON-CANCELLABLE mach round-trip to
/// securityd. If the item's ACL doesn't accept our code signature, securityd
/// waits on an interactive authorization that can never arrive under launchd,
/// and the call blocks forever. Proven live (Aug 2026) with `sample <pid>`:
/// the daemon's main thread sat in EngramDaemon.run → keychainLoad →
/// SecItemCopyMatching → mach_msg indefinitely. Process alive, no log line,
/// no sync, nothing to diagnose from — hours of debugging.
///
/// So the read runs on a detached thread and the caller waits on a bounded
/// semaphore. On timeout that thread stays blocked FOREVER — inherent, the
/// syscall cannot be cancelled — which is precisely why the caller must exit
/// the process rather than retry.
func keychainLoad(service: String, account: String,
                  timeout: TimeInterval = keychainReadDeadline) -> KeychainReadResult {
    /// Hand-off box. Written only on the reader thread, read only after the
    /// semaphore says the write happened; the lock keeps it sound even in the
    /// timeout case, where the reader may still write into an abandoned box.
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: KeychainReadResult = .notFound
        func set(_ newValue: KeychainReadResult) {
            lock.lock(); value = newValue; lock.unlock()
        }
        func get() -> KeychainReadResult {
            lock.lock(); defer { lock.unlock() }; return value
        }
    }
    let box = Box()
    let done = DispatchSemaphore(value: 0)

    let reader = Thread {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data,
           let token = String(data: data, encoding: .utf8) {
            box.set(.found(token))
        } else {
            box.set(.notFound)
        }
        done.signal()
    }
    reader.name = "io.engram.keychain-read"
    reader.start()

    guard done.wait(timeout: .now() + timeout) == .success else { return .timedOut }
    return box.get()
}

// MARK: - Dynamic Sync v2 Membership Poll

/// Polls group memberships & billing state and updates Sync v2 scope subscriptions
/// IN PLACE (`subscribe` / `unsubscribe` / `evict`) on the single unified `memory-v2.sqlite`
/// handle without restarting the daemon or juggling spoke files.
private func startMembershipPoll(
    claudeDir: String,
    credentials: SyncCredentials,
    unifiedRef: LatticeThreadSafeReference,
    personalSyncEnabled: Bool,
    subscribedPersonalUserId initialPersonalUserId: UUID?,
    knownGroupIds initialGroupIds: Set<UUID>,
    startupPermitted initialPermitted: [UUID: Bool]
) {
    Task.detached {
        var knownGroupIds = initialGroupIds
        var permittedMap = initialPermitted
        var subscribedPersonalUserId = initialPersonalUserId

        while true {
            var slept = 0
            while slept < 300 {
                try? await Task.sleep(for: .seconds(5))
                slept += 5
                if GroupDirectorySync.consumeRefreshRequest(claudeDir: claudeDir) {
                    log("Groups: refresh requested by the app")
                    break
                }
            }

            do {
                let snapshot = try await GroupDirectorySync.fetch(
                    endpoint: credentials.endpoint, token: credentials.token)
                try? GroupDirectorySync.write(snapshot, claudeDir: claudeDir)
                guard let lattice = unifiedRef.resolve() else { continue }

                // If the daemon booted offline with selfUserId == nil, subscribe the
                // personal scope as soon as the authoritative directory resolves it.
                if personalSyncEnabled,
                   subscribedPersonalUserId == nil,
                   let resolvedUserId = snapshot.selfUserId {
                    let personalScopeKey = EngramScope.personal(resolvedUserId).key
                    do {
                        _ = try? EngramScopeManager.reconcileAllScopes(in: lattice, userId: resolvedUserId)
                        try lattice.subscribe(scope: personalScopeKey)
                        subscribedPersonalUserId = resolvedUserId
                        log("Subscribed deferred personal scope \(personalScopeKey)")
                    } catch {
                        log("Failed to subscribe personal scope \(personalScopeKey): \(error)")
                    }
                }

                let currentIds = Set(snapshot.groups.map(\.id))
                let addedIds = currentIds.subtracting(knownGroupIds)
                let removedIds = knownGroupIds.subtracting(currentIds)

                // Evict departed groups locally (`EVICT != DELETE`).
                for gid in removedIds {
                    do {
                        let evicted = try lattice.evict(scopeKey: EngramScope.group(gid).key)
                        log("Group membership ended — evicted local scope group:\(gid.uuidString.lowercased()) (\(evicted.totalRowsDeleted) rows)")
                    } catch {
                        log("Failed to evict departed group scope \(gid.uuidString): \(error)")
                    }
                    permittedMap.removeValue(forKey: gid)
                }

                // Subscribe newly added or newly permitted groups; unsubscribe lapsed ones.
                for membership in snapshot.groups {
                    let billing = await GroupDirectorySync.fetchGroupSubscriptionStatus(
                        endpoint: credentials.endpoint, token: credentials.token,
                        groupId: membership.id)
                    let permitted = GroupDirectorySync.groupSyncPermitted(status: billing)
                    let wasPermitted = permittedMap[membership.id] ?? false
                    let scopeKey = EngramScope.group(membership.id).key

                    if permitted && (!wasPermitted || addedIds.contains(membership.id)) {
                        do {
                            try lattice.subscribe(scope: scopeKey)
                            log("Subscribed group scope \(scopeKey) (\(membership.name))")
                            DaemonStatus.writeSpoke(groupId: membership.id, name: membership.name,
                                                    state: billing == "past_due" ? "past_due" : "connected",
                                                    detail: billing == "past_due"
                                                        ? "Subscription past due — sync continues during the grace period"
                                                        : nil)
                        } catch {
                            log("Failed to subscribe group scope \(scopeKey): \(error)")
                        }
                    } else if !permitted && wasPermitted {
                        try? lattice.unsubscribe(scope: scopeKey)
                        log("Unsubscribed group scope \(scopeKey) (billing \(billing ?? "inactive"))")
                        DaemonStatus.writeSpoke(groupId: membership.id, name: membership.name,
                                                state: "payment_required",
                                                detail: "Team sync paused — subscription \(billing ?? "inactive")")
                    } else if !permitted {
                        DaemonStatus.writeSpoke(groupId: membership.id, name: membership.name,
                                                state: "payment_required",
                                                detail: "Team sync paused — subscription \(billing ?? "inactive")")
                    }
                    permittedMap[membership.id] = permitted
                }
                knownGroupIds = currentIds
            } catch GroupDirectorySync.FetchError.unauthorized {
                log("Groups: poll unauthorized — leaving membership set unchanged")
            } catch {
                log("Groups: poll failed (\(error)) — retrying next cycle")
            }
        }
    }
}

// MARK: - Logging

/// Point LatticeCore's C++ logger at the daemon log file (B5).
///
/// The core logs through a `FILE*`; the handle is deliberately leaked for the
/// process lifetime — it must outlive every sync thread that writes through
/// it, and the daemon's exit paths are not the only way this process dies.
/// Append mode so it interleaves with `log(_:)`'s own writes rather than
/// truncating them.
private func openDaemonLogForLattice() {
    let logPath = NSHomeDirectory() + "/.claude/sync-daemon.log"
    guard let handle = fopen(logPath, "a") else { return }
    setvbuf(handle, nil, _IOLBF, 0)  // line-buffered: warnings appear as they happen
    Lattice.setLogFile(handle)
}

private func log(_ message: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    let line = "[\(ts)] \(message)\n"
    fputs(line, stderr)

    // Also append to log file
    let logPath = NSHomeDirectory() + "/.claude/sync-daemon.log"
    if let fh = FileHandle(forWritingAtPath: logPath) {
        defer { fh.closeFile() }
        fh.seekToEndOfFile()
        fh.write(Data(line.utf8))
    } else {
        FileManager.default.createFile(atPath: logPath, contents: Data(line.utf8))
    }
}
