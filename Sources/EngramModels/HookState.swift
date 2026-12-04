import Lattice
import Foundation

/// Global key-value state for hooks (maintenance tracking).
@Model
public final class HookState {
    @LatticeEnum
    public enum Key: String, Codable, Sendable {
        case maintenanceLastRunTimestamp = "maintenance.lastRunTimestamp"
        case maintenanceActive = "maintenance.active"
        /// Initially seeded AuditLog primary key or the last best-effort
        /// completion baseline. Completion excludes concurrent
        /// writes through that head as well; audit rows lack writer origin.
        /// The trigger
        /// counts qualifying audit rows ABOVE this watermark instead of
        /// scanning every `tableName = 'Memory'` row for a timestamp window
        /// — the rowid restriction keeps the count off the table pages
        /// (measured on a 3.96M-row audit log: 3.8s → 0.05s).
        case maintenanceAuditWatermark = "maintenance.auditWatermark"
        /// Per-device opt-out: when "false", the advise hook excludes
        /// teammates' group-shared memories from context injection.
        /// Absent/any-other-value = included (beta default is ON).
        case adviseIncludeGroupMemories = "advise.includeGroupMemories"
        /// Embedding-space version of this database's stored vectors —
        /// consumed by EmbeddingMigration. Rides IN the DB (it describes
        /// the rows, so it must travel with them). Absent = v1. Older
        /// binaries never hydrate this row: every HookState read is
        /// key-filtered SQL-side, so an unknown enum value never reaches
        /// their decoder.
        case embeddingSpaceVersion = "embedding.spaceVersion"
        /// Unix time of the last ADMITTED session-learner spawn (the
        /// spawn gate itself is file-based: SpawnAdmission). Visibility only.
        case learnerLastSpawnAt = "learner.lastSpawnAt"
        /// Host-owned metadata travels with a scoped graph, never as a memory body.
        case agentSessionLearningReceipt = "agent.sessionLearning.receipt"
        case agentSessionLearningGate = "agent.sessionLearning.gate"
        /// Append-only recovery metadata leaves the original uncertain receipt intact.
        case agentSessionLearningRecovery = "agent.sessionLearning.recovery"
        /// Idempotent copy-forward migration marker for unified `memory-v2.sqlite` (Sync v2 / Epoch 10).
        case syncV2MigrationMarker = "syncV2.migrationMarker"
    }

    /// The state key.
    public var key: Key = .maintenanceLastRunTimestamp

    /// The state value (stored as string, parsed by consumer).
    public var value: String

    /// When this state was last updated.
    public var updatedAt: Date

    public init(key: Key, value: String, updatedAt: Date = Date()) {
        self.key = key
        self.value = value
        self.updatedAt = updatedAt
    }
}

/// Per-session state for hooks. One row per Claude Code session.
@Model
public final class SessionState {
    /// Claude Code session ID.
    @Unique()
    public var sessionId: String

    /// Whether the stop hook has already fired for this session.
    public var stopNudgeSent: Bool = false

    /// Number of tool calls in this session (for throttled learning nudge).
    public var toolCallCount: Int = 0

    /// Tool call count at which the last learning nudge was sent.
    public var learningNudgeLastToolCount: Int = 0

    /// When this state was last updated.
    public var updatedAt: Date

    public init(sessionId: String, updatedAt: Date = Date()) {
        self.sessionId = sessionId
        self.updatedAt = updatedAt
    }
}
