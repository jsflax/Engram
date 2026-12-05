import Foundation
import Lattice
import EngramModels

// MARK: - Migration Report

/// Summary of a non-destructive copy-forward migration from legacy Engram
/// multi-store files (`memory.sqlite`, `sync/memory-synced.sqlite`,
/// `sync/group-<id>.sqlite`) into unified `memory-v2.sqlite`.
public struct EngramV2MigrationReport: Sendable, Codable, Equatable {
    public enum Status: String, Sendable, Codable, Equatable {
        case migrated
        case alreadyMigrated
        case noLegacySources
    }

    public var status: Status
    public var destinationPath: String
    public var memoriesCopied: Int
    public var edgesCopied: Int
    public var syncConfigsCopied: Int
    public var checkpointsCopied: Int
    public var hookStatesCopied: Int
    public var sessionStatesCopied: Int
    public var groupProjectMapsCopied: Int
    public var scopesPopulated: [String: Int]
    public var legacySourcesRead: [String]
    public var archivedFiles: [String]
    public var completedAt: Date

    public init(
        status: Status,
        destinationPath: String,
        memoriesCopied: Int = 0,
        edgesCopied: Int = 0,
        syncConfigsCopied: Int = 0,
        checkpointsCopied: Int = 0,
        hookStatesCopied: Int = 0,
        sessionStatesCopied: Int = 0,
        groupProjectMapsCopied: Int = 0,
        scopesPopulated: [String: Int] = [:],
        legacySourcesRead: [String] = [],
        archivedFiles: [String] = [],
        completedAt: Date = Date()
    ) {
        self.status = status
        self.destinationPath = destinationPath
        self.memoriesCopied = memoriesCopied
        self.edgesCopied = edgesCopied
        self.syncConfigsCopied = syncConfigsCopied
        self.checkpointsCopied = checkpointsCopied
        self.hookStatesCopied = hookStatesCopied
        self.sessionStatesCopied = sessionStatesCopied
        self.groupProjectMapsCopied = groupProjectMapsCopied
        self.scopesPopulated = scopesPopulated
        self.legacySourcesRead = legacySourcesRead
        self.archivedFiles = archivedFiles
        self.completedAt = completedAt
    }

    public var totalRowsCopied: Int {
        memoriesCopied + edgesCopied + syncConfigsCopied + checkpointsCopied
            + hookStatesCopied + sessionStatesCopied + groupProjectMapsCopied
    }
}

// MARK: - Non-Destructive Copy-Forward Migrator

/// Non-destructive, idempotent copy-forward migrator from legacy Engram multi-DB
/// spokes (`memory.sqlite`, `sync/memory-synced.sqlite`, `sync/group-<id>.sqlite`)
/// into unified `memory-v2.sqlite` (`Lattice 4.0.0` Epoch 10 `ScopedLattice`).
///
/// Guarantees:
/// - **Legacy sources stay strictly read-only and unmodified** (opened with
///   `isReadOnly: true`; supports both current v6 and legacy v3 `MemorySchemaV3`).
/// - **Zero data loss & rollback safety**: legacy files are never deleted or mutated
///   (optional `archiveDirectory` makes a non-destructive backup copy).
/// - **Idempotent**: writes a completion marker in `memory-v2.sqlite`'s `HookState`
///   (`key == .syncV2MigrationMarker`, scope `"local:private"`), AND deduplicates
///   every row by `globalId` (`preservingGlobalId:`) so crash-recovery or `force: true`
///   re-runs never create duplicates.
public enum EngramV2Migrator {

    /// Current copy-forward migration marker version.
    public static let markerVersion = 1

    /// Explicit legacy source locations for testing or custom directory layouts.
    public struct LegacySources: Sendable, Equatable {
        public var localHubURL: URL?
        public var personalSyncedURL: URL?
        public var groupSpokes: [(groupId: UUID, url: URL)]

        public init(
            localHubURL: URL? = nil,
            personalSyncedURL: URL? = nil,
            groupSpokes: [(groupId: UUID, url: URL)] = []
        ) {
            self.localHubURL = localHubURL
            self.personalSyncedURL = personalSyncedURL
            self.groupSpokes = groupSpokes
        }

        public static func == (lhs: LegacySources, rhs: LegacySources) -> Bool {
            lhs.localHubURL == rhs.localHubURL
                && lhs.personalSyncedURL == rhs.personalSyncedURL
                && lhs.groupSpokes.count == rhs.groupSpokes.count
                && zip(lhs.groupSpokes, rhs.groupSpokes).allSatisfy { $0.groupId == $1.groupId && $0.url == $1.url }
        }

        public var isEmpty: Bool {
            localHubURL == nil && personalSyncedURL == nil && groupSpokes.isEmpty
        }

        /// Discovers legacy files under `claudeDir` (`memory.sqlite`,
        /// `sync/memory-synced.sqlite`, `sync/group-<uuid>.sqlite` excluding `.revoked`).
        public static func discover(in claudeDir: String) -> LegacySources {
            let fm = FileManager.default
            let hubPath = (claudeDir as NSString).appendingPathComponent("memory.sqlite")
            let syncDir = (claudeDir as NSString).appendingPathComponent("sync")
            let syncedPath = (syncDir as NSString).appendingPathComponent("memory-synced.sqlite")

            let localHubURL = fm.fileExists(atPath: hubPath) ? URL(fileURLWithPath: hubPath) : nil
            let personalSyncedURL = fm.fileExists(atPath: syncedPath) ? URL(fileURLWithPath: syncedPath) : nil

            var spokes: [(groupId: UUID, url: URL)] = []
            if let names = try? fm.contentsOfDirectory(atPath: syncDir) {
                for name in names.sorted() {
                    guard name.hasPrefix("group-"), name.hasSuffix(".sqlite") else { continue }
                    let idPart = String(name.dropFirst("group-".count).dropLast(".sqlite".count))
                    guard let gid = UUID(uuidString: idPart) else { continue }
                    spokes.append((groupId: gid, url: URL(fileURLWithPath: (syncDir as NSString).appendingPathComponent(name))))
                }
            }
            return LegacySources(
                localHubURL: localHubURL,
                personalSyncedURL: personalSyncedURL,
                groupSpokes: spokes
            )
        }
    }

    private struct MarkerPayload: Codable {
        let version: Int
        let completedAt: Date
        let memoriesCopied: Int
        let edgesCopied: Int
        let legacySourcesRead: [String]
    }

    /// Reads an existing completion marker from `memory-v2.sqlite` (if present).
    public static func hasCompletedMigration(at destinationURL: URL, migration: [Int: Migration]? = AgentMemorySchema.migrations) -> Bool {
        guard FileManager.default.fileExists(atPath: destinationURL.path) else { return false }
        // Never open `destinationURL` read-only into the shared Lattice cache (which does
        // not key on `isReadOnly`) and never call `.close()` on a cached handle that a
        // caller in the same process may already be holding open.
        guard let dest = try? EngramUnifiedStore.open(
            fileURL: destinationURL,
            migration: migration,
            isReadOnly: false
        ) else {
            return false
        }
        return dest.scoped(.localPrivate)
            .objects(HookState.self)
            .where { $0.key == .syncV2MigrationMarker }
            .first != nil
    }

    /// Discovers legacy stores in `claudeDir` and migrates them copy-forward into
    /// `<claudeDir>/memory-v2.sqlite` unless already migrated.
    @discardableResult
    public static func migrateIfNeeded(
        claudeDir: String,
        userId: UUID? = nil,
        migration: [Int: Migration]? = AgentMemorySchema.migrations,
        archiveDirectory: URL? = nil,
        force: Bool = false,
        log: (String) -> Void = { _ in }
    ) throws -> EngramV2MigrationReport {
        let destinationURL = EngramUnifiedStore.databaseURL(claudeDir: claudeDir)
        let sources = LegacySources.discover(in: claudeDir)
        return try migrate(
            sources: sources,
            to: destinationURL,
            userId: userId,
            migration: migration,
            archiveDirectory: archiveDirectory,
            force: force,
            log: log
        )
    }

    /// Copies rows from explicit `sources` into unified `destinationURL`.
    @discardableResult
    public static func migrate(
        sources: LegacySources,
        to destinationURL: URL,
        userId: UUID? = nil,
        migration: [Int: Migration]? = AgentMemorySchema.migrations,
        archiveDirectory: URL? = nil,
        force: Bool = false,
        log: (String) -> Void = { _ in }
    ) throws -> EngramV2MigrationReport {
        if !force && hasCompletedMigration(at: destinationURL, migration: migration) {
            return EngramV2MigrationReport(
                status: .alreadyMigrated,
                destinationPath: destinationURL.path
            )
        }

        if sources.isEmpty {
            return EngramV2MigrationReport(
                status: .noLegacySources,
                destinationPath: destinationURL.path
            )
        }

        let dest = try EngramUnifiedStore.open(
            fileURL: destinationURL,
            migration: migration,
            isReadOnly: false
        )
        // Do not call `dest.close()` here: Lattice caches connections per path/scheduler,
        // so closing would invalidate any caller handle already open on `destinationURL`.

        // Double-check marker inside the open destination handle (guards concurrent openers).
        if !force,
           dest.scoped(.localPrivate).objects(HookState.self).where({ $0.key == .syncV2MigrationMarker }).first != nil {
            return EngramV2MigrationReport(
                status: .alreadyMigrated,
                destinationPath: destinationURL.path
            )
        }

        var report = EngramV2MigrationReport(
            status: .migrated,
            destinationPath: destinationURL.path
        )
        var memoryScopesById: [UUID: EngramScope] = [:]
        // Pre-seed map with any memories already in destination (crash recovery / force re-run).
        for existing in dest.objects(Memory.self).snapshot() {
            if let gid = existing.globalId, let existingScope = EngramScopeManager.scope(of: existing) {
                memoryScopesById[gid] = existingScope
            }
        }

        var policies: [String: (policy: SyncConfig.Policy, exposedGroups: [UUID])] = [:]
        let configScope: EngramScope = userId.map { .personal($0) } ?? .localPrivate

        func recordScopeCount(_ scope: EngramScope) {
            report.scopesPopulated[scope.key, default: 0] += 1
        }

        // Helper: copy a Memory snapshot into `targetScope` if its globalId is not yet in `dest`.
        func copyMemorySnapshot(_ snap: MemorySnapshot, targetScope: EngramScope) throws {
            if let existing = dest.objects(Memory.self).where({ $0.globalId == snap.globalId }).first {
                // If an earlier source placed this non-private row in local/personal and a group spoke
                // explicitly owns it, promote its scopeKey to the group scope cleanly.
                if case .group = targetScope, !existing.isPrivate, !snap.isPrivate,
                   EngramScopeManager.scopeKey(of: existing) != targetScope.key {
                    _ = EngramScopeManager.moveMemoryInCurrentTransaction(existing, to: targetScope, in: dest)
                    memoryScopesById[snap.globalId] = targetScope
                }
                return
            }

            let copy = Memory(
                content: snap.content,
                topic: snap.topic,
                project: snap.project,
                source: snap.source,
                embedding: Vector<Float>(snap.embedding),
                embeddingPending: snap.embeddingPending,
                createdAt: snap.createdAt,
                lastAccessedAt: snap.lastAccessedAt,
                expiresAt: snap.expiresAt,
                accessCount: snap.accessCount,
                importance: snap.importance,
                isPrivate: snap.isPrivate,
                authorUserId: snap.authorUserId,
                deletedAt: snap.deletedAt,
                deletedBy: snap.deletedBy,
                modifiedAt: snap.modifiedAt
            )
            try dest.scoped(targetScope).add(copy, preservingGlobalId: snap.globalId)
            memoryScopesById[snap.globalId] = targetScope
            report.memoriesCopied += 1
            recordScopeCount(targetScope)
        }

        func copyEdges(_ edges: [EdgeSnapshot], fallbackScope: EngramScope) throws {
            for edge in edges {
                if dest.objects(Edge.self).where({ $0.globalId == edge.globalId }).first != nil {
                    continue
                }
                let srcScope = memoryScopesById[edge.sourceGlobalId]
                let dstScope = memoryScopesById[edge.targetGlobalId]
                let edgeScope: EngramScope
                if let srcScope, let dstScope {
                    edgeScope = (srcScope == dstScope) ? srcScope : .localPrivate
                } else if srcScope == .localPrivate || dstScope == .localPrivate {
                    edgeScope = .localPrivate
                } else {
                    edgeScope = fallbackScope
                }
                let copy = Edge(
                    sourceGlobalId: edge.sourceGlobalId,
                    targetGlobalId: edge.targetGlobalId,
                    relation: edge.relation,
                    createdAt: edge.createdAt,
                    authorUserId: edge.authorUserId,
                    deletedAt: edge.deletedAt
                )
                try dest.scoped(edgeScope).add(copy, preservingGlobalId: edge.globalId)
                report.edgesCopied += 1
            }
        }

        // Snapshot all legacy sources read-only BEFORE writing into destination so we never
        // hold two SQLite connections open across a write transaction.
        var hubSnapshot: LegacyHubSnapshot?
        if let hubURL = sources.localHubURL, FileManager.default.fileExists(atPath: hubURL.path) {
            hubSnapshot = try readLegacyHubReadOnly(at: hubURL)
            report.legacySourcesRead.append(hubURL.path)
            log("[EngramV2Migrator] read legacy hub \(hubURL.path): \(hubSnapshot?.memories.count ?? 0) memories")
        }

        var syncedSnapshot: LegacySyncedSnapshot?
        if let syncedURL = sources.personalSyncedURL, FileManager.default.fileExists(atPath: syncedURL.path) {
            syncedSnapshot = try readLegacySyncedReadOnly(at: syncedURL)
            report.legacySourcesRead.append(syncedURL.path)
            log("[EngramV2Migrator] read legacy personal mirror \(syncedURL.path): \(syncedSnapshot?.memories.count ?? 0) memories")
        }

        var groupSnapshots: [(groupId: UUID, snapshot: LegacyGroupSnapshot)] = []
        for spoke in sources.groupSpokes where FileManager.default.fileExists(atPath: spoke.url.path) {
            let snap = try readLegacyGroupReadOnly(at: spoke.url)
            groupSnapshots.append((groupId: spoke.groupId, snapshot: snap))
            report.legacySourcesRead.append(spoke.url.path)
            log("[EngramV2Migrator] read legacy group spoke \(spoke.groupId.uuidString): \(snap.memories.count) memories")
        }

        // Apply all copy-forward inserts atomically inside one checked transaction.
        try dest.withTransaction {
            // 1. Seed SyncConfig policies from hub first, then personal mirror.
            for cfg in (hubSnapshot?.syncConfigs ?? []) + (syncedSnapshot?.syncConfigs ?? []) {
                let exposedUUIDs = cfg.exposedGroups
                    .compactMap { UUID(uuidString: $0) }
                    .sorted { $0.uuidString.lowercased() < $1.uuidString.lowercased() }
                if policies[cfg.project] == nil {
                    policies[cfg.project] = (policy: cfg.policy, exposedGroups: exposedUUIDs)
                }
                let exists = dest.objects(SyncConfig.self).where { $0.project == cfg.project }.first != nil
                if !exists {
                    let copy = SyncConfig(
                        project: cfg.project,
                        policy: cfg.policy,
                        exposedTeams: cfg.exposedGroups,
                        updatedAt: cfg.updatedAt
                    )
                    try dest.scoped(configScope).add(copy, preservingGlobalId: cfg.globalId)
                    report.syncConfigsCopied += 1
                }
            }

            // Also include any SyncConfigs already present in dest (for incremental/force runs).
            for existing in dest.objects(SyncConfig.self).snapshot() {
                if policies[existing.project] == nil {
                    let exposedUUIDs = existing.exposedGroups
                        .compactMap { UUID(uuidString: $0) }
                        .sorted { $0.uuidString.lowercased() < $1.uuidString.lowercased() }
                    policies[existing.project] = (policy: existing.policy, exposedGroups: exposedUUIDs)
                }
            }

            // 2. Copy device-local metadata from hub (`local:private`).
            if let hub = hubSnapshot {
                let localScoped = dest.scoped(.localPrivate)
                for cp in hub.checkpoints {
                    if dest.objects(Checkpoint.self).where({ $0.globalId == cp.globalId }).first != nil { continue }
                    try localScoped.add(
                        Checkpoint(
                            title: cp.title,
                            status: cp.status,
                            project: cp.project,
                            plan: cp.plan,
                            progress: cp.progress,
                            context: cp.context,
                            createdAt: cp.createdAt,
                            checkpointedAt: cp.checkpointedAt
                        ),
                        preservingGlobalId: cp.globalId
                    )
                    report.checkpointsCopied += 1
                }
                for hs in hub.hookStates where hs.key != .syncV2MigrationMarker {
                    if localScoped.objects(HookState.self).where({ $0.key == hs.key }).first != nil { continue }
                    try localScoped.add(
                        HookState(key: hs.key, value: hs.value, updatedAt: hs.updatedAt),
                        preservingGlobalId: hs.globalId
                    )
                    report.hookStatesCopied += 1
                }
                for ss in hub.sessionStates {
                    if localScoped.objects(SessionState.self).where({ $0.sessionId == ss.sessionId }).first != nil { continue }
                    let copy = SessionState(sessionId: ss.sessionId, updatedAt: ss.updatedAt)
                    copy.stopNudgeSent = ss.stopNudgeSent
                    copy.toolCallCount = ss.toolCallCount
                    copy.learningNudgeLastToolCount = ss.learningNudgeLastToolCount
                    try localScoped.add(copy, preservingGlobalId: ss.globalId)
                    report.sessionStatesCopied += 1
                }

                // 3. Copy hub memories into resolved scopes.
                for mem in hub.memories {
                    let targetScope = EngramScopeResolver.targetScope(
                        isPrivate: mem.isPrivate,
                        project: mem.project,
                        policies: policies,
                        userId: userId
                    )
                    try copyMemorySnapshot(mem, targetScope: targetScope)
                }
                try copyEdges(hub.edges, fallbackScope: .localPrivate)
            }

            // 4. Copy personal synced mirror memories/edges not already in hub.
            if let synced = syncedSnapshot {
                let personalDefault: EngramScope = userId.map { .personal($0) } ?? .localPrivate
                for mem in synced.memories {
                    let targetScope: EngramScope
                    if mem.isPrivate {
                        targetScope = .localPrivate
                    } else if let firstGroup = policies[mem.project]?.exposedGroups.first {
                        targetScope = .group(firstGroup)
                    } else {
                        targetScope = personalDefault
                    }
                    try copyMemorySnapshot(mem, targetScope: targetScope)
                }
                try copyEdges(synced.edges, fallbackScope: personalDefault)
            }

            // 5. Copy group spokes into `"group:<gid>"`.
            for (groupId, snap) in groupSnapshots {
                let groupScope = EngramScope.group(groupId)
                let groupScoped = dest.scoped(groupScope)
                for gpm in snap.groupProjectMaps {
                    let exists = groupScoped.objects(GroupProjectMap.self)
                        .where { $0.memberUserId == gpm.memberUserId && $0.localProject == gpm.localProject }
                        .first != nil
                    if !exists {
                        try groupScoped.add(
                            GroupProjectMap(
                                memberUserId: gpm.memberUserId,
                                localProject: gpm.localProject,
                                groupProject: gpm.groupProject,
                                updatedAt: gpm.updatedAt
                            ),
                            preservingGlobalId: gpm.globalId
                        )
                        report.groupProjectMapsCopied += 1
                    }
                }
                for mem in snap.memories {
                    let targetScope: EngramScope = mem.isPrivate ? .localPrivate : groupScope
                    try copyMemorySnapshot(mem, targetScope: targetScope)
                }
                try copyEdges(snap.edges, fallbackScope: groupScope)
            }

            // 6. Stamp idempotent completion marker inside `local:private`.
            let marker = MarkerPayload(
                version: markerVersion,
                completedAt: report.completedAt,
                memoriesCopied: report.memoriesCopied,
                edgesCopied: report.edgesCopied,
                legacySourcesRead: report.legacySourcesRead
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let markerText = String(decoding: try encoder.encode(marker), as: UTF8.self)
            let localScoped = dest.scoped(.localPrivate)
            if let existingMarker = localScoped.objects(HookState.self)
                .where({ $0.key == .syncV2MigrationMarker }).first {
                existingMarker.value = markerText
                existingMarker.updatedAt = report.completedAt
            } else {
                try localScoped.add(HookState(
                    key: .syncV2MigrationMarker,
                    value: markerText,
                    updatedAt: report.completedAt
                ))
            }
        }

        // 7. Optional non-destructive archive copy (never deletes or mutates legacy originals).
        if let archiveDirectory {
            let fm = FileManager.default
            try fm.createDirectory(at: archiveDirectory, withIntermediateDirectories: true)
            for sourcePath in report.legacySourcesRead {
                let srcURL = URL(fileURLWithPath: sourcePath)
                let archiveURL = archiveDirectory.appendingPathComponent(srcURL.lastPathComponent)
                if !fm.fileExists(atPath: archiveURL.path) {
                    try fm.copyItem(at: srcURL, to: archiveURL)
                    report.archivedFiles.append(archiveURL.path)
                }
            }
        }

        return report
    }

    // MARK: - Read-Only Legacy Snapshots (Zero Mutation to Legacy Files)

    private struct MemorySnapshot {
        let globalId: UUID
        let content: String
        let topic: String
        let project: String
        let source: String
        let embedding: [Float]
        let embeddingPending: Bool
        let createdAt: Date
        let lastAccessedAt: Date
        let expiresAt: Date
        let accessCount: Int
        let importance: Int
        let isPrivate: Bool
        let authorUserId: UUID?
        let deletedAt: Date?
        let deletedBy: UUID?
        let modifiedAt: Date?
    }

    private struct EdgeSnapshot {
        let globalId: UUID
        let sourceGlobalId: UUID
        let targetGlobalId: UUID
        let relation: Edge.Relation
        let createdAt: Date
        let authorUserId: UUID?
        let deletedAt: Date?
    }

    private struct SyncConfigSnapshot {
        let globalId: UUID
        let project: String
        let policy: SyncConfig.Policy
        let exposedGroups: Set<String>
        let updatedAt: Date
    }

    private struct CheckpointSnapshot {
        let globalId: UUID
        let title: String
        let status: String
        let project: String
        let plan: String
        let progress: String
        let context: String
        let createdAt: Date
        let checkpointedAt: Date
    }

    private struct HookStateSnapshot {
        let globalId: UUID
        let key: HookState.Key
        let value: String
        let updatedAt: Date
    }

    private struct SessionStateSnapshot {
        let globalId: UUID
        let sessionId: String
        let stopNudgeSent: Bool
        let toolCallCount: Int
        let learningNudgeLastToolCount: Int
        let updatedAt: Date
    }

    private struct GroupProjectMapSnapshot {
        let globalId: UUID
        let memberUserId: UUID
        let localProject: String
        let groupProject: String
        let updatedAt: Date
    }

    private struct LegacyHubSnapshot {
        let memories: [MemorySnapshot]
        let edges: [EdgeSnapshot]
        let syncConfigs: [SyncConfigSnapshot]
        let checkpoints: [CheckpointSnapshot]
        let hookStates: [HookStateSnapshot]
        let sessionStates: [SessionStateSnapshot]
    }

    private struct LegacySyncedSnapshot {
        let memories: [MemorySnapshot]
        let edges: [EdgeSnapshot]
        let syncConfigs: [SyncConfigSnapshot]
    }

    private struct LegacyGroupSnapshot {
        let memories: [MemorySnapshot]
        let edges: [EdgeSnapshot]
        let groupProjectMaps: [GroupProjectMapSnapshot]
    }

    /// Opens a legacy database STRICTLY read-only (`isReadOnly: true`), trying the
    /// current schema first and falling back to `MemorySchemaV3.Memory` for legacy v3 files.
    private static func readMemoriesReadOnly(
        from lattice: Lattice,
        usesV3Memory: Bool
    ) -> [MemorySnapshot] {
        if usesV3Memory {
            return lattice.objects(MemorySchemaV3.Memory.self).snapshot().compactMap { m in
                m.materialize()
                guard let gid = m.globalId else { return nil }
                let vec = Array(m.embedding.elements)
                return MemorySnapshot(
                    globalId: gid,
                    content: m.content,
                    topic: m.topic,
                    project: m.project,
                    source: m.source,
                    embedding: vec,
                    embeddingPending: vec.isEmpty,
                    createdAt: m.createdAt,
                    lastAccessedAt: m.lastAccessedAt,
                    expiresAt: m.expiresAt,
                    accessCount: m.accessCount,
                    importance: m.importance,
                    isPrivate: m.isPrivate,
                    authorUserId: m.authorUserId,
                    deletedAt: m.deletedAt,
                    deletedBy: m.deletedBy,
                    modifiedAt: m.modifiedAt
                )
            }
        }
        return lattice.objects(Memory.self).snapshot().compactMap { m in
            m.materialize()
            guard let gid = m.globalId else { return nil }
            let vec = Array(m.embedding.elements)
            return MemorySnapshot(
                globalId: gid,
                content: m.content,
                topic: m.topic,
                project: m.project,
                source: m.source,
                embedding: vec,
                embeddingPending: m.embeddingPending ?? vec.isEmpty,
                createdAt: m.createdAt,
                lastAccessedAt: m.lastAccessedAt,
                expiresAt: m.expiresAt,
                accessCount: m.accessCount,
                importance: m.importance,
                isPrivate: m.isPrivate,
                authorUserId: m.authorUserId,
                deletedAt: m.deletedAt,
                deletedBy: m.deletedBy,
                modifiedAt: m.modifiedAt
            )
        }
    }

    private static func readEdgesReadOnly(from lattice: Lattice) -> [EdgeSnapshot] {
        lattice.objects(Edge.self).snapshot().compactMap { e in
            e.materialize()
            guard let gid = e.globalId else { return nil }
            return EdgeSnapshot(
                globalId: gid,
                sourceGlobalId: e.sourceGlobalId,
                targetGlobalId: e.targetGlobalId,
                relation: e.relation,
                createdAt: e.createdAt,
                authorUserId: e.authorUserId,
                deletedAt: e.deletedAt
            )
        }
    }

    private static func readSyncConfigsReadOnly(from lattice: Lattice) -> [SyncConfigSnapshot] {
        lattice.objects(SyncConfig.self).snapshot().compactMap { c in
            c.materialize()
            guard let gid = c.globalId else { return nil }
            return SyncConfigSnapshot(
                globalId: gid,
                project: c.project,
                policy: c.policy,
                exposedGroups: c.exposedGroups,
                updatedAt: c.updatedAt
            )
        }
    }

    private static func openLegacyReadOnly(
        at url: URL,
        currentModels: [any Model.Type],
        v3Models: [any Model.Type]
    ) throws -> (lattice: Lattice, usesV3Memory: Bool) {
        let config = Lattice.Configuration(fileURL: url, isReadOnly: true, busyTimeoutMs: 2_000)
        // Prefer probing with current schema if the `embeddingPending` column exists;
        // fall back cleanly to MemorySchemaV3 on v3 legacy databases without touching the file.
        if let current = try? Lattice(for: currentModels, configuration: config) {
            // Confirm `Memory` table has current columns by reading 1 row safely.
            _ = current.objects(Memory.self).snapshot(limit: 1)
            if current.lastQueryError() == nil {
                return (current, false)
            }
            current.close()
        }
        let legacy = try Lattice(for: v3Models, configuration: config)
        return (legacy, true)
    }

    private static func readLegacyHubReadOnly(at url: URL) throws -> LegacyHubSnapshot {
        let (lattice, usesV3) = try openLegacyReadOnly(
            at: url,
            currentModels: [Memory.self, Edge.self, Checkpoint.self, HookState.self, SessionState.self, SyncConfig.self],
            v3Models: [MemorySchemaV3.Memory.self, Edge.self, Checkpoint.self, HookState.self, SessionState.self, SyncConfig.self]
        )
        defer { lattice.close() }

        let memories = readMemoriesReadOnly(from: lattice, usesV3Memory: usesV3)
        let edges = readEdgesReadOnly(from: lattice)
        let syncConfigs = readSyncConfigsReadOnly(from: lattice)
        let checkpoints: [CheckpointSnapshot] = lattice.objects(Checkpoint.self).snapshot().compactMap { cp in
            cp.materialize()
            guard let gid = cp.globalId else { return nil }
            return CheckpointSnapshot(
                globalId: gid,
                title: cp.title,
                status: cp.status,
                project: cp.project,
                plan: cp.plan,
                progress: cp.progress,
                context: cp.context,
                createdAt: cp.createdAt,
                checkpointedAt: cp.checkpointedAt
            )
        }
        let hookStates: [HookStateSnapshot] = lattice.objects(HookState.self).snapshot().compactMap { hs in
            hs.materialize()
            guard let gid = hs.globalId else { return nil }
            return HookStateSnapshot(
                globalId: gid,
                key: hs.key,
                value: hs.value,
                updatedAt: hs.updatedAt
            )
        }
        let sessionStates: [SessionStateSnapshot] = lattice.objects(SessionState.self).snapshot().compactMap { ss in
            ss.materialize()
            guard let gid = ss.globalId else { return nil }
            return SessionStateSnapshot(
                globalId: gid,
                sessionId: ss.sessionId,
                stopNudgeSent: ss.stopNudgeSent,
                toolCallCount: ss.toolCallCount,
                learningNudgeLastToolCount: ss.learningNudgeLastToolCount,
                updatedAt: ss.updatedAt
            )
        }
        return LegacyHubSnapshot(
            memories: memories,
            edges: edges,
            syncConfigs: syncConfigs,
            checkpoints: checkpoints,
            hookStates: hookStates,
            sessionStates: sessionStates
        )
    }

    private static func readLegacySyncedReadOnly(at url: URL) throws -> LegacySyncedSnapshot {
        let (lattice, usesV3) = try openLegacyReadOnly(
            at: url,
            currentModels: [Memory.self, Edge.self, SyncConfig.self],
            v3Models: [MemorySchemaV3.Memory.self, Edge.self, SyncConfig.self]
        )
        defer { lattice.close() }
        return LegacySyncedSnapshot(
            memories: readMemoriesReadOnly(from: lattice, usesV3Memory: usesV3),
            edges: readEdgesReadOnly(from: lattice),
            syncConfigs: readSyncConfigsReadOnly(from: lattice)
        )
    }

    private static func readLegacyGroupReadOnly(at url: URL) throws -> LegacyGroupSnapshot {
        let (lattice, usesV3) = try openLegacyReadOnly(
            at: url,
            currentModels: [Memory.self, Edge.self, GroupProjectMap.self],
            v3Models: [MemorySchemaV3.Memory.self, Edge.self, GroupProjectMap.self]
        )
        defer { lattice.close() }
        let maps: [GroupProjectMapSnapshot] = lattice.objects(GroupProjectMap.self).snapshot().compactMap { gpm in
            gpm.materialize()
            guard let gid = gpm.globalId else { return nil }
            return GroupProjectMapSnapshot(
                globalId: gid,
                memberUserId: gpm.memberUserId,
                localProject: gpm.localProject,
                groupProject: gpm.groupProject,
                updatedAt: gpm.updatedAt
            )
        }
        return LegacyGroupSnapshot(
            memories: readMemoriesReadOnly(from: lattice, usesV3Memory: usesV3),
            edges: readEdgesReadOnly(from: lattice),
            groupProjectMaps: maps
        )
    }
}
