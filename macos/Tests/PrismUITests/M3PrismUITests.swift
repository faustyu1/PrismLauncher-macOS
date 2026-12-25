import Foundation
import Testing
import SwiftUI
@testable import PrismUI
@testable import PrismCore

@Suite("M3-M6 PrismUI Views & 3D Skin Scene Tests")
struct M3PrismUITests {
    @Test("All major Liquid Glass SwiftUI views and SceneKit 3D skin scene initialize cleanly")
    @MainActor
    func viewsInitializeOnMainActor() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-swift-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let model = PrismAppModel(paths: PrismPaths(dataRoot: tempDir))
        let inst = try model.instanceStore.createInstance(
            name: "Test Fabric",
            minecraftVersion: "1.21.4",
            modLoader: .fabric,
            modLoaderVersion: "0.16.10"
        )

        _ = MainWindowView(model: model).body
        _ = ConsoleLogView(model: model, instanceID: inst.id).body
        _ = InstanceWorkspaceView(model: model, instanceID: inst.id).body
        _ = NewInstanceSheet(model: model) { _ in }.body
        _ = SetupWizardView(model: model).body
        _ = AccountsManagerView(model: model).body
        _ = PrismSettingsView(model: model).body
        _ = PrismMenuBarView(model: model).body
        _ = ResourceBrowserSheet(model: model, instance: inst, kind: .mod).body
        _ = ResourcesTableView(model: model, instance: inst, kind: .mod).body

        // Verify SceneKit 3D skin scene constructs character hierarchy (head, hat, torso, arms, legs, camera)
        let scene = MinecraftSkin3DView.buildScene(skinData: nil, capeData: nil, isSlim: true, animateWalk: false)
        #expect(scene.rootNode.childNodes.count >= 2)

        // Verify built-in PrismLauncher icons resolve cleanly via IconCatalog
        let iconsDir = tempDir.appendingPathComponent("icons", isDirectory: true)
        #expect(IconCatalog.shared.image(forKey: "default", iconsDir: iconsDir) != nil)
        #expect(IconCatalog.shared.image(forKey: "fabric", iconsDir: iconsDir) != nil)
        #expect(IconCatalog.shared.image(forKey: "neoforge", iconsDir: iconsDir) != nil)
        #expect(IconCatalog.shared.image(forKey: "forge", iconsDir: iconsDir) != nil)
        #expect(IconCatalog.shared.image(forKey: "creeper", iconsDir: iconsDir) != nil)

        #expect(PlaytimeFormatter.format(0) == "Never played")
        #expect(PlaytimeFormatter.format(3665) == "1h 1m")
    }
}
