import EngramLattice
import EngramMemoryCore
import EngramModels
import EngramTestSupport
import Foundation
import Lattice
import MCP
import Testing

@Suite("Engram Sync v2 Unified Store, Scoped Isolation, Moves & Non-Destructive Migration")
struct EngramSyncV2Tests {

    private func tempDir(_ prefix: String) throws -> URL {
        let dir = try EngramTestFixtureRoot.directory()
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func unitVector(axis: Int, dim: Int = 384) -> [Float] {
        var v = [Float](repeating: 0, count: dim)
        v[axis % dim] = 1.0
        return v
    }

    private struct DeterministicEmbedder: Embedder {
        var dimension: Int { 384 }
        func embed(text: String) async throws -> [Float]? {
            var v = [Float](repeating: 0, count: 384)
            let lower = text.lowercased()
            if lower.contains("alpha") || lower.contains("private") { v[0] = 1.0 }
            else if lower.contains("beta") || lower.contains("personal") { v[1] = 1.0 }
            else if lower.contains("gamma") || lower.contains("group") { v[2] = 1.0 }
            else { v[3] = 1.0 }
            return v
        }
    }

    // MARK: - 1. Unified Configuration & Bounded Header Ring

    @Test func unifiedConfigurationUsesBoundedHeaderRing8192AndHeaderOnlyAuditLog() throws {
        let dir = try tempDir("engram-v2-ring")
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = EngramUnifiedStore.databaseURL(claudeDir: dir.path)
        let cfg = EngramUnifiedStore.configuration(fileURL: url)
        #expect(cfg.localHistory == .boundedHeaderRing(maxRows: 8_192))
        #expect(cfg.localHistoryWasCustomized)
        #expect(cfg.busyTimeoutMs == 2_000)
        #expect(url.lastPathComponent == "memory-v2.sqlite")

        let lattice = try EngramUnifiedStore.open(fileURL: url)
        defer { lattice.close() }

        let largeBody = String(repeating: "secret-payload-not-in-audit ", count: 40)
        let mem = Memory(content: largeBody, topic: "architecture", project: "Engram", isPrivate: true)
        try lattice.scoped(.localPrivate).add(mem)

        let auditRows = lattice.objects(AuditLog.self).snapshot()
        #expect(!auditRows.isEmpty, "Bounded header ring must still emit header rows for cross-process wakes")
        for row in auditRows {
            #expect(row.changedFields.isEmpty, "Header-only ring must not persist full changedFields payloads")
        }
    }

    // MARK: - 2. Scoped Isolation across local:private, personal:<uid>, group:<gid>

    @Test func scopedIsolationAcrossLocalPersonalAndGroupScopesAndEviction() throws {
        let dir = try tempDir("engram-v2-isolation")
        defer { try? FileManager.default.removeItem(at: dir) }

        let uid = UUID()
        let gidA = UUID()
        let gidB = UUID()

        let url = EngramUnifiedStore.databaseURL(claudeDir: dir.path)
        let lattice = try EngramUnifiedStore.open(fileURL: url)
        defer { lattice.close() }

        let privateScope = lattice.scoped(.localPrivate)
        let personalScope = lattice.scoped(.personal(uid))
        let groupAScope = lattice.scoped(.group(gidA))
        let groupBScope = lattice.scoped(.group(gidB))

        let mPriv = Memory(
            content: "zephyr private api key handling",
            topic: "security",
            project: "Orbital",
            embedding: Vector<Float>(unitVector(axis: 0)),
            isPrivate: true,
            authorUserId: uid
        )
        let mPers = Memory(
            content: "zephyr personal keyboard shortcuts",
            topic: "preferences",
            project: "global",
            embedding: Vector<Float>(unitVector(axis: 0)),
            isPrivate: false,
            authorUserId: uid
        )
        let mGrpA = Memory(
            content: "zephyr group alpha deployment checklist",
            topic: "ops",
            project: "Orbital",
            embedding: Vector<Float>(unitVector(axis: 0)),
            isPrivate: false,
            authorUserId: UUID()
        )
        let mGrpB = Memory(
            content: "zephyr group beta design tokens",
            topic: "design",
            project: "Design",
            embedding: Vector<Float>(unitVector(axis: 0)),
            isPrivate: false,
            authorUserId: UUID()
        )

        try privateScope.add(mPriv)
        try personalScope.add(mPers)
        try groupAScope.add(mGrpA)
        try groupBScope.add(mGrpB)

        // Exact scope keys
        #expect(EngramScopeManager.scopeKey(of: mPriv) == "local:private")
        #expect(EngramScopeManager.scopeKey(of: mPers) == "personal:\(uid.uuidString.lowercased())")
        #expect(EngramScopeManager.scopeKey(of: mGrpA) == "group:\(gidA.uuidString.lowercased())")
        #expect(EngramScopeManager.scopeKey(of: mGrpB) == "group:\(gidB.uuidString.lowercased())")

        // Count & query isolation
        #expect(privateScope.count(Memory.self) == 1)
        #expect(personalScope.count(Memory.self) == 1)
        #expect(groupAScope.count(Memory.self) == 1)
        #expect(groupBScope.count(Memory.self) == 1)
        #expect(lattice.count(Memory.self) == 4)

        // FTS5 scoped isolation
        let ftsPriv = privateScope.objects(Memory.self).matching("zephyr", on: \.content, limit: 10).snapshot()
        #expect(ftsPriv.map(\.object.content) == ["zephyr private api key handling"])
        let ftsGrpA = groupAScope.objects(Memory.self).matching("zephyr", on: \.content, limit: 10).snapshot()
        #expect(ftsGrpA.map(\.object.content) == ["zephyr group alpha deployment checklist"])

        // vec0 KNN scoped isolation
        let knnPers = personalScope.objects(Memory.self)
            .nearest(to: Vector<Float>(unitVector(axis: 0)), on: \.embedding, limit: 10, distance: .l2)
            .snapshot()
        #expect(knnPers.map(\.object.content) == ["zephyr personal keyboard shortcuts"])

        // Cross-scope delete refuses and leaves foreign scope intact
        let gidAId = try #require(mGrpA.globalId)
        #expect(privateScope.object(Memory.self, globalId: gidAId) == nil)
        let fetchedA = try #require(groupAScope.object(Memory.self, globalId: gidAId))
        #expect(privateScope.delete(fetchedA) == false)
        #expect(groupAScope.count(Memory.self) == 1)

        // Departed group eviction removes ONLY group A, preserving local:private, personal:<uid>, and group B
        let evicted = try EngramScopeManager.evictDepartedGroups(activeGroupIds: [gidB], in: lattice)
        #expect(evicted[gidA]?.modelRowsDeleted == 1)
        #expect(evicted[gidB] == nil)
        #expect(groupAScope.count(Memory.self) == 0)
        #expect(privateScope.count(Memory.self) == 1)
        #expect(personalScope.count(Memory.self) == 1)
        #expect(groupBScope.count(Memory.self) == 1)
    }

    // MARK: - 3. Scope Moves: local:private <-> personal:<uid> <-> group:<gid>

    @Test func memoryVisibilityAndGroupExposureCleanlyMoveScopeKeysAndEdges() async throws {
        let dir = try tempDir("engram-v2-moves")
        defer { try? FileManager.default.removeItem(at: dir) }

        let uid = UUID()
        let gid = UUID()
        let url = EngramUnifiedStore.databaseURL(claudeDir: dir.path)
        let lattice = try EngramUnifiedStore.open(fileURL: url)
        defer { lattice.close() }

        // Configure "Orbital" as personal-synced
        try lattice.scoped(.personal(uid)).add(SyncConfig(project: "Orbital", policy: .sync))

        let tools = MemoryTools(
            unifiedRef: lattice.sendableReference,
            embedder: DeterministicEmbedder(),
            identity: StaticIdentityProvider(Principal(id: uid, kind: .user, displayName: "Jason"))
        )
        try await tools.prepareStorage()

        // 1) Remember a private memory -> lands in `"local:private"` even on a `.sync` project
        let privRes = try await tools.remember(RememberRequest(
            content: "private alpha draft note",
            topic: "architecture",
            project: "Orbital",
            isPrivate: true
        ))
        let privRow = try #require(lattice.object(Memory.self, globalId: privRes.id))
        #expect(EngramScopeManager.scope(of: privRow) == .localPrivate)
        #expect(lattice.scoped(.localPrivate).count(Memory.self) == 1)
        #expect(lattice.scoped(.personal(uid)).count(Memory.self) == 0)

        // Remember a second synced memory linked to nothing yet -> lands in `"personal:<uid>"`
        let pubRes = try await tools.remember(RememberRequest(
            content: "personal beta synced architecture",
            topic: "architecture",
            project: "Orbital",
            isPrivate: false
        ))
        let pubRow = try #require(lattice.object(Memory.self, globalId: pubRes.id))
        #expect(EngramScopeManager.scope(of: pubRow) == .personal(uid))

        // Add an edge between privRes and pubRes (initially in local:private since privRes is private)
        let edge = Edge(sourceGlobalId: privRes.id, targetGlobalId: pubRes.id, relation: .relatesTo, authorUserId: uid)
        try lattice.scoped(.localPrivate).add(edge)
        let edgeId = try #require(edge.globalId)

        // 2) Flip privRes to is_private: false via MemoryTools -> moves local:private -> personal:<uid>
        //    AND moves the shared edge into personal:<uid> because both endpoints are now in personal:<uid>!
        let unprivResult = try await tools.update(UpdateRequest(id: privRes.id, isPrivate: false))
        #expect(unprivResult.isError != true)
        #expect(EngramScopeManager.scope(of: try #require(lattice.object(Memory.self, globalId: privRes.id))) == .personal(uid))
        #expect(EngramScopeManager.scope(of: try #require(lattice.object(Edge.self, globalId: edgeId))) == .personal(uid))
        #expect(lattice.scoped(.localPrivate).count(Memory.self) == 0)
        #expect(lattice.scoped(.personal(uid)).count(Memory.self) == 2)

        // 3) Expose "Orbital" to group `gid` -> moves BOTH memories + edge personal:<uid> -> group:<gid>
        //    and upserts GroupProjectMap in group:<gid>
        let movedToGroup = try EngramScopeManager.exposeProject("Orbital", to: gid, userId: uid, in: lattice)
        #expect(movedToGroup == 2)
        #expect(lattice.scoped(.group(gid)).count(Memory.self) == 2)
        #expect(lattice.scoped(.personal(uid)).count(Memory.self) == 0)
        #expect(EngramScopeManager.scope(of: try #require(lattice.object(Edge.self, globalId: edgeId))) == .group(gid))
        #expect(lattice.scoped(.group(gid)).count(GroupProjectMap.self) == 1)

        // 4) Retract privRes via MemoryTools update(isPrivate: true) -> moves group:<gid> -> local:private
        //    AND retracts the incident edge to local:private so no private memory ID leaks in group:<gid>!
        let retractResult = try await tools.update(UpdateRequest(id: privRes.id, isPrivate: true))
        #expect(retractResult.isError != true)
        #expect(EngramScopeManager.scope(of: try #require(lattice.object(Memory.self, globalId: privRes.id))) == .localPrivate)
        #expect(EngramScopeManager.scope(of: try #require(lattice.object(Memory.self, globalId: pubRes.id))) == .group(gid))
        #expect(EngramScopeManager.scope(of: try #require(lattice.object(Edge.self, globalId: edgeId))) == .localPrivate)
        #expect(lattice.scoped(.localPrivate).count(Memory.self) == 1)
        #expect(lattice.scoped(.group(gid)).count(Memory.self) == 1)

        // 5) Move pubRes from group:<gid> -> personal:<uid> via unexposeProject(retractExisting: true)
        let movedBack = try EngramScopeManager.unexposeProject("Orbital", from: gid, userId: uid, retractExisting: true, in: lattice)
        #expect(movedBack == 1)
        #expect(EngramScopeManager.scope(of: try #require(lattice.object(Memory.self, globalId: pubRes.id))) == .personal(uid))
        #expect(lattice.scoped(.group(gid)).count(Memory.self) == 0)
        #expect(lattice.scoped(.personal(uid)).count(Memory.self) == 1)
    }

    // MARK: - 4. Non-Destructive Copy-Forward Migration & Idempotency

    @Test func nonDestructiveCopyForwardMigrationPreservesLegacyBytesAndIsIdempotent() throws {
        let dir = try tempDir("engram-v2-migrate")
        defer { try? FileManager.default.removeItem(at: dir) }

        let syncDir = dir.appendingPathComponent("sync", isDirectory: true)
        try FileManager.default.createDirectory(at: syncDir, withIntermediateDirectories: true)

        let uid = UUID()
        let teammate = UUID()
        let gidActive = UUID()
        let gidRevoked = UUID()

        let hubURL = dir.appendingPathComponent("memory.sqlite")
        let syncedURL = syncDir.appendingPathComponent("memory-synced.sqlite")
        let groupActiveURL = syncDir.appendingPathComponent("group-\(gidActive.uuidString).sqlite")
        let groupRevokedURL = syncDir.appendingPathComponent("group-\(gidRevoked.uuidString).sqlite.revoked")

        // Seed legacy v3 hub (`MemorySchemaV3.Memory`) to also prove read-only v3 compatibility!
        let mPrivId = UUID()
        let mLocalId = UUID()
        let mPersonalId = UUID()
        let mGroupOwnId = UUID()
        let edgePersonalId = UUID()
        do {
            let hub = try Lattice(
                MemorySchemaV3.Memory.self, Edge.self, Checkpoint.self,
                HookState.self, SessionState.self, SyncConfig.self,
                configuration: .init(fileURL: hubURL, migration: [3: Migration()])
            )
            try hub.add(SyncConfig(project: "SyncedProj", policy: .sync))
            try hub.add(SyncConfig(project: "LocalProj", policy: .local))
            try hub.add(SyncConfig(project: "TeamProj", policy: .local, exposedTeams: [gidActive.uuidString]))
            try hub.add(Checkpoint(title: "Migrate Sync v2", status: "active", project: "SyncedProj"))
            try hub.add(HookState(key: .adviseIncludeGroupMemories, value: "true"))
            try hub.add(SessionState(sessionId: "sess-1"))

            try hub.add(
                MemorySchemaV3.Memory(content: "private secret", topic: "sec", project: "SyncedProj", isPrivate: true, authorUserId: uid),
                preservingGlobalId: mPrivId
            )
            try hub.add(
                MemorySchemaV3.Memory(content: "local only note", topic: "notes", project: "LocalProj", isPrivate: false, authorUserId: uid),
                preservingGlobalId: mLocalId
            )
            try hub.add(
                MemorySchemaV3.Memory(content: "personal synced note", topic: "arch", project: "SyncedProj", isPrivate: false, authorUserId: uid),
                preservingGlobalId: mPersonalId
            )
            try hub.add(
                MemorySchemaV3.Memory(content: "my team note", topic: "team", project: "TeamProj", isPrivate: false, authorUserId: uid),
                preservingGlobalId: mGroupOwnId
            )
            try hub.add(
                Edge(sourceGlobalId: mPersonalId, targetGlobalId: mPersonalId, relation: .relatesTo, authorUserId: uid),
                preservingGlobalId: edgePersonalId
            )
            hub.checkpoint()
            hub.close()
        }

        // Seed legacy personal mirror (`sync/memory-synced.sqlite`) with a cross-device row + duplicate of mPersonalId
        let mCrossDeviceId = UUID()
        do {
            let synced = try Lattice(
                Memory.self, Edge.self, SyncConfig.self,
                configuration: .init(fileURL: syncedURL, migration: AgentMemorySchema.migrations)
            )
            try synced.add(
                Memory(content: "personal synced note", topic: "arch", project: "SyncedProj", isPrivate: false, authorUserId: uid),
                preservingGlobalId: mPersonalId
            )
            try synced.add(
                Memory(content: "from my laptop", topic: "arch", project: "SyncedProj", isPrivate: false, authorUserId: uid),
                preservingGlobalId: mCrossDeviceId
            )
            synced.checkpoint()
            synced.close()
        }

        // Seed active group spoke (`sync/group-<gidActive>.sqlite`)
        let mTeammateId = UUID()
        let edgeGroupId = UUID()
        do {
            let spoke = try Lattice(
                Memory.self, Edge.self, GroupProjectMap.self,
                configuration: .init(fileURL: groupActiveURL, migration: AgentMemorySchema.migrations)
            )
            try spoke.add(
                Memory(content: "teammate shared insight", topic: "ops", project: "team-repo", isPrivate: false, authorUserId: teammate),
                preservingGlobalId: mTeammateId
            )
            try spoke.add(
                Edge(sourceGlobalId: mGroupOwnId, targetGlobalId: mTeammateId, relation: .relatesTo, authorUserId: teammate),
                preservingGlobalId: edgeGroupId
            )
            try spoke.add(GroupProjectMap(memberUserId: teammate, localProject: "team-repo", groupProject: "TeamProj"))
            spoke.checkpoint()
            spoke.close()
        }

        // Seed a `.revoked` group spoke — MUST NOT be migrated!
        do {
            let revoked = try Lattice(
                Memory.self, Edge.self, GroupProjectMap.self,
                configuration: .init(fileURL: groupRevokedURL, migration: AgentMemorySchema.migrations)
            )
            try revoked.add(Memory(content: "revoked secret must not migrate", topic: "ops", project: "Old"))
            revoked.checkpoint()
            revoked.close()
        }

        // Snapshot raw bytes of all legacy files BEFORE migration
        let hubBytesBefore = try Data(contentsOf: hubURL)
        let syncedBytesBefore = try Data(contentsOf: syncedURL)
        let groupActiveBytesBefore = try Data(contentsOf: groupActiveURL)
        let groupRevokedBytesBefore = try Data(contentsOf: groupRevokedURL)

        let archiveDir = dir.appendingPathComponent("legacy-v1-backup", isDirectory: true)

        // First migration run
        let report1 = try EngramV2Migrator.migrateIfNeeded(
            claudeDir: dir.path,
            userId: uid,
            archiveDirectory: archiveDir
        )
        #expect(report1.status == .migrated)
        #expect(report1.memoriesCopied == 6) // priv + local + personal + crossDevice + groupOwn + teammate (deduped mPersonalId, ignored revoked)
        #expect(report1.edgesCopied == 2)
        #expect(report1.syncConfigsCopied == 3)
        #expect(report1.checkpointsCopied == 1)
        #expect(report1.hookStatesCopied == 1)
        #expect(report1.sessionStatesCopied == 1)
        #expect(report1.groupProjectMapsCopied == 1)
        #expect(report1.archivedFiles.count == 3)

        // Verify ALL legacy source files are byte-for-byte untouched!
        #expect(try Data(contentsOf: hubURL) == hubBytesBefore)
        #expect(try Data(contentsOf: syncedURL) == syncedBytesBefore)
        #expect(try Data(contentsOf: groupActiveURL) == groupActiveBytesBefore)
        #expect(try Data(contentsOf: groupRevokedURL) == groupRevokedBytesBefore)

        // Verify exact scoped placement in `memory-v2.sqlite`
        let dest = try EngramUnifiedStore.open(fileURL: EngramUnifiedStore.databaseURL(claudeDir: dir.path))
        defer { dest.close() }

        #expect(dest.scoped(.localPrivate).object(Memory.self, globalId: mPrivId)?.content == "private secret")
        #expect(dest.scoped(.localPrivate).object(Memory.self, globalId: mLocalId)?.content == "local only note")
        #expect(dest.scoped(.localPrivate).count(Memory.self) == 2)

        #expect(dest.scoped(.personal(uid)).object(Memory.self, globalId: mPersonalId)?.content == "personal synced note")
        #expect(dest.scoped(.personal(uid)).object(Memory.self, globalId: mCrossDeviceId)?.content == "from my laptop")
        #expect(dest.scoped(.personal(uid)).count(Memory.self) == 2)
        #expect(dest.scoped(.personal(uid)).object(Edge.self, globalId: edgePersonalId) != nil)

        #expect(dest.scoped(.group(gidActive)).object(Memory.self, globalId: mGroupOwnId)?.content == "my team note")
        #expect(dest.scoped(.group(gidActive)).object(Memory.self, globalId: mTeammateId)?.content == "teammate shared insight")
        #expect(dest.scoped(.group(gidActive)).count(Memory.self) == 2)
        #expect(dest.scoped(.group(gidActive)).object(Edge.self, globalId: edgeGroupId) != nil)
        #expect(dest.scoped(.group(gidActive)).count(GroupProjectMap.self) == 1)

        // Revoked spoke never migrated
        #expect(dest.scoped(.group(gidRevoked)).count(Memory.self) == 0)
        #expect(dest.count(Memory.self) == 6)

        // Idempotent second run (marker short-circuits immediately)
        let report2 = try EngramV2Migrator.migrateIfNeeded(claudeDir: dir.path, userId: uid)
        #expect(report2.status == .alreadyMigrated)
        #expect(report2.totalRowsCopied == 0)
        #expect(dest.count(Memory.self) == 6)

        // Forced re-run (crash-recovery path) is also 100% duplicate-free!
        let report3 = try EngramV2Migrator.migrateIfNeeded(claudeDir: dir.path, userId: uid, force: true)
        #expect(report3.status == .migrated)
        #expect(report3.memoriesCopied == 0)
        #expect(report3.edgesCopied == 0)
        #expect(dest.count(Memory.self) == 6)
        #expect(dest.count(Edge.self) == 2)
    }
}
