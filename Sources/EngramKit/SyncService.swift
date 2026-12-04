import EngramModels
import Foundation
import Lattice

/// Data-layer sync logic extracted from the Visualizer's SyncManager.
/// Used by both the Visualizer and the standalone sync daemon.
public enum SyncService {

    /// Tables permitted to leave the personal relay, either for the cloud or
    /// back to the local hub. Use an explicit list even though this relay is
    /// normally opened with just these models: unregistered tables can survive
    /// a schema-subset reopen, and `nil` would upload those tables as well.
    /// Local operation identities and receipts must never become sync data.
    public static func buildPersonalRelaySyncFilter() -> Lattice.SyncFilter {
        var filter = Lattice.SyncFilter()
        filter.include(Memory.self)
        filter.include(Edge.self)
        filter.include(SyncConfig.self)
        return filter
    }

    /// Tables permitted on the group's cloud channel. Its IPC upload filter
    /// remains the narrower authored-by-me filter below; project maps belong
    /// to this group and must never pass through the personal hub.
    public static func buildGroupRelaySyncFilter() -> Lattice.SyncFilter {
        var filter = Lattice.SyncFilter()
        filter.include(Memory.self)
        filter.include(Edge.self)
        filter.include(GroupProjectMap.self)
        return filter
    }

    /// Build a SyncFilter from SyncConfig rows in the given database.
    /// Includes non-private memories for projects with `.sync` policy,
    /// edges where both endpoints match, and all SyncConfig rows.
    public static func buildSyncFilter(from lattice: Lattice) -> Lattice.SyncFilter {
        var projects: [String] = []
        for config in lattice.objects(SyncConfig.self).where({ $0.policy == .sync }) {
            projects.append(config.project)
        }
        let syncedProjects = projects

        var filter = Lattice.SyncFilter()

        if !syncedProjects.isEmpty {
            let memoryPredicate: @Sendable (Query<Memory>) -> Query<Bool> = { mem in
                return !mem.isPrivate && mem.project.in(syncedProjects)
            }
            filter.include(Memory.self, where: memoryPredicate)

            // Edges: only sync edges where both endpoints are synced memories
            filter.include(Edge.self) { edge in
                edge.sourceGlobalId.in(\Memory.globalId, where: memoryPredicate)
                    && edge.targetGlobalId.in(\Memory.globalId, where: memoryPredicate)
            }
        }
        // SyncConfig: replicate sync preferences across devices
        filter.include(SyncConfig.self)

        return filter
    }

    /// Busy timeout requested for the daemon hub and its sync connections.
    ///
    /// Match the MCP server's 2 s acquisition wait instead of inheriting
    /// Lattice's 30 s default. Core must carry this value into the dedicated
    /// WSS/IPC connections it creates; the real IPC contention fixture checks
    /// that behavior beyond the parent configuration. SQLite uses this budget
    /// for busy waits during BEGIN; it does not bound same-connection mutex
    /// admission, writer priority, lock-holding time or a whole delivery.
    /// The pinned Core retries a failed apply chunk once and
    /// acknowledges only committed entries. Cold-apply initialization runs
    /// before that chunk retry, so its failure behavior needs separate
    /// coverage from the warmed relay's BEGIN contention path.
    public static let daemonHubBusyTimeoutMs = 2_000

    /// The daemon's hub configuration: schema migrations, the per-destination
    /// IPC targets, and the interactive-parity busy timeout above.
    public static func daemonHubConfiguration(dbPath: String,
                                              ipcTargets: [Lattice.IPCSyncTarget]) -> Lattice.Configuration {
        var config = Lattice.Configuration(fileURL: URL(fileURLWithPath: dbPath), migration: engramMigrations)
        config.busyTimeoutMs = daemonHubBusyTimeoutMs
        config.ipcTargets = ipcTargets
        return config
    }

    /// Compact history before sync to reduce AuditLog entries.
    /// Uses slot-aware compaction — only deletes entries all synchronizers have confirmed.
    public static func compactBeforeSync(_ lattice: Lattice, log: (String) -> Void = { _ in }) {
        compactAndCheckpoint(lattice, context: "Startup compaction", log: log)
    }

    /// Preserve a sealed compaction failure before the next native call clears
    /// the thread-local error slot. A failed compaction returns nil, not a
    /// successful zero-row count. Lattice's -1 no-writer-slots result remains
    /// distinct; this helper never changes the compaction floor or retries it.
    @discardableResult
    public static func compactAndCheckpoint(_ lattice: Lattice, context: String,
                                             log: (String) -> Void = { _ in }) -> Int64? {
        let deleted = lattice.compactHistory()
        let compactionError = lattice.lastQueryError()
        // Keep the existing checkpoint attempt even if compaction failed.
        // Its bounded busy wait is appropriate while MCP and visualizer
        // readers are active; pinned frames can remain for a later pass.
        let checkpointed = lattice.checkpointBounded()
        let checkpointError = lattice.lastQueryError()

        if let compactionError {
            log("\(context): compaction failed: \(compactionError)")
        } else if deleted > 0 {
            log("\(context): compacted \(deleted) audit rows")
        } else if deleted < 0 {
            log("\(context): compaction skipped (no writer slots)")
        }
        if let checkpointError {
            log("\(context): bounded checkpoint failed: \(checkpointError)")
        } else if checkpointed < 0 {
            log("\(context): bounded checkpoint deferred (no frames checkpointed)")
        }
        return compactionError == nil ? deleted : nil
    }

    /// Self-heal for machines carrying the Aug 2026 audit-log explosion
    /// (4.7M rows / 11GB WAL observed). Runs at daemon startup so users
    /// who never run `memory-sync repair-audit` recover automatically:
    /// with the fixed core, compaction actually deletes (channel floors
    /// now advance), and the timestamp normalization repairs rows the old
    /// apply path minted as TEXT in the REAL column — invisible to every
    /// date-based query and to age-based compaction.
    ///
    /// Deliberately NOT vacuumed here: VACUUM needs exclusive access and
    /// only reclaims DISK; the freed pages are reused either way, so
    /// performance is restored without it. `repair-audit` (quiesced) is
    /// the tool for people who want the disk back.
    public static func healAuditLog(_ lattice: Lattice, log: (String) -> Void = { _ in }) {
        let before = lattice.objects(AuditLog.self).count
        if let error = lattice.lastQueryError() {
            log("Audit heal: could not count audit rows: \(error)")
            return
        }
        guard before > auditHealThreshold else { return }
        let normalized = lattice.normalizeAuditTimestamps()
        let normalizationError = lattice.lastQueryError()
        compactAndCheckpoint(lattice, context: "Audit heal", log: log)
        if let normalizationError {
            log("Audit heal: timestamp normalization failed: \(normalizationError)")
        } else {
            log("Audit heal: \(before) rows, normalized \(normalized) timestamps")
        }
    }

    /// Above this many audit rows, a database is carrying more history than
    /// healthy churn explains and the startup heal is worth its cost.
    /// (Healthy hubs sit in the low thousands between compactions.)
    static let auditHealThreshold = 100_000

    // MARK: - Groups (increment 3)

    /// IPC channel feeding one group's spoke. One channel per membership —
    /// they are independently filtered, which is precisely what Stage A1's
    /// per-sync_id sync set made safe.
    public static func groupChannel(_ groupId: UUID) -> String {
        "engram-group-\(groupId.uuidString)"
    }

    /// Daemon-owned spoke database for a group.
    public static func groupDbPath(claudeDir: String, groupId: UUID) -> String {
        // Reuse syncedDbPath's directory creation (700).
        let syncDir = (syncedDbPath(claudeDir: claudeDir) as NSString).deletingLastPathComponent
        return syncDir + "/group-\(groupId.uuidString).sqlite"
    }

    /// A revoked spoke is renamed rather than deleted: MCP discovery stops
    /// attaching it immediately, and the file survives for forensics.
    public static func revokedGroupDbPath(claudeDir: String, groupId: UUID) -> String {
        groupDbPath(claudeDir: claudeDir, groupId: groupId) + ".revoked"
    }

    /// Group spokes present on this machine, newest-synced first.
    ///
    /// The FILE is the feature flag: the daemon is the only writer, it
    /// renames a spoke to `.revoked` the moment a membership disappears, and
    /// reads are membership-scoped (plan decision 3), so "what spokes exist"
    /// is exactly "what groups may be read". Deliberately NOT intersected
    /// with groups.json — a stale or missing directory would silently
    /// blind every group recall, which is the failure this ordering avoids.
    ///
    /// Ordered by modification time descending so that when the attach cap
    /// bites (SQLITE_MAX_ATTACHED, risk 6) the groups that are actually
    /// moving are the ones that stay attached.
    public static func discoverGroupSpokes(claudeDir: String) -> [(groupId: UUID, path: String)] {
        let syncDir = (syncedDbPath(claudeDir: claudeDir) as NSString).deletingLastPathComponent
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: syncDir) else { return [] }
        var found: [(groupId: UUID, path: String, mtime: Date)] = []
        for name in names {
            // `.revoked` (and any other suffix) must not match: hasPrefix
            // alone would happily re-attach a quarantined spoke.
            guard name.hasPrefix("group-"), name.hasSuffix(".sqlite") else { continue }
            let idPart = String(name.dropFirst("group-".count).dropLast(".sqlite".count))
            guard let groupId = UUID(uuidString: idPart) else { continue }
            let path = syncDir + "/" + name
            let mtime = (try? fm.attributesOfItem(atPath: path)[.modificationDate] as? Date)
                .flatMap { $0 } ?? .distantPast
            found.append((groupId, path, mtime))
        }
        return found
            .sorted { $0.mtime > $1.mtime }
            .map { (groupId: $0.groupId, path: $0.path) }
    }

    /// HUB→SPOKE filter for one group channel: non-private memories of the
    /// projects this member exposed to THAT group, plus edges whose
    /// endpoints both qualify.
    ///
    /// Deliberately excludes SyncConfig (device preferences are personal,
    /// not group data) and GroupProjectMap (map rows are written straight
    /// into the spoke — see `MemoryTools`/`SyncManager`; the hub does not
    /// even carry that table).
    ///
    /// An empty exposure set yields a filter that matches NOTHING rather
    /// than everything — the difference between "this group gets nothing
    /// yet" and "this group gets your entire database".
    public static func buildGroupSyncFilter(from lattice: Lattice, groupId: UUID) -> Lattice.SyncFilter {
        let gid = groupId.uuidString
        var exposed: [String] = []
        for config in lattice.objects(SyncConfig.self) where config.exposedGroups.contains(gid) {
            exposed.append(config.project)
        }
        let exposedProjects = exposed

        var filter = Lattice.SyncFilter()
        let memoryPredicate: @Sendable (Query<Memory>) -> Query<Bool> = { mem in
            // `.in([])` is false for every row — the fail-closed empty case.
            !mem.isPrivate && mem.project.in(exposedProjects)
        }
        filter.include(Memory.self, where: memoryPredicate)
        filter.include(Edge.self) { edge in
            edge.sourceGlobalId.in(\Memory.globalId, where: memoryPredicate)
                && edge.targetGlobalId.in(\Memory.globalId, where: memoryPredicate)
        }
        return filter
    }

    /// SPOKE→HUB upload filter — the cross-group leak firewall.
    ///
    /// The hub relays indiscriminately across its channels, so without this
    /// a teammate's row arriving in group A's spoke would flow up into the
    /// hub and back down into every OTHER group whose filter matches its
    /// project. Only rows authored by ME may travel spoke→hub, which keeps
    /// teammates' edits to MY memories converging into my personal copy
    /// while their own memories stay in the group they belong to.
    ///
    /// Memory-only by design: an Edge written in the spoke may reference
    /// memories that never transit the hub, so relaying it up would create
    /// a dangling edge. Edges flow hub→spoke only. GroupProjectMap likewise
    /// never leaves the spoke.
    public static func buildSpokeToHubFilter(me: UUID) -> Lattice.SyncFilter {
        var filter = Lattice.SyncFilter()
        filter.include(Memory.self) { mem in mem.authorUserId == me }
        // Edge/GroupProjectMap intentionally absent → never uploaded.
        return filter
    }

    /// Open one group's spoke: WSS to that group's relay channel, IPC back
    /// to the hub with the authored-by-me firewall.
    ///
    /// - Parameter selfUserId: nil (signed out / directory not yet written)
    ///   makes the spoke→hub filter match NOTHING — safer than uploading
    ///   unattributed rows that could never converge back.
    public static func openGroupLattice(
        claudeDir: String,
        groupId: UUID,
        authToken: String,
        wssBase: URL,
        selfUserId: UUID?
    ) -> Lattice? {
        let dbPath = groupDbPath(claudeDir: claudeDir, groupId: groupId)
        let endpoint = wssBase
            .appendingPathComponent("sync")
            .appendingPathComponent("group")
            .appendingPathComponent(groupId.uuidString)

        var config = Lattice.Configuration(
            fileURL: URL(fileURLWithPath: dbPath),
            authorizationToken: authToken,
            wssEndpoint: endpoint,
            migration: engramMigrations,
            syncFilter: buildGroupRelaySyncFilter()
        )
        // Filter at CONFIGURATION time, not after open: a spoke that
        // connects before its filter lands would run unfiltered, which on a
        // group channel is a cross-group leak window (Stage A2).
        config.ipcTargets = [.init(
            channel: groupChannel(groupId),
            syncFilter: buildSpokeToHubFilter(
                me: selfUserId ?? UUID(uuidString: "00000000-0000-0000-0000-000000000000")!),
            // Stage A4: un-exposing a project must NOT delete rows the
            // group already has — narrowing here is bookkeeping-only and
            // the spoke stays a full mirror (reads are membership-scoped).
            narrowingEmitsRemovals: false)]
        return try? Lattice(
            Memory.self, Edge.self, GroupProjectMap.self,
            configuration: config
        )
    }

    /// Path to the synced database, in a daemon-owned subdirectory.
    /// The `sync/` directory is created with `700` permissions so only the owner
    /// can list/delete its contents, protecting against accidental deletion.
    public static func syncedDbPath(claudeDir: String) -> String {
        let syncDir = claudeDir + "/sync"
        let fm = FileManager.default
        if !fm.fileExists(atPath: syncDir) {
            try? fm.createDirectory(atPath: syncDir, withIntermediateDirectories: true)
            // 700 = owner rwx only
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: syncDir)
        }
        return syncDir + "/memory-synced.sqlite"
    }

    /// Open the synced lattice (relay endpoint) with WSS + IPC.
    ///
    /// - Parameters:
    ///   - claudeDir: Path to ~/.claude.
    ///   - authToken: WSS authorization token.
    ///   - wssEndpoint: WebSocket sync server URL.
    ///   - channel: IPC channel name (default: "engram-sync").
    /// - Returns: The opened synced Lattice, or nil on failure.
    public static func openSyncedLattice(
        claudeDir: String,
        authToken: String,
        wssEndpoint: URL,
        channel: String = "engram-sync"
    ) -> Lattice? {
        let dbPath = syncedDbPath(claudeDir: claudeDir)
        var syncedConfig = Lattice.Configuration(
            fileURL: URL(fileURLWithPath: dbPath),
            authorizationToken: authToken,
            wssEndpoint: wssEndpoint,
            migration: engramMigrations,
            syncFilter: buildPersonalRelaySyncFilter()
        )
        syncedConfig.ipcTargets = [.init(channel: channel,
                                        syncFilter: buildPersonalRelaySyncFilter())]
        return try? Lattice(
            Memory.self, Edge.self, SyncConfig.self,
            configuration: syncedConfig
        )
    }

    // MARK: - Unified Sync v2 (`memory-v2.sqlite`, Lattice 4.0.0)

    /// Canonical unified database path (`<claudeDir>/memory-v2.sqlite`).
    public static func unifiedDbPath(claudeDir: String) -> String {
        EngramUnifiedStore.databasePath(claudeDir: claudeDir)
    }

    /// Unified `memory-v2.sqlite` configuration with interactive busy timeout (2 s)
    /// and `localHistory: .boundedHeaderRing(maxRows: 8_192)` (`< 640 KiB` ceiling).
    public static func unifiedConfiguration(
        dbPath: String,
        isReadOnly: Bool = false
    ) -> Lattice.Configuration {
        EngramUnifiedStore.configuration(
            fileURL: URL(fileURLWithPath: dbPath),
            migration: engramMigrations,
            busyTimeoutMs: daemonHubBusyTimeoutMs,
            isReadOnly: isReadOnly
        )
    }

    /// Converts an HTTP(S) or WS(S) Engram server base URL into the multiplexed
    /// Sync v2 WebSocket endpoint (`/sync/v2`).
    public static func syncV2Endpoint(from baseEndpoint: String) -> URL {
        let trimmed = baseEndpoint.hasSuffix("/") ? String(baseEndpoint.dropLast()) : baseEndpoint
        let ws = trimmed
            .replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        return URL(string: "\(ws)/sync/v2")!
    }

    /// Computes the set of Sync v2 scope keys to subscribe on the single multiplexed
    /// WebSocket session. `"local:private"` is NEVER included.
    public static func initialSyncV2Scopes(
        userId: UUID?,
        personalSyncEnabled: Bool,
        permittedGroupIds: [UUID]
    ) -> [String] {
        var scopes: [String] = []
        if personalSyncEnabled, let userId {
            scopes.append(EngramScope.personal(userId).key)
        }
        let uniqueGroups = Set(permittedGroupIds).sorted {
            $0.uuidString.lowercased() < $1.uuidString.lowercased()
        }
        for gid in uniqueGroups {
            scopes.append(EngramScope.group(gid).key)
        }
        return scopes
    }

    /// Opens the single unified `memory-v2.sqlite` store, optionally running the
    /// non-destructive copy-forward migrator from legacy `memory.sqlite` /
    /// `sync/memory-synced.sqlite` / `sync/group-*.sqlite` first.
    public static func openUnifiedLattice(
        claudeDir: String,
        userId: UUID? = nil,
        migrateLegacy: Bool = true,
        extraModels: [any Model.Type] = [],
        isReadOnly: Bool = false,
        log: (String) -> Void = { _ in }
    ) throws -> Lattice {
        if migrateLegacy && !isReadOnly {
            let report = try EngramV2Migrator.migrateIfNeeded(
                claudeDir: claudeDir,
                userId: userId,
                migration: engramMigrations,
                log: log
            )
            if report.status == .migrated {
                log("Migrated legacy Engram stores into memory-v2.sqlite (\(report.memoriesCopied) memories, \(report.edgesCopied) edges)")
            }
        }
        let dbURL = EngramUnifiedStore.databaseURL(claudeDir: claudeDir)
        return try EngramUnifiedStore.open(
            fileURL: dbURL,
            extraModels: extraModels,
            migration: engramMigrations,
            busyTimeoutMs: daemonHubBusyTimeoutMs,
            isReadOnly: isReadOnly
        )
    }

    /// Attaches binary Sync v2 (`lattice.sync.v2`) onto the open unified store,
    /// subscribing ONLY to the entitled `"personal:<uid>"` and `"group:<gid>"` scopes
    /// (never `"local:private"`).
    public static func enableUnifiedSyncV2(
        on lattice: Lattice,
        endpoint: URL,
        authToken: String,
        clientId: String,
        userId: UUID?,
        personalSyncEnabled: Bool,
        permittedGroupIds: [UUID]
    ) throws {
        let scopes = initialSyncV2Scopes(
            userId: userId,
            personalSyncEnabled: personalSyncEnabled,
            permittedGroupIds: permittedGroupIds
        )
        let config = SyncV2Configuration(
            endpoint: endpoint,
            auth: .bearer(authToken),
            clientId: clientId,
            initialScopes: scopes,
            enableZstd: false,
            enableIntern: true,
            autoReconnect: true
        )
        try lattice.enableSyncV2(config)
    }
}
