import Foundation
import Lattice
import EngramModels
import EngramMemoryCore

extension EntityNode {
    /// Converts this managed/detached ``EntityNode`` model row into a portable ``EntityNodeRecord``.
    public var record: EntityNodeRecord {
        EntityNodeRecord(
            entityId: entityId,
            tenant: tenant,
            kind: kind,
            canonicalSlug: canonicalSlug,
            owningPillarSlug: owningPillarSlug,
            repo: repo,
            headCommitSha: headCommitSha,
            freshnessLeaseUntil: freshnessLeaseUntil,
            visibility: visibility,
            metadataJson: metadataJson,
            updatedAt: updatedAt
        )
    }

    /// Initializes an ``EntityNode`` model row from a validated ``EntityNodeRecord``.
    public convenience init(record: EntityNodeRecord) {
        self.init(
            entityId: record.entityId,
            tenant: record.tenant,
            kind: record.kind,
            canonicalSlug: record.canonicalSlug,
            owningPillarSlug: record.owningPillarSlug,
            repo: record.repo,
            headCommitSha: record.headCommitSha,
            freshnessLeaseUntil: record.freshnessLeaseUntil,
            visibility: record.visibility,
            metadataJson: record.metadataJson,
            updatedAt: record.updatedAt
        )
    }
}

extension EntityEdge {
    /// Converts this managed/detached ``EntityEdge`` model row into a portable ``EntityEdgeRecord``.
    public var record: EntityEdgeRecord {
        EntityEdgeRecord(
            edgeId: edgeId,
            tenant: tenant,
            fromEntityId: fromEntityId,
            toEntityId: toEntityId,
            relation: relation,
            aboutMemoryId: aboutMemoryId,
            commitSha: commitSha,
            updatedAt: updatedAt
        )
    }

    /// Initializes an ``EntityEdge`` model row from a validated ``EntityEdgeRecord``.
    public convenience init(record: EntityEdgeRecord) {
        self.init(
            edgeId: record.edgeId,
            tenant: record.tenant,
            fromEntityId: record.fromEntityId,
            toEntityId: record.toEntityId,
            relation: record.relation,
            aboutMemoryId: record.aboutMemoryId,
            commitSha: record.commitSha,
            updatedAt: record.updatedAt
        )
    }
}
