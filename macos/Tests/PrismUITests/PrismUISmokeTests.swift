import Foundation
import Testing
@testable import PrismUI
@testable import PrismCore

@Suite("PrismUI Smoke Tests")
struct PrismUISmokeTests {
    @Test("Loader labels cover all ModLoaderType cases")
    @MainActor
    func loaderBadgesCoverAllTypes() {
        for loader in ModLoaderType.allCases {
            let pill = LoaderBadgePill(loader: loader)
            #expect(!pill.loader.displayName.isEmpty)
        }
    }

    @Test("Workspace tabs use literal non-sparkle SF Symbols")
    func workspaceTabsAvoidSparkles() {
        for tab in InstanceWorkspaceTab.allCases {
            #expect(!tab.icon.isEmpty)
            #expect(!tab.icon.contains("sparkle"))
        }
    }

    @Test("DemoStorageSeeder populates isolated demo storage with icons, mods, worlds, servers, and skin+cape")
    @MainActor
    func demoStorageSeederPopulatesIsolatedData() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-demo-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let model = PrismAppModel(paths: PrismPaths(dataRoot: tempDir))
        let primary = try DemoStorageSeeder.seed(into: model)

        #expect(model.instanceStore.instances.count >= 8)
        #expect(model.accountStore.accounts.count == 2)
        #expect(model.accountStore.defaultAccount?.profile?.skin.pngData != nil)
        #expect(model.accountStore.defaultAccount?.profile?.capes.first?.pngData != nil)
        #expect(ResourceScanner.scan(kind: .mod, in: primary).count >= 5)
        #expect(MinecraftWorldInfo.scanWorlds(in: primary).count == 2)
        #expect(SavedServerEntry.loadServers(from: primary.serversDatURL).count == 3)
        #expect(!model.launchCoordinator.session(for: primary.id).logs.isEmpty)
    }
}
