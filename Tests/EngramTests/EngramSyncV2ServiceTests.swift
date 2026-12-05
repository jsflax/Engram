import EngramKit
import EngramModels
import Foundation
import Lattice
import Testing

@Suite("Engram SyncService v2 Helpers")
struct EngramSyncV2ServiceTests {

    @Test func syncV2EndpointAndInitialScopesNeverSubscribeLocalPrivate() {
        #expect(SyncService.syncV2Endpoint(from: "https://engramdb.io").absoluteString == "wss://engramdb.io/sync/v2")
        #expect(SyncService.syncV2Endpoint(from: "http://127.0.0.1:8080/").absoluteString == "ws://127.0.0.1:8080/sync/v2")

        let uid = UUID()
        let gid1 = UUID()
        let gid2 = UUID()

        let scopes = SyncService.initialSyncV2Scopes(
            userId: uid,
            personalSyncEnabled: true,
            permittedGroupIds: [gid2, gid1, gid1]
        )
        #expect(scopes.contains(EngramScope.personal(uid).key))
        #expect(scopes.contains(EngramScope.group(gid1).key))
        #expect(scopes.contains(EngramScope.group(gid2).key))
        #expect(!scopes.contains(EngramScope.localPrivateKey))
        #expect(scopes.count == 3)

        let groupOnly = SyncService.initialSyncV2Scopes(
            userId: uid,
            personalSyncEnabled: false,
            permittedGroupIds: [gid1]
        )
        #expect(groupOnly == [EngramScope.group(gid1).key])
    }

    @Test func unifiedConfigurationUsesBoundedHeaderRing8192AndInteractiveTimeout() {
        let cfg = SyncService.unifiedConfiguration(dbPath: "/tmp/engram-v2-config-test.sqlite")
        #expect(cfg.busyTimeoutMs == SyncService.daemonHubBusyTimeoutMs)
        #expect(cfg.localHistory == .boundedHeaderRing(maxRows: 8_192))
        #expect(cfg.localHistoryWasCustomized)
        #expect(cfg.migration != nil)
    }
}
