import Foundation
import AppKit
import SceneKit
import SwiftUI
import Testing
@testable import PrismUI
@testable import PrismCore

@Suite("PrismUI Visual Snapshot Verification")
struct SnapshotRenderTests {
    @Test("Renders all key PrismUI views from DemoStorageSeeder for visual inspection")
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
        let primary = try DemoStorageSeeder.seed(into: model)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        render(MainWindowView(model: model), size: NSSize(width: 1180, height: 740), to: outDir.appendingPathComponent("main_dark.png"), dark: true)
        render(MainWindowView(model: model), size: NSSize(width: 1180, height: 740), to: outDir.appendingPathComponent("main_light.png"), dark: false)
        render(MainWindowView(model: model), size: NSSize(width: 900, height: 640), to: outDir.appendingPathComponent("main_narrow_dark.png"), dark: true)
        render(InstanceWorkspaceView(model: model, instanceID: primary.id), size: NSSize(width: 960, height: 620), to: outDir.appendingPathComponent("workspace_mods_dark.png"), dark: true)
        render(ConsoleLogView(model: model, instanceID: primary.id), size: NSSize(width: 860, height: 520), to: outDir.appendingPathComponent("workspace_console_dark.png"), dark: true)
        render(AccountsManagerView(model: model), size: NSSize(width: 780, height: 520), to: outDir.appendingPathComponent("accounts_dark.png"), dark: true)
        render(NewInstanceSheet(model: model, onCreated: { _ in }), size: NSSize(width: 780, height: 560), to: outDir.appendingPathComponent("new_instance_dark.png"), dark: true)
        render(PrismSettingsView(model: model), size: NSSize(width: 720, height: 500), to: outDir.appendingPathComponent("settings_dark.png"), dark: true)
        render(SetupWizardView(model: model), size: NSSize(width: 560, height: 440), to: outDir.appendingPathComponent("wizard_dark.png"), dark: true)

        // Direct SceneKit 3D skin + cape verification (front, back, and 3/4 side-back)
        renderSkin3D(
            skinData: model.accountStore.defaultAccount?.profile?.skin.pngData,
            capeData: model.accountStore.defaultAccount?.profile?.capes.first?.pngData,
            angleY: 0.35,
            to: outDir.appendingPathComponent("skin_3d_front.png")
        )
        renderSkin3D(
            skinData: model.accountStore.defaultAccount?.profile?.skin.pngData,
            capeData: model.accountStore.defaultAccount?.profile?.capes.first?.pngData,
            angleY: .pi + 0.35,
            to: outDir.appendingPathComponent("skin_3d_back.png")
        )

        #expect(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("main_dark.png").path))
        #expect(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("main_light.png").path))
        #expect(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("accounts_dark.png").path))
        #expect(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("skin_3d_back.png").path))
    }

    /// Recursively adjusts AppKit material views (NSVisualEffectView, glass backdrop views) so offscreen
    /// `cacheDisplay` renders realistic dark/light surfaces instead of opaque white backdrop holes.
    @MainActor
    private func patchOffscreenMaterials(in view: NSView, dark: Bool, appearance: NSAppearance) {
        view.appearance = appearance
        let className = NSStringFromClass(type(of: view))
        if let vev = view as? NSVisualEffectView {
            vev.state = .inactive
            vev.wantsLayer = true
            vev.layer?.backgroundColor = (dark
                ? NSColor(srgbRed: 0.145, green: 0.145, blue: 0.155, alpha: 1.0)
                : NSColor(srgbRed: 0.925, green: 0.928, blue: 0.938, alpha: 1.0)).cgColor
        } else if className.contains("Glass") || className.contains("Backdrop") || className.contains("VisualEffect") {
            view.wantsLayer = true
            view.layer?.backgroundColor = (dark
                ? NSColor(srgbRed: 0.22, green: 0.22, blue: 0.24, alpha: 0.9)
                : NSColor(srgbRed: 0.90, green: 0.90, blue: 0.92, alpha: 0.9)).cgColor
        }
        for sub in view.subviews {
            patchOffscreenMaterials(in: sub, dark: dark, appearance: appearance)
        }
    }

    @MainActor
    private func render<V: View>(_ view: V, size: NSSize, to url: URL, dark: Bool) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        NSApp.appearance = appearance

        let bgNSColor = dark
            ? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.125, alpha: 1.0)
            : NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1.0)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.backgroundColor = bgNSColor
        window.isOpaque = true

        let wrapped = view
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: bgNSColor))
            .environment(\.colorScheme, dark ? .dark : .light)
            .preferredColorScheme(dark ? .dark : .light)

        let hosting = NSHostingView(rootView: wrapped)
        hosting.appearance = appearance
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = bgNSColor.cgColor
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting

        appearance.performAsCurrentDrawingAppearance {
            window.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            hosting.layoutSubtreeIfNeeded()
            patchOffscreenMaterials(in: hosting, dark: dark, appearance: appearance)

            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )!
            rep.size = size

            NSGraphicsContext.saveGraphicsState()
            if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = ctx
                bgNSColor.setFill()
                NSRect(origin: .zero, size: size).fill()
            }
            NSGraphicsContext.restoreGraphicsState()

            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url)
            }
        }
        window.contentView = nil
        window.close()
    }

    @MainActor
    private func renderSkin3D(skinData: Data?, capeData: Data?, angleY: CGFloat, to url: URL) {
        let size = NSSize(width: 480, height: 480)
        let scnView = SCNView(frame: NSRect(origin: .zero, size: size))
        scnView.backgroundColor = NSColor(srgbRed: 0.13, green: 0.13, blue: 0.145, alpha: 1)
        scnView.autoenablesDefaultLighting = true
        scnView.antialiasingMode = .multisampling4X
        let scene = MinecraftSkin3DView.buildScene(skinData: skinData, capeData: capeData, isSlim: false, animateWalk: false)
        if let root = scene.rootNode.childNodes.first {
            root.eulerAngles.y = angleY
        }
        scnView.scene = scene
        let image = scnView.snapshot()
        if let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}
