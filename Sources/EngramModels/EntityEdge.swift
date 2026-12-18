import Foundation
import Lattice

/// Directed structural or bicameral (`about_entity` -> `aboutMemoryId`) edge
/// in the Subcortex entity graph (Engram schema v7 / v0.18.0).
@Model @Detached
public final class EntityEdge {
    /// Stable globally unique identifier for this entity edge.
    @Indexed()
    public var edgeId: UUID

    /// Tenant / workspace partition owning this edge.
    @Indexed()
    public var tenant: String

    /// Source `EntityNode.entityId`.
    @Indexed()
    public var fromEntityId: UUID

    /// Target `EntityNode.entityId` (for entity-to-entity edges, or equal to
    /// `fromEntityId` on self-anchored `about_entity` memory links).
    @Indexed()
    public var toEntityId: UUID

    /// Edge relation slug (e.g. `"depends_on"`, `"owned_by_pillar"`,
    /// `"governed_by_spec"`, `"about_entity"`).
    public var relation: String

    /// Optional experiential `Memory` globalId bridged by this edge.
    public var aboutMemoryId: UUID?

    /// Optional commit SHA pinning the structural observation.
    public var commitSha: String?

    /// Last authoritative update timestamp.
    public var updatedAt: Date

    public init(
        edgeId: UUID = UUID(),
        tenant: String,
        fromEntityId: UUID,
        toEntityId: UUID,
        relation: String,
        aboutMemoryId: UUID? = nil,
        commitSha: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.edgeId = edgeId
        self.tenant = tenant
        self.fromEntityId = fromEntityId
        self.toEntityId = toEntityId
        self.relation = relation
        self.aboutMemoryId = aboutMemoryId
        self.commitSha = commitSha
        self.updatedAt = updatedAt
    }
}
