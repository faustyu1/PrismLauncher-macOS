import SwiftUI
import AppKit
import PrismUI
import PrismCore

final class PrismAppDelegate: NSObject, NSApplicationDelegate {
    var onOpenURLs: (([URL]) -> Void)?

    func application(_ application: NSApplication, open urls: [URL]) {
        onOpenURLs?(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSApp.activate()
        }
        return true
    }
}

private struct MainSceneRoot: View {
    @Bindable var model: PrismAppModel
    let appDelegate: PrismAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainWindowView(
            model: model,
            onOpenAccounts: { openWindow(id: "accounts") }
        )
        .onOpenURL { url in
            handleIncomingURL(url)
        }
        .onAppear {
            appDelegate.onOpenURLs = { urls in
                for url in urls {
                    Task { @MainActor in
                        handleIncomingURL(url)
                    }
                }
            }
        }
    }

    @MainActor
    private func handleIncomingURL(_ url: URL) {
        guard let action = DeepLinkRouter.parse(url) else { return }
        switch action {
        case .importLocalArchive(let fileURL):
            model.pendingImportURL = fileURL
            NSApp.activate()
        case .launchInstance(let id):
            if let inst = model.instanceStore.instance(id: id) {
                model.launch(instance: inst)
            }
        case .importRemoteArchive, .openModrinthProject, .openCurseForgeProject:
            NSApp.activate()
        }
    }
}

@main
struct PrismLauncherApp: App {
    @NSApplicationDelegateAdaptor(PrismAppDelegate.self) private var appDelegate
    @State private var model = PrismAppModel()
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    var body: some Scene {
        WindowGroup(PrismBuildInfo.appName, id: "main") {
            MainSceneRoot(model: model, appDelegate: appDelegate)
        }
        .defaultSize(width: 1180, height: 740)
        .commands {
            PrismAppCommands(model: model)
        }

        WindowGroup("Instance", id: "instance", for: String.self) { $instanceID in
            if let instanceID {
                InstanceWorkspaceView(model: model, instanceID: instanceID)
            }
        }
        .defaultSize(width: 980, height: 640)

        WindowGroup("Console", id: "console", for: String.self) { $instanceID in
            if let instanceID {
                ConsoleLogView(model: model, instanceID: instanceID)
                    .frame(minWidth: 720, minHeight: 460)
            }
        }
        .defaultSize(width: 860, height: 540)

        Window("Accounts & 3D Skins", id: "accounts") {
            AccountsManagerView(model: model)
                .frame(minWidth: 720, minHeight: 500)
        }
        .defaultSize(width: 780, height: 540)

        Settings {
            PrismSettingsView(model: model)
        }

        MenuBarExtra(PrismBuildInfo.appName, systemImage: "cube.transparent", isInserted: $showMenuBarExtra) {
            PrismMenuBarView(model: model)
        }
    }
}
