import EngramLattice
import EngramMemoryCore
import EngramModels
import EngramTestSupport
import Foundation
import Lattice
import Testing

@Suite("AgentMemorySchema v6 -> v7 Subcortex Entity Graph Migration & Sync")
struct EntityGraphSchemaMigrationTests {

    private func tempDirectory(_ label: String) throws -> URL {
        let dir = try EngramTestFixtureRoot.directory()
            .appendingPathComponent("entity-graph-v7-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func currentVersionIsSevenWithAdditiveMigrationEntry() {
        #expect(AgentMemorySchema.currentVersion == 7)
        #expect(AgentMemorySchema.migrations[7] != nil)
        #expect(AgentMemorySchema.migrations[6] != nil)
        #expect(AgentMemorySchema.migrations[5] != nil)
        #expect(AgentMemorySchema.migrations[4] != nil)
    }

    @Test func agentMemoryStoreMigratesCleanlyFromV6ToV7AndPersistsEntitiesAndEdges() async throws {
        let dir = try tempDirectory("v6-to-v7-agent-store")
        defer { try? FileManager.default.removeItem(at: dir) }

        let binding = AgentMemoryBinding(agentId: UUID(), displayName: "Subcortex Scout")
        let file = AgentMemoryStore.fileURL(binding: binding, directory: dir)

        // 1. Author a genuine v6 SQLite database without EntityNode or EntityEdge registered.
        let v6Schema: [any Model.Type] = [
            Memory.self, Edge.self, Checkpoint.self, HookState.self, SyncConfig.self,
            GroupProjectMap.self, AgentMemoryGraph.self, AgentMemoryTransferManifest.self,
            AgentMemoryWriterFence.self,
        ]
        let v6MemoryId: UUID
        do {
            let v6 = try Lattice(
                for: v6Schema,
                configuration: .init(
                    fileURL: file,
                    migration: [
                        4: Migration((from: MemorySchemaV3.Memory.self, to: Memory.self), blocks: { old, new in
                            new.embeddingPending = old.embedding.isEmpty
                        }),
                        5: Migration(),
                        6: Migration(),
                    ],
                    busyTimeoutMs: 2_000,
                    localHistory: .fullAuditLog
                )
            )
            try v6.add(
                AgentMemoryGraph(agentId: binding.agentId, graphId: binding.graphId),
                preservingGlobalId: binding.graphId
            )
            let memory = Memory(
                content: "Nursery topology routes service:orbital-server health to pillar:platform",
                topic: "architecture",
                project: "Orbital",
                importance: 4,
                authorUserId: binding.agentId
            )
            try v6.add(memory)
            v6MemoryId = try #require(memory.globalId)
            v6.checkpoint()
            v6.close()
        }

        // 2. Reopen via AgentMemoryStore.open (v7), verifying zero data loss on v6 rows.
        let store = try AgentMemoryStore.open(binding: binding, directory: dir)
        let recalled = try await store.recall(.init(query: "Nursery topology", depth: 0))
        #expect(recalled.hits.contains { $0.memory.id == v6MemoryId && $0.memory.importance == 4 })

        // 3. Persist EntityNode + EntityEdge rows (including an about_entity link to the migrated v6 memory).
        let lattice = try #require(await store.privateGraphReference.resolve())
        let now = Date(timeIntervalSince1970: 1_788_950_000)
        let leaseUntil = now.addingTimeInterval(600)
        let serviceEntityId = UUID()
        let pillarEntityId = UUID()
        let structuralEdgeId = UUID()
        let aboutEdgeId = UUID()

        try lattice.withTransaction {
            try lattice.add(EntityNode(
                entityId: serviceEntityId,
                tenant: "canary",
                kind: "service",
                canonicalSlug: "service:orbital-server",
                owningPillarSlug: "pillar:platform",
                repo: "canary-technologies-corp/orbital-monorepo",
                headCommitSha: "049d0c5de1111111111111111111111111111111",
                freshnessLeaseUntil: leaseUntil,
                visibility: "tenant",
                metadataJson: "{\"port\":8080,\"tier\":\"ring0\"}",
                updatedAt: now
            ))
            try lattice.add(EntityNode(
                entityId: pillarEntityId,
                tenant: "canary",
                kind: "pillar",
                canonicalSlug: "pillar:platform",
                owningPillarSlug: nil,
                repo: nil,
                headCommitSha: nil,
                freshnessLeaseUntil: nil,
                visibility: "group",
                metadataJson: "{}",
                updatedAt: now
            ))
            try lattice.add(EntityEdge(
                edgeId: structuralEdgeId,
                tenant: "canary",
                fromEntityId: serviceEntityId,
                toEntityId: pillarEntityId,
                relation: "owned_by_pillar",
                aboutMemoryId: nil,
                commitSha: "049d0c5de1111111111111111111111111111111",
                updatedAt: now
            ))
            try lattice.add(EntityEdge(
                edgeId: aboutEdgeId,
                tenant: "canary",
                fromEntityId: serviceEntityId,
                toEntityId: serviceEntityId,
                relation: "about_entity",
                aboutMemoryId: v6MemoryId,
                commitSha: "049d0c5de1111111111111111111111111111111",
                updatedAt: now
            ))
        }

        // 4. Query via @Indexed columns and verify round-trip + AgentMemoryTransfer v7 seal/verify.
        let matchedService = try #require(
            lattice.objects(EntityNode.self)
                .where { $0.tenant == "canary" && $0.canonicalSlug == "service:orbital-server" }
                .first
        )
        let serviceRecord = matchedService.record
        try serviceRecord.validate()
        #expect(serviceRecord.entityId == serviceEntityId)
        #expect(serviceRecord.owningPillarSlug == "pillar:platform")
        #expect(serviceRecord.repo == "canary-technologies-corp/orbital-monorepo")
        #expect(serviceRecord.isLeaseFresh(at: now))

        let outgoingEdges = lattice.objects(EntityEdge.self)
            .where { $0.tenant == "canary" && $0.fromEntityId == serviceEntityId }
            .snapshot()
        #expect(outgoingEdges.count == 2)
        #expect(outgoingEdges.contains { $0.edgeId == aboutEdgeId && $0.aboutMemoryId == v6MemoryId })
        #expect(outgoingEdges.contains { $0.edgeId == structuralEdgeId && $0.toEntityId == pillarEntityId })

        let seal = try AgentMemoryTransfer.seal(in: lattice, binding: binding)
        #expect(seal.schemaVersion == 7)
        #expect(seal.tableCounts["EntityNode"] == 2)
        #expect(seal.tableCounts["EntityEdge"] == 2)

        let targetURL = dir.appendingPathComponent("replica.sqlite")
        let target = try Lattice(
            for: AgentMemoryStore.schema,
            configuration: AgentMemoryStore.configuration(fileURL: targetURL)
        )
        defer { target.close() }
        let wire = try JSONEncoder().encode(ServerSentEvent.auditLog(Array(lattice.eventsAfter(globalId: nil))))
        #expect(try target.receive(wire).count > 0)
        let verified = try AgentMemoryTransfer.verify(in: target, expected: seal)
        #expect(verified.isReady, "\(verified.reason): \(verified.actualCounts)")
        #expect(target.objects(EntityNode.self).count == 2)
        #expect(target.objects(EntityEdge.self).count == 2)
    }

    @Test func unifiedSyncV2StoreMigratesV6ToV7AndIsolatesEntityScopes() throws {
        let dir = try tempDirectory("v6-to-v7-unified")
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = EngramUnifiedStore.databaseURL(claudeDir: dir.path)
        let groupA = UUID()
        let groupB = UUID()

        // 1. Seed a v6 unified store prior to EntityNode/EntityEdge registration.
        let v6UnifiedModels: [any Model.Type] = [
            Memory.self, Edge.self, Checkpoint.self, HookState.self,
            SessionState.self, SyncConfig.self, GroupProjectMap.self,
        ]
        do {
            let v6 = try Lattice(
                for: v6UnifiedModels,
                configuration: .init(
                    fileURL: dbURL,
                    migration: [4: Migration(), 5: Migration(), 6: Migration()],
                    busyTimeoutMs: 2_000,
                    localHistory: .boundedHeaderRing(maxRows: EngramUnifiedStore.boundedHeaderRingMaxRows)
                )
            )
            try v6.scoped(.group(groupA)).add(Memory(content: "Existing v6 group A memory", project: "Orbital"))
            v6.close()
        }

        // 2. Upgrade to v7 via EngramUnifiedStore.open and verify scoped EntityNode/EntityEdge isolation.
        let unified = try EngramUnifiedStore.open(fileURL: dbURL)
        defer { unified.close() }

        #expect(unified.scoped(.group(groupA)).objects(Memory.self).count == 1)

        let nodeAId = UUID()
        let nodeBId = UUID()
        try unified.scoped(.group(groupA)).add(EntityNode(
            entityId: nodeAId,
            tenant: "canary",
            kind: "service",
            canonicalSlug: "service:payments",
            owningPillarSlug: "pillar:fintech",
            visibility: "group"
        ))
        try unified.scoped(.group(groupB)).add(EntityNode(
            entityId: nodeBId,
            tenant: "canary",
            kind: "service",
            canonicalSlug: "service:DefenseTripwire",
            owningPillarSlug: "pillar:sec-agent",
            visibility: "pillar"
        ))
        try unified.scoped(.group(groupB)).add(EntityEdge(
            tenant: "canary",
            fromEntityId: nodeBId,
            toEntityId: nodeBId,
            relation: "governed_by_spec"
        ))

        #expect(unified.scoped(.group(groupA)).objects(EntityNode.self).count == 1)
        #expect(unified.scoped(.group(groupA)).objects(EntityNode.self).first?.canonicalSlug == "service:payments")
        #expect(unified.scoped(.group(groupB)).objects(EntityNode.self).count == 1)
        #expect(unified.scoped(.group(groupB)).objects(EntityEdge.self).count == 1)
        #expect(unified.scoped(.localPrivate).objects(EntityNode.self).count == 0)

        // Evicting group B removes its EntityNode and EntityEdge rows locally without touching group A.
        let evicted = try EngramScopeManager.evictDepartedGroups(activeGroupIds: [groupA], in: unified)
        #expect(evicted[groupB] != nil)
        #expect(unified.scoped(.group(groupB)).objects(EntityNode.self).count == 0)
        #expect(unified.scoped(.group(groupB)).objects(EntityEdge.self).count == 0)
        #expect(unified.scoped(.group(groupA)).objects(EntityNode.self).count == 1)
    }
}
