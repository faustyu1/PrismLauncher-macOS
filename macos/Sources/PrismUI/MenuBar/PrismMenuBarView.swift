import SwiftUI
import AppKit
import PrismCore

public struct PrismMenuBarView: View {
    @Bindable public var model: PrismAppModel
    @Environment(\.openWindow) private var openWindow

    public init(model: PrismAppModel) {
        self.model = model
    }

    private var recentInstances: [MinecraftInstance] {
        Array(
            model.instanceStore.instances
                .sorted { ($0.lastLaunchTime ?? .distantPast) > ($1.lastLaunchTime ?? .distantPast) }
                .prefix(6)
        )
    }

    public var body: some View {
        let runningIDs = model.launchCoordinator.runningInstanceIDs

        if !runningIDs.isEmpty {
            Text("Running Instances")
            ForEach(runningIDs, id: \.self) { id in
                let name = model.instanceStore.instance(id: id)?.name ?? id
                Button("Stop \(name)") {
                    model.kill(instanceID: id)
                }
                Button("Console: \(name)") {
                    openWindow(id: "console", value: id)
                    NSApp.activate()
                }
            }
            Divider()
        }

        if !recentInstances.isEmpty {
            Text("Quick Launch")
            ForEach(recentInstances) { inst in
                Button("Play \(inst.name) (\(inst.minecraftVersion))") {
                    model.launch(instance: inst)
                }
            }
            Divider()
        }

        Button("Open Prism Launcher") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Accounts & 3D Skins…") {
            openWindow(id: "accounts")
            NSApp.activate()
        }
        Divider()
        Button("Quit Prism Launcher") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

public struct PrismAppCommands: Commands {
    @Bindable public var model: PrismAppModel
    @Environment(\.openWindow) private var openWindow

    public init(model: PrismAppModel) {
        self.model = model
    }

    public var body: some Commands {
        CommandMenu("Instance") {
            Button("Reload Instance Library") {
                model.instanceStore.reload()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])

            Button("Undo Trash Instance") {
                _ = try? model.instanceStore.undoLastTrash()
            }
            .disabled(!model.instanceStore.canUndoTrash)
            .keyboardShortcut("z", modifiers: [.command, .option])

            Divider()

            Button("Open Data Folder in Finder") {
                NSWorkspace.shared.open(model.paths.dataRoot)
            }
        }

        CommandMenu("Accounts") {
            Button("Manage Accounts & 3D Skins…") {
                openWindow(id: "accounts")
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
        }
    }
}
