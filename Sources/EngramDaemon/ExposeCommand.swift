import ArgumentParser
import EngramKit
import EngramModels
import Foundation
import Lattice

/// `memory-sync expose <project> <groupId>` — the CLI-only exposure path.
///
/// Sign-in is Visualizer-only today, so the headless bootstrap (and the
/// two-account E2E demo) needs a way to share a project with a group
/// without the UI. This writes the same `SyncConfig.exposedGroups` row the
/// sidebar's checklist writes.
///
/// It must go through Lattice rather than `sqlite3`: a raw SQL write
/// bypasses the audit log, so the daemon's IPC relay would never see the
/// change and the project would silently never sync.
struct ExposeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "expose",
        abstract: "Share a local project with a group (or stop sharing it).",
        discussion: """
        Writes SyncConfig.exposedGroups in ~/.claude/memory.sqlite, which the
        running daemon observes to rebuild that group's channel filter.

        Un-sharing stops FUTURE sharing only — memories the group already
        received stay with the group (retract an individual memory by
        marking it private).
        """
    )

    @Argument(help: "Local project name (as it appears in your memories).")
    var project: String

    @Argument(help: "Group UUID (see `memory-sync groups`).")
    var groupId: String

    @Flag(name: .long, help: "Stop sharing this project with the group.")
    var unshare: Bool = false

    func run() async throws {
        guard let gid = UUID(uuidString: groupId) else {
            throw ValidationError("'\(groupId)' is not a valid group UUID")
        }
        let claudeDir = NSHomeDirectory() + "/.claude"
        let me = GroupDirectory.currentUserId()
        let unifiedPath = SyncService.unifiedDbPath(claudeDir: claudeDir)
        let legacyPath = claudeDir + "/memory.sqlite"
        guard FileManager.default.fileExists(atPath: unifiedPath)
                || FileManager.default.fileExists(atPath: legacyPath) else {
            throw ValidationError("No memory database at \(unifiedPath) or \(legacyPath)")
        }

        // Open unified `memory-v2.sqlite` (copying forward from legacy stores if needed)
        // with `localHistory: .boundedHeaderRing(maxRows: 8_192)` so the running daemon
        // observes the SyncConfig + `scopeKey` move cleanly across processes.
        let lattice = try SyncService.openUnifiedLattice(
            claudeDir: claudeDir,
            userId: me,
            migrateLegacy: true
        )

        let moved: Int
        if unshare {
            moved = try EngramScopeManager.unexposeProject(
                project,
                from: gid,
                userId: me,
                retractExisting: false,
                in: lattice
            )
        } else {
            moved = try EngramScopeManager.exposeProject(
                project,
                to: gid,
                userId: me,
                in: lattice
            )
        }

        let action = unshare ? "No longer sharing" : "Sharing"
        print("\(action) '\(project)' with group \(gid.uuidString).")
        if !unshare {
            print("Moved \(moved) memory row(s) into scope \(EngramScope.group(gid).key) and recorded project mapping.")
        } else {
            print("Memories already shared remain in scope \(EngramScope.group(gid).key) (moved: \(moved)).")
        }
    }
}

/// `memory-sync groups` — list memberships from the daemon-written
/// directory, so the CLI flow can discover group ids without the app.
struct GroupsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "groups",
        abstract: "List the groups you belong to (from the daemon's directory)."
    )

    func run() async throws {
        guard let file = GroupDirectory.load() else {
            print("No group directory yet (~/.claude/sync/groups.json).")
            print("Sign in and let the sync daemon run once.")
            return
        }
        if file.groups.isEmpty {
            print("You are not a member of any groups.")
            return
        }
        if let selfId = file.selfUserId {
            print("You: \(selfId.uuidString)")
        }
        for group in file.groups.sorted(by: { $0.name < $1.name }) {
            let role = group.myRole.map { " [\($0)]" } ?? ""
            let kind = (group.root ?? false) ? "org" : "team"
            print("\(group.id.uuidString)  \(group.name)\(role)  (\(kind))")
        }
    }
}
