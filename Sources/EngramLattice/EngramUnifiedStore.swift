import Foundation
import Lattice
import EngramModels

// MARK: - Engram Scope Key Taxonomy (Lattice 4.0.0 Epoch 10)

/// Canonical Sync v2 scope keys for unified `memory-v2.sqlite` storage.
///
/// Replaces the legacy multi-database topology (`memory.sqlite`,
/// `sync/memory-synced.sqlite`, `sync/group-<id>.sqlite`) with one unified
/// Epoch 10 SQLite file partitioned by `scopeKey`:
/// - `"local:private"` — device-local, unsynced scope (private memories,
///   unshared local projects, checkpoints, hook/session state).
/// - `"personal:<uid>"` — user's personal synced scope (replicated across
///   the user's own devices).
/// - `"group:<gid>"` — shared team/group scope (replicated across group
///   members with `GroupProjectMap`).
public enum EngramScope: Hashable, Sendable, CustomStringConvertible {
    case localPrivate
    case personal(UUID)
    case group(UUID)

    /// Literal scope key for private, device-local unsynced rows.
    public static let localPrivateKey = "local:private"

    /// Canonical string representation stored in SQLite's `scopeKey` column.
    public var key: String {
        switch self {
        case .localPrivate:
            return Self.localPrivateKey
        case .personal(let userId):
            return "personal:\(userId.uuidString.lowercased())"
        case .group(let groupId):
            return "group:\(groupId.uuidString.lowercased())"
        }
    }

    public var description: String { key }

    /// Parses a canonical (or mixed-case UUID) scope key into a typed ``EngramScope``.
    public init?(key: String) {
        if key == Self.localPrivateKey {
            self = .localPrivate
        } else if key.hasPrefix("personal:"),
                  let id = UUID(uuidString: String(key.dropFirst("personal:".count))) {
            self = .personal(id)
        } else if key.hasPrefix("group:"),
                  let id = UUID(uuidString: String(key.dropFirst("group:".count))) {
            self = .group(id)
        } else {
            return nil
        }
    }

    /// Whether this scope participates in Sync v2 network replication.
    /// `"local:private"` is NEVER subscribed or synced over the network.
    public var isSynced: Bool {
        switch self {
        case .localPrivate: return false
        case .personal, .group: return true
        }
    }

    /// Group UUID when this is a `.group` scope, otherwise `nil`.
    public var groupId: UUID? {
        if case .group(let id) = self { return id }
        return nil
    }

    /// Personal user UUID when this is a `.personal` scope, otherwise `nil`.
    public var personalUserId: UUID? {
        if case .personal(let id) = self { return id }
        return nil
    }
}

// MARK: - Unified Store Configuration & Opening

/// Unified Sync v2 storage facade (`memory-v2.sqlite`) backed by `Lattice 4.0.0`
/// `ScopedLattice` and a bounded 8,192-row header-only `AuditLog` ring (`< 640 KiB`).
public enum EngramUnifiedStore {
    /// Unified database filename under `~/.claude/`.
    public static let databaseFileName = "memory-v2.sqlite"

    /// Bounded header-only `AuditLog` ring ceiling (`< 640 KiB` steady state,
    /// preserving cross-process notifications without JSON payload bloat).
    public static let boundedHeaderRingMaxRows = 8_192

    /// Interactive SQLite busy timeout shared across daemon, MCP, and hooks.
    public static let defaultBusyTimeoutMs = 2_000

    /// Complete model schema stored inside `memory-v2.sqlite`.
    public static var schema: [any Model.Type] {
        [
            Memory.self,
            Edge.self,
            EntityNode.self,
            EntityEdge.self,
            Checkpoint.self,
            HookState.self,
            SessionState.self,
            SyncConfig.self,
            GroupProjectMap.self,
        ]
    }

    /// Canonical path to the unified database (`<claudeDir>/memory-v2.sqlite`).
    public static func databasePath(claudeDir: String) -> String {
        (claudeDir as NSString).appendingPathComponent(databaseFileName)
    }

    /// Canonical URL to the unified database (`<claudeDir>/memory-v2.sqlite`).
    public static func databaseURL(claudeDir: String) -> URL {
        URL(fileURLWithPath: databasePath(claudeDir: claudeDir))
    }

    /// Builds a `Lattice.Configuration` for `memory-v2.sqlite` with
    /// `localHistory: .boundedHeaderRing(maxRows: 8_192)` explicitly configured.
    public static func configuration(
        fileURL: URL,
        migration: [Int: Migration]? = AgentMemorySchema.migrations,
        busyTimeoutMs: Int = defaultBusyTimeoutMs,
        isReadOnly: Bool = false
    ) -> Lattice.Configuration {
        Lattice.Configuration(
            fileURL: fileURL,
            isReadOnly: isReadOnly,
            migration: migration,
            busyTimeoutMs: busyTimeoutMs,
            localHistory: .boundedHeaderRing(maxRows: boundedHeaderRingMaxRows)
        )
    }

    /// Opens the unified `memory-v2.sqlite` store with full schema and any
    /// caller-specific additive models (e.g., `MemoryOperationLedger.localModels`
    /// or `VisualizerConfig`).
    public static func open(
        fileURL: URL,
        extraModels: [any Model.Type] = [],
        migration: [Int: Migration]? = AgentMemorySchema.migrations,
        busyTimeoutMs: Int = defaultBusyTimeoutMs,
        isReadOnly: Bool = false
    ) throws -> Lattice {
        let dir = fileURL.deletingLastPathComponent()
        if !isReadOnly {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var models = schema
        let existingNames = Set(models.map { $0.entityName })
        for model in extraModels where !existingNames.contains(model.entityName) {
            models.append(model)
        }
        let config = configuration(
            fileURL: fileURL,
            migration: migration,
            busyTimeoutMs: busyTimeoutMs,
            isReadOnly: isReadOnly
        )
        return try Lattice(for: models, configuration: config)
    }
}

// MARK: - Lattice Convenience Helpers

extension Lattice {
    /// Returns a ``ScopedLattice`` view bound to an ``EngramScope`` over this
    /// shared database handle (zero extra SQLite connections or FDs).
    public func scoped(_ scope: EngramScope) -> ScopedLattice {
        scoped(scope.key)
    }
}

// MARK: - Scope Resolution

/// Resolves which ``EngramScope`` a memory belongs to based on its privacy flag,
/// project `SyncConfig` policy, group exposure, and signed-in user identity.
public enum EngramScopeResolver {

    /// Deterministic sorted list of group UUIDs that `project` is exposed to.
    public static func exposedGroupIds(for project: String, in lattice: Lattice) -> [UUID] {
        guard lattice.modelTypes.contains(where: { $0.entityName == SyncConfig.entityName }) else {
            return []
        }
        guard let config = lattice.objects(SyncConfig.self)
            .where({ $0.project == project })
            .first else {
            return []
        }
        return config.exposedGroups
            .compactMap { UUID(uuidString: $0) }
            .sorted { $0.uuidString.lowercased() < $1.uuidString.lowercased() }
    }

    /// Whether personal device sync is enabled for `project` (consulting the
    /// exact project row first, then `"_default"`).
    public static func isPersonalSyncEnabled(for project: String, in lattice: Lattice) -> Bool {
        guard lattice.modelTypes.contains(where: { $0.entityName == SyncConfig.entityName }) else {
            return false
        }
        if let config = lattice.objects(SyncConfig.self)
            .where({ $0.project == project })
            .first {
            return config.policy == .sync
        }
        if let fallback = lattice.objects(SyncConfig.self)
            .where({ $0.project == "_default" })
            .first {
            return fallback.policy == .sync
        }
        return false
    }

    /// Resolves the canonical ``EngramScope`` for a memory given its privacy,
    /// project, store `SyncConfig` rows, and optional signed-in user identity.
    ///
    /// Precedence:
    /// 1. `isPrivate == true` -> always `.localPrivate` (`"local:private"`).
    /// 2. Explicit `preferredGroupId` (if provided) or first exposed group UUID
    ///    in `SyncConfig` -> `.group(gid)` (`"group:<gid>"`).
    /// 3. Personal sync enabled for `project` (or `"_default"`) and `userId != nil`
    ///    -> `.personal(uid)` (`"personal:<uid>"`).
    /// 4. Fallback -> `.localPrivate` (`"local:private"`).
    public static func targetScope(
        isPrivate: Bool,
        project: String,
        in lattice: Lattice,
        userId: UUID?,
        preferredGroupId: UUID? = nil
    ) -> EngramScope {
        guard !isPrivate else { return .localPrivate }
        if let preferredGroupId {
            return .group(preferredGroupId)
        }
        if let firstGroup = exposedGroupIds(for: project, in: lattice).first {
            return .group(firstGroup)
        }
        if let userId, isPersonalSyncEnabled(for: project, in: lattice) {
            return .personal(userId)
        }
        return .localPrivate
    }

    /// Pure-value overload used during non-destructive migration when `SyncConfig`
    /// policies have already been snapshotted into memory.
    public static func targetScope(
        isPrivate: Bool,
        project: String,
        policies: [String: (policy: SyncConfig.Policy, exposedGroups: [UUID])],
        userId: UUID?,
        preferredGroupId: UUID? = nil
    ) -> EngramScope {
        guard !isPrivate else { return .localPrivate }
        if let preferredGroupId {
            return .group(preferredGroupId)
        }
        if let firstGroup = policies[project]?.exposedGroups.first {
            return .group(firstGroup)
        }
        let effectivePolicy = policies[project]?.policy ?? policies["_default"]?.policy ?? .local
        if let userId, effectivePolicy == .sync {
            return .personal(userId)
        }
        return .localPrivate
    }
}

// MARK: - Scope Moves & Visibility Lifecycle

/// Manages live `scopeKey` reads and cross-scope moves on unified `memory-v2.sqlite`
/// stores, leveraging `LatticeCore 4.0.0`'s automatic `UpdateColumns(col_id == 0)`
/// capture (`ScopeExit` / `ScopeEnter`) and side-table retargeting.
public enum EngramScopeManager {

    /// Reads the persisted Epoch 10 `scopeKey` column of a managed model row.
    public static func scopeKey<T: Model>(of object: T) -> String {
        let raw = object.asRefType.getString(named: "scopeKey")
        return raw.isEmpty ? Lattice.defaultScopeKey : raw
    }

    /// Parses the persisted Epoch 10 `scopeKey` column of a managed model row
    /// into a typed ``EngramScope`` (returns `nil` for legacy `"default"` or custom keys).
    public static func scope<T: Model>(of object: T) -> EngramScope? {
        EngramScope(key: scopeKey(of: object))
    }

    /// Updates the managed object's `scopeKey` column directly through `ObjectBackend`,
    /// triggering `LatticeCore 4.0.0`'s automatic `UpdateColumns(col_id == 0, newScope)`
    /// outbox capture (sent under the previous scope so Sync v2 servers synthesize
    /// `ScopeExit` + `ScopeEnter`) and live `managed_.scope_key_` retargeting.
    @discardableResult
    public static func setScopeKey<T: Model>(_ newScopeKey: String, on object: T) -> Bool {
        precondition(!newScopeKey.isEmpty, "scopeKey must not be empty")
        let current = scopeKey(of: object)
        guard current != newScopeKey else { return false }
        object.asRefType.setString(named: "scopeKey", newScopeKey)
        object._notifyOtherInstances(propertyName: "scopeKey", changedColumn: "scopeKey")
        return true
    }

    /// Moves a managed ``Memory`` to `newScope` inside the caller's ALREADY-OPEN
    /// checked transaction, reconciling incident ``Edge`` rows so no synced scope
    /// retains a dangling edge pointing into `"local:private"`.
    ///
    /// - Returns: `true` if `scopeKey` (or privacy flag) changed.
    @discardableResult
    public static func moveMemoryInCurrentTransaction(
        _ memory: Memory,
        to newScope: EngramScope,
        in lattice: Lattice,
        syncPrivacyFlag: Bool = false
    ) -> Bool {
        let oldScopeKey = scopeKey(of: memory)
        let targetKey = newScope.key
        var changed = false

        if syncPrivacyFlag {
            let shouldBePrivate = (newScope == .localPrivate)
            if memory.isPrivate != shouldBePrivate {
                memory.isPrivate = shouldBePrivate
                changed = true
            }
        }

        if oldScopeKey != targetKey {
            setScopeKey(targetKey, on: memory)
            memory.modifiedAt = Date()
            changed = true
            if let memoryId = memory.globalId {
                reconcileEdgesInCurrentTransaction(
                    for: memoryId,
                    memoryScope: newScope,
                    in: lattice
                )
            }
        }
        return changed
    }

    /// Moves a managed ``Memory`` to `newScope` inside a checked transaction.
    @discardableResult
    public static func moveMemory(
        _ memory: Memory,
        to newScope: EngramScope,
        in lattice: Lattice,
        syncPrivacyFlag: Bool = false
    ) throws -> Bool {
        try lattice.withTransaction {
            moveMemoryInCurrentTransaction(
                memory,
                to: newScope,
                in: lattice,
                syncPrivacyFlag: syncPrivacyFlag
            )
        }
    }

    /// Updates a memory's `isPrivate` flag and moves its `scopeKey` atomically:
    /// - `isPrivate == true` -> moves to `"local:private"` (retracting from personal/group scopes).
    /// - `isPrivate == false` -> resolves target scope via ``EngramScopeResolver``
    ///   (`"group:<gid>"` if exposed, `"personal:<uid>"` if personal-synced, else `"local:private"`).
    @discardableResult
    public static func setMemoryPrivacy(
        _ memory: Memory,
        isPrivate: Bool,
        userId: UUID?,
        in lattice: Lattice,
        preferredGroupId: UUID? = nil
    ) throws -> EngramScope {
        try lattice.withTransaction {
            let target = EngramScopeResolver.targetScope(
                isPrivate: isPrivate,
                project: memory.project,
                in: lattice,
                userId: userId,
                preferredGroupId: preferredGroupId
            )
            memory.isPrivate = isPrivate
            _ = moveMemoryInCurrentTransaction(memory, to: target, in: lattice, syncPrivacyFlag: false)
            memory.modifiedAt = Date()
            return target
        }
    }

    /// Reconciles all ``Edge`` rows touching `memoryId` after a memory changes scope:
    /// - If the memory moved to `"local:private"`, any incident edge moves to `"local:private"`
    ///   so private memory UUIDs never leak in a synced scope.
    /// - If both endpoints of an incident edge now reside in the same synced scope (`memoryScope`),
    ///   the edge moves into `memoryScope` so teammates/devices receive full graph connectivity.
    /// - If the two endpoints live in different scopes, the edge falls back to `"local:private"`.
    public static func reconcileEdgesInCurrentTransaction(
        for memoryId: UUID,
        memoryScope: EngramScope,
        in lattice: Lattice
    ) {
        let edges = lattice.objects(Edge.self)
            .where { $0.sourceGlobalId == memoryId || $0.targetGlobalId == memoryId }
            .snapshot()
        guard !edges.isEmpty else { return }

        for edge in edges {
            if memoryScope == .localPrivate {
                _ = setScopeKey(EngramScope.localPrivateKey, on: edge)
                continue
            }
            let otherId = (edge.sourceGlobalId == memoryId) ? edge.targetGlobalId : edge.sourceGlobalId
            if let otherMemory = lattice.objects(Memory.self).where({ $0.globalId == otherId }).first {
                let otherScopeKey = scopeKey(of: otherMemory)
                if otherScopeKey == memoryScope.key {
                    _ = setScopeKey(memoryScope.key, on: edge)
                } else {
                    _ = setScopeKey(EngramScope.localPrivateKey, on: edge)
                }
            } else {
                // Other endpoint might be a remote group row not yet hydrated or tombstoned;
                // keep edge co-located with memoryScope if already in a synced scope, else private.
                if scopeKey(of: edge) != memoryScope.key {
                    _ = setScopeKey(EngramScope.localPrivateKey, on: edge)
                }
            }
        }
    }

    /// Sets a project's personal sync policy (`.local` vs `.sync`) and moves
    /// eligible non-private memories (and their intra-project edges) cleanly
    /// between `"local:private"` and `"personal:<uid>"`.
    @discardableResult
    public static func setProjectSyncPolicy(
        _ project: String,
        policy: SyncConfig.Policy,
        userId: UUID?,
        in lattice: Lattice
    ) throws -> Int {
        try lattice.withTransaction {
            let configScope: EngramScope = userId.map { .personal($0) } ?? .localPrivate
            if let existing = lattice.objects(SyncConfig.self).where({ $0.project == project }).first {
                existing.policy = policy
                existing.updatedAt = Date()
            } else {
                try lattice.scoped(configScope).add(SyncConfig(project: project, policy: policy))
            }

            return reconcileProjectScopesInCurrentTransaction(
                project: project,
                userId: userId,
                in: lattice
            )
        }
    }

    /// Exposes `project` to `groupId` inside the unified store:
    /// 1. Updates `SyncConfig.exposedGroups`.
    /// 2. Stamps `authorUserId` on unattributed project memories when `userId != nil`.
    /// 3. Upserts `GroupProjectMap` directly inside `lattice.scoped(.group(groupId))`.
    /// 4. Moves non-private project memories (and their co-scoped edges) into `"group:<gid>"`.
    @discardableResult
    public static func exposeProject(
        _ project: String,
        to groupId: UUID,
        userId: UUID?,
        in lattice: Lattice
    ) throws -> Int {
        try lattice.withTransaction {
            let gidStr = groupId.uuidString
            let configScope: EngramScope = userId.map { .personal($0) } ?? .localPrivate
            if let existing = lattice.objects(SyncConfig.self).where({ $0.project == project }).first {
                var groups = existing.exposedGroups
                groups.insert(gidStr)
                existing.exposedGroups = groups
                existing.updatedAt = Date()
            } else {
                try lattice.scoped(configScope).add(
                    SyncConfig(project: project, policy: .local, exposedTeams: [gidStr])
                )
            }

            let targetScope = EngramScope.group(groupId)
            if let userId {
                upsertGroupProjectMapInCurrentTransaction(
                    in: lattice,
                    groupId: groupId,
                    memberUserId: userId,
                    localProject: project
                )
            }

            var moved = 0
            let memories = lattice.objects(Memory.self)
                .where { $0.project == project && $0.deletedAt == nil }
                .snapshot()
            for memory in memories {
                if let userId, memory.authorUserId == nil {
                    memory.authorUserId = userId
                }
                guard !memory.isPrivate else { continue }
                if moveMemoryInCurrentTransaction(memory, to: targetScope, in: lattice) {
                    moved += 1
                }
            }
            return moved
        }
    }

    /// Stops exposing `project` to `groupId`.
    ///
    /// By default (`retractExisting == false`, matching Engram Stage A4), already-shared
    /// memories remain in `"group:<gid>"` while future memories land in `"personal:<uid>"`
    /// or `"local:private"`. Pass `retractExisting: true` to also move the current user's
    /// memories out of `"group:<gid>"` back to their personal/local scope.
    @discardableResult
    public static func unexposeProject(
        _ project: String,
        from groupId: UUID,
        userId: UUID?,
        retractExisting: Bool = false,
        in lattice: Lattice
    ) throws -> Int {
        try lattice.withTransaction {
            let gidUpper = groupId.uuidString
            let gidLower = groupId.uuidString.lowercased()
            if let existing = lattice.objects(SyncConfig.self).where({ $0.project == project }).first {
                var groups = existing.exposedGroups
                groups.remove(gidUpper)
                groups.remove(gidLower)
                existing.exposedGroups = groups
                existing.updatedAt = Date()
            }

            guard retractExisting else { return 0 }
            let groupScopeKey = EngramScope.group(groupId).key
            var moved = 0
            let memories = lattice.scoped(groupScopeKey)
                .objects(Memory.self)
                .where { $0.project == project && $0.deletedAt == nil }
                .snapshot()
            for memory in memories {
                if let author = memory.authorUserId, let userId, author != userId {
                    continue
                }
                let nextScope = EngramScopeResolver.targetScope(
                    isPrivate: memory.isPrivate,
                    project: project,
                    in: lattice,
                    userId: userId
                )
                if moveMemoryInCurrentTransaction(memory, to: nextScope, in: lattice) {
                    moved += 1
                }
            }
            return moved
        }
    }

    /// Reconciles every non-deleted, self-authored (or unattributed) memory's
    /// `scopeKey` in `lattice` against current `SyncConfig` rows.
    /// Foreign-authored group memories are NEVER moved.
    @discardableResult
    public static func reconcileAllScopes(in lattice: Lattice, userId: UUID?) throws -> Int {
        try lattice.withTransaction {
            var moved = 0
            let memories = lattice.objects(Memory.self)
                .where { $0.deletedAt == nil }
                .snapshot()
            for memory in memories {
                // Never move another teammate's memory out of its group scope.
                if let author = memory.authorUserId, let userId, author != userId {
                    continue
                }
                let currentScope = scope(of: memory)
                // Preserve already-shared group rows when project is merely un-exposed (Stage A4),
                // unless the row itself was marked private.
                if case .group = currentScope, !memory.isPrivate {
                    continue
                }
                let target = EngramScopeResolver.targetScope(
                    isPrivate: memory.isPrivate,
                    project: memory.project,
                    in: lattice,
                    userId: userId
                )
                if moveMemoryInCurrentTransaction(memory, to: target, in: lattice) {
                    moved += 1
                }
            }
            return moved
        }
    }

    /// Reconciles a single project's non-group-foreign memories inside an open transaction.
    @discardableResult
    private static func reconcileProjectScopesInCurrentTransaction(
        project: String,
        userId: UUID?,
        in lattice: Lattice
    ) -> Int {
        var moved = 0
        let memories = lattice.objects(Memory.self)
            .where { $0.project == project && $0.deletedAt == nil }
            .snapshot()
        for memory in memories {
            if let author = memory.authorUserId, let userId, author != userId {
                continue
            }
            // Don't pull group-scoped non-private rows out on a personal-policy toggle.
            if case .group = scope(of: memory), !memory.isPrivate {
                continue
            }
            let target = EngramScopeResolver.targetScope(
                isPrivate: memory.isPrivate,
                project: project,
                in: lattice,
                userId: userId
            )
            if moveMemoryInCurrentTransaction(memory, to: target, in: lattice) {
                moved += 1
            }
        }
        return moved
    }

    /// Outbox-suppressed local eviction (`EVICT != DELETE`) of any `"group:<gid>"`
    /// scopes tracked in `_lattice_scopes` (or holding local rows) whose group UUID
    /// is no longer in `activeGroupIds`.
    @discardableResult
    public static func evictDepartedGroups(
        activeGroupIds: Set<UUID>,
        in lattice: Lattice
    ) throws -> [UUID: EvictScopeResult] {
        var candidateGroupIds = Set<UUID>()
        if let tracked = try? lattice.listScopes() {
            for entry in tracked {
                if case .group(let gid) = EngramScope(key: entry.scopeKey) {
                    candidateGroupIds.insert(gid)
                }
            }
        }
        // Also scan local Memory and GroupProjectMap rows for offline-migrated group scopes.
        for memory in lattice.objects(Memory.self).snapshot() {
            if case .group(let gid) = scope(of: memory) {
                candidateGroupIds.insert(gid)
            }
        }
        if lattice.modelTypes.contains(where: { $0.entityName == GroupProjectMap.entityName }) {
            for map in lattice.objects(GroupProjectMap.self).snapshot() {
                if case .group(let gid) = scope(of: map) {
                    candidateGroupIds.insert(gid)
                }
            }
        }
        if lattice.modelTypes.contains(where: { $0.entityName == EntityNode.entityName }) {
            for node in lattice.objects(EntityNode.self).snapshot() {
                if case .group(let gid) = scope(of: node) {
                    candidateGroupIds.insert(gid)
                }
            }
        }
        if lattice.modelTypes.contains(where: { $0.entityName == EntityEdge.entityName }) {
            for edge in lattice.objects(EntityEdge.self).snapshot() {
                if case .group(let gid) = scope(of: edge) {
                    candidateGroupIds.insert(gid)
                }
            }
        }

        var evicted: [UUID: EvictScopeResult] = [:]
        for gid in candidateGroupIds where !activeGroupIds.contains(gid) {
            let result = try lattice.evict(scopeKey: EngramScope.group(gid).key)
            evicted[gid] = result
        }
        return evicted
    }

    /// Idempotent upsert of a `GroupProjectMap` row inside `"group:<gid>"`.
    public static func upsertGroupProjectMapInCurrentTransaction(
        in lattice: Lattice,
        groupId: UUID,
        memberUserId: UUID,
        localProject: String,
        groupProject: String? = nil
    ) {
        guard lattice.modelTypes.contains(where: { $0.entityName == GroupProjectMap.entityName }) else {
            return
        }
        let targetGroupProject = groupProject ?? localProject
        let scoped = lattice.scoped(.group(groupId))
        if let existing = scoped.objects(GroupProjectMap.self)
            .where({ $0.memberUserId == memberUserId && $0.localProject == localProject })
            .first {
            if existing.groupProject != targetGroupProject {
                existing.groupProject = targetGroupProject
                existing.updatedAt = Date()
            }
            return
        }
        try? scoped.add(GroupProjectMap(
            memberUserId: memberUserId,
            localProject: localProject,
            groupProject: targetGroupProject
        ))
    }
}
