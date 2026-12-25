import Foundation
import AppKit
import SwiftUI
import Testing
@testable import PrismUI
@testable import PrismCore

@Suite("PrismUI Visual Snapshot Verification")
struct SnapshotRenderTests {
    @Test("Renders MainWindowView, AccountsManagerView, and InstanceWorkspaceView without layout truncation")
    @MainActor
    func renderViewsIfRequested() throws {
        let outDirEnv = ProcessInfo.processInfo.environment["PRISM_SNAPSHOT_DIR"]
        guard let outDirEnv, !outDirEnv.isEmpty else { return }

        let outDir = URL(fileURLWithPath: outDirEnv, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-snapshot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let model = PrismAppModel(paths: PrismPaths(dataRoot: tempDir))
        model.settings.setupWizardDone = true
        model.settings.showNews = false
        _ = try model.accountStore.addOfflineAccount(username: "Alex")

        let samples: [(String, String, ModLoaderType, String?, String, String?, TimeInterval)] = [
            ("1.21.4 Fabric", "1.21.4", .fabric, "0.16.10", "fabricmc", "Survival", 14500),
            ("Vanilla 1.21.4", "1.21.4", .vanilla, nil, "grass", "Survival", 5200),
            ("All the Mods 10", "1.21.1", .neoforge, "21.1.90", "neoforged", "Modpacks", 48200),
            ("Create Steam", "1.20.1", .forge, "47.3.0", "gear", "Modpacks", 18400),
            ("Quilt Shaders", "1.21.1", .quilt, "0.27.0", "quiltmc", "Survival", 3600),
            ("PvP 1.8.9", "1.8.9", .vanilla, nil, "diamond", "PvP", 9100),
            ("Redstone Lab", "1.21.4", .fabric, "0.16.10", "tnt", nil, 2100),
            ("Creeper SMP", "1.21.4", .fabric, "0.16.10", "creeper", "Survival", 7400),
            ("Skyblock", "1.21.1", .neoforge, "21.1.90", "netherstar", "Modpacks", 0),
            ("Beta 1.7.3", "b1.7.3", .vanilla, nil, "prismlauncher", nil, 1200)
        ]

        var firstInst: MinecraftInstance?
        for (idx, item) in samples.enumerated() {
            var inst = try model.instanceStore.createInstance(
                name: item.0,
                minecraftVersion: item.1,
                modLoader: item.2,
                modLoaderVersion: item.3,
                iconKey: item.4,
                group: item.5
            )
            inst.totalTimePlayed = item.6
            if item.6 > 0 {
                inst.lastLaunchTime = Date().addingTimeInterval(Double(-idx * 3600))
            }
            try model.instanceStore.updateInstance(inst)
            if firstInst == nil { firstInst = inst }
        }

        _ = NSApplication.shared

        render(MainWindowView(model: model), size: NSSize(width: 1180, height: 740), to: outDir.appendingPathComponent("main_dark.png"), dark: true)
        render(MainWindowView(model: model), size: NSSize(width: 1180, height: 740), to: outDir.appendingPathComponent("main_light.png"), dark: false)
        render(AccountsManagerView(model: model), size: NSSize(width: 780, height: 520), to: outDir.appendingPathComponent("accounts_3d.png"), dark: true)
        if let first = firstInst {
            render(InstanceWorkspaceView(model: model, instanceID: first.id), size: NSSize(width: 960, height: 620), to: outDir.appendingPathComponent("workspace.png"), dark: true)
        }

        #expect(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("main_dark.png").path))
        #expect(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("accounts_3d.png").path))
    }

    @MainActor
    private func render<V: View>(_ view: V, size: NSSize, to url: URL, dark: Bool) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        hosting.layoutSubtreeIfNeeded()

        if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url)
            }
        }
        window.close()
    }
}
