import Foundation

/// Portable bounds and invariants for Subcortex `"Authoritative Now"` entity
/// nodes and edges across Apple, Linux, and Postgres backends.
public enum SubcortexEntityFieldLimits {
    public static let tenantMaxBytes = 128
    public static let kindMaxBytes = 128
    public static let slugMaxBytes = 512
    public static let repoMaxBytes = 512
    public static let relationMaxBytes = 128
    public static let commitShaMaxBytes = 64
    public static let metadataMaxBytes = 32_768

    public static let allowedVisibilities: Set<String> = [
        "tenant",
        "group",
        "pillar",
        "private",
    ]

    public static func validateRequiredToken(
        _ value: String,
        field: String,
        maxBytes: Int
    ) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == value else {
            throw MemoryServiceError.invalidArguments("'\(field)' must be non-empty without surrounding whitespace")
        }
        guard !value.utf8.contains(0), value.utf8.count <= maxBytes else {
            throw MemoryServiceError.invalidArguments("'\(field)' exceeds \(maxBytes) UTF-8 bytes or contains NUL")
        }
    }

    public static func validateOptionalToken(
        _ value: String?,
        field: String,
        maxBytes: Int
    ) throws {
        guard let value else { return }
        try validateRequiredToken(value, field: field, maxBytes: maxBytes)
    }

    public static func validateCommitSha(_ value: String?, field: String) throws {
        guard let value else { return }
        guard (7...commitShaMaxBytes).contains(value.utf8.count),
              value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) }) else {
            throw MemoryServiceError.invalidArguments("'\(field)' must be a 7-64 character hex commit SHA")
        }
    }

    public static func validateMetadataJson(_ metadataJson: String) throws {
        guard !metadataJson.utf8.contains(0),
              metadataJson.utf8.count <= metadataMaxBytes else {
            throw MemoryServiceError.invalidArguments("'metadataJson' exceeds \(metadataMaxBytes) UTF-8 bytes or contains NUL")
        }
        guard let data = metadataJson.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data),
              parsed is [String: Any] else {
            throw MemoryServiceError.invalidArguments("'metadataJson' must be a valid JSON object")
        }
    }
}

/// Platform-portable transport DTO for ``EntityNode`` (Engram v0.18.0 / schema v7).
public struct EntityNodeRecord: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID { entityId }

    public var entityId: UUID
    public var tenant: String
    public var kind: String
    public var canonicalSlug: String
    public var owningPillarSlug: String?
    public var repo: String?
    public var headCommitSha: String?
    public var freshnessLeaseUntil: Date?
    public var visibility: String
    public var metadataJson: String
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

    /// Returns `true` when this entity has no lease deadline or its lease
    /// strictly outlives `referenceDate` (fail-closed at expiry boundary).
    public func isLeaseFresh(at referenceDate: Date = Date()) -> Bool {
        guard let freshnessLeaseUntil else { return true }
        return freshnessLeaseUntil > referenceDate
    }

    public func validate() throws {
        try SubcortexEntityFieldLimits.validateRequiredToken(
            tenant, field: "tenant", maxBytes: SubcortexEntityFieldLimits.tenantMaxBytes)
        try SubcortexEntityFieldLimits.validateRequiredToken(
            kind, field: "kind", maxBytes: SubcortexEntityFieldLimits.kindMaxBytes)
        try SubcortexEntityFieldLimits.validateRequiredToken(
            canonicalSlug, field: "canonicalSlug", maxBytes: SubcortexEntityFieldLimits.slugMaxBytes)
        try SubcortexEntityFieldLimits.validateOptionalToken(
            owningPillarSlug, field: "owningPillarSlug", maxBytes: SubcortexEntityFieldLimits.slugMaxBytes)
        try SubcortexEntityFieldLimits.validateOptionalToken(
            repo, field: "repo", maxBytes: SubcortexEntityFieldLimits.repoMaxBytes)
        try SubcortexEntityFieldLimits.validateCommitSha(headCommitSha, field: "headCommitSha")
        guard SubcortexEntityFieldLimits.allowedVisibilities.contains(visibility) else {
            throw MemoryServiceError.invalidArguments("'visibility' must be one of \(SubcortexEntityFieldLimits.allowedVisibilities.sorted().joined(separator: ", "))")
        }
        try SubcortexEntityFieldLimits.validateMetadataJson(metadataJson)
    }
}

/// Platform-portable transport DTO for ``EntityEdge`` (Engram v0.18.0 / schema v7).
public struct EntityEdgeRecord: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID { edgeId }

    public var edgeId: UUID
    public var tenant: String
    public var fromEntityId: UUID
    public var toEntityId: UUID
    public var relation: String
    public var aboutMemoryId: UUID?
    public var commitSha: String?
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

    public var isAboutEntityMemoryLink: Bool {
        relation == "about_entity" && aboutMemoryId != nil
    }

    public func validate() throws {
        try SubcortexEntityFieldLimits.validateRequiredToken(
            tenant, field: "tenant", maxBytes: SubcortexEntityFieldLimits.tenantMaxBytes)
        try SubcortexEntityFieldLimits.validateRequiredToken(
            relation, field: "relation", maxBytes: SubcortexEntityFieldLimits.relationMaxBytes)
        try SubcortexEntityFieldLimits.validateCommitSha(commitSha, field: "commitSha")
        if relation == "about_entity", aboutMemoryId == nil {
            throw MemoryServiceError.invalidArguments("'aboutMemoryId' is required when relation is 'about_entity'")
        }
    }
}

/// Bicameral Subcortex join result pairing an `"Authoritative Now"` entity
/// node with its structural edges and `"Experiential Why"` memories.
public struct BicameralEntityMatch: Sendable, Codable, Equatable {
    public var entity: EntityNodeRecord
    public var edges: [EntityEdgeRecord]
    public var aboutMemories: [MemoryRecord]

    public init(
        entity: EntityNodeRecord,
        edges: [EntityEdgeRecord] = [],
        aboutMemories: [MemoryRecord] = []
    ) {
        self.entity = entity
        self.edges = edges
        self.aboutMemories = aboutMemories
    }
}

extension AdviseAssembly {
    /// Renders `"Authoritative Now"` entity context inside `POST /advise` blocks
    /// using 4-space prompt-injection fencing on untrusted metadata fields so
    /// external connector attributes cannot forge Markdown headings or instructions.
    public static func entitySection(entities: [EntityNodeRecord]) -> String? {
        guard !entities.isEmpty else { return nil }
        var lines: [String] = []
        for entity in entities {
            var header = "- [entity:\(entity.entityId.uuidString.lowercased())] [\(entity.kind)] \(entity.canonicalSlug)"
            if let pillar = entity.owningPillarSlug, !pillar.isEmpty {
                header += " (pillar: \(pillar))"
            }
            if let repo = entity.repo, !repo.isEmpty {
                if let sha = entity.headCommitSha, !sha.isEmpty {
                    header += " [\(repo)@\(sha.prefix(12))]"
                } else {
                    header += " [\(repo)]"
                }
            }
            let summary = ForeignContentFence.fenced(header + "\nmetadata: " + entity.metadataJson)
            lines.append(summary)
        }
        return "## Authoritative entities\n\n" + lines.joined(separator: "\n")
    }
}
