import Foundation
import Lattice

/// Authoritative-Now structural node in the bicameral Subcortex entity graph
/// (Engram schema v7 / v0.18.0).
///
/// Pairs with experiential ``Memory`` rows linked via ``EntityEdge``
/// (`aboutMemoryId`) so agents can traverse live service, pillar, repository,
/// spec-rule, incident, and customer topology alongside historical reasoning
/// under fail-closed tenant, visibility, and freshness-lease boundaries.
@Model @Detached
public final class EntityNode {
    /// Stable globally unique identifier for this entity node.
    @Indexed()
    public var entityId: UUID

    /// Tenant / workspace partition owning this entity (e.g. `"canary"`).
    @Indexed()
    public var tenant: String

    /// Structural entity kind (e.g. `"service"`, `"pillar"`, `"repo"`,
    /// `"spec_rule"`, `"incident"`, `"customer_account"`).
    public var kind: String

    /// Canonical slug identifying this entity within `tenant`
    /// (e.g. `"service:orbital-server"`).
    @Indexed()
    public var canonicalSlug: String

    /// Owning pillar slug for topology and air-gap routing (`nil` when unowned).
    public var owningPillarSlug: String?

    /// Backing repository identifier when code-backed.
    public var repo: String?

    /// Commit SHA at which this entity state was observed, when code/spec-backed.
    public var headCommitSha: String?

    /// Lease deadline after which external/protected entity state is stale unless renewed.
    public var freshnessLeaseUntil: Date?

    /// Visibility classification (`"tenant"`, `"group"`, `"pillar"`, `"private"`).
    public var visibility: String

    /// Canonical JSON object string carrying kind-specific structured attributes.
    public var metadataJson: String

    /// Last authoritative update timestamp.
    public var updatedAt: Date

    public init(
        entityId: UUID = UUID(),
        tenant: String,
        kind: String,
        canonicalSlug: String,
        owningPillarSlug: String? = nil,
        repo: String? = nil,
        headCommitSha: String? = nil,
        freshnessLeaseUntil: Date? = nil,
        visibility: String = "tenant",
        metadataJson: String = "{}",
        updatedAt: Date = Date()
    ) {
        self.entityId = entityId
        self.tenant = tenant
        self.kind = kind
        self.canonicalSlug = canonicalSlug
        self.owningPillarSlug = owningPillarSlug
        self.repo = repo
        self.headCommitSha = headCommitSha
        self.freshnessLeaseUntil = freshnessLeaseUntil
        self.visibility = visibility
        self.metadataJson = metadataJson
        self.updatedAt = updatedAt
    }
}
