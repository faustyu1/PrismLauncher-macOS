import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PrismCore

public enum InstanceWorkspaceTab: String, CaseIterable, Identifiable, Hashable {
    case console = "Console"
    case versions = "Versions"
    case mods = "Mods"
    case resourcePacks = "Resource Packs"
    case shaderPacks = "Shaders"
    case dataPacks = "Data Packs"
    case worlds = "Worlds"
    case servers = "Servers"
    case screenshots = "Screenshots"
    case notes = "Notes"
    case settings = "Settings"
    case otherLogs = "Logs"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .console: return "terminal"
        case .versions: return "shippingbox"
        case .mods: return "puzzlepiece.extension"
        case .resourcePacks: return "paintbrush"
        case .shaderPacks: return "sun.max"
        case .dataPacks: return "doc.zipper"
        case .worlds: return "globe.americas"
        case .servers: return "server.rack"
        case .screenshots: return "photo.on.rectangle.angled"
        case .notes: return "note.text"
        case .settings: return "gearshape"
        case .otherLogs: return "doc.text"
        }
    }
}

public struct InstanceWorkspaceView: View {
    @Bindable public var model: PrismAppModel
    public let instanceID: String
    @State private var selectedTab: InstanceWorkspaceTab? = .mods

    public init(model: PrismAppModel, instanceID: String) {
        self.model = model
        self.instanceID = instanceID
    }

    private var instance: MinecraftInstance? {
        model.instanceStore.instance(id: instanceID)
    }

    public var body: some View {
        if let inst = instance {
            NavigationSplitView {
                List(InstanceWorkspaceTab.allCases, selection: $selectedTab) { tab in
                    Label(tab.rawValue, systemImage: tab.icon)
                        .tag(tab)
                }
                .listStyle(.sidebar)
                .navigationSplitViewColumnWidth(min: 185, ideal: 205)
                .safeAreaInset(edge: .top) {
                    HStack(spacing: 10) {
                        InstanceArtworkView(iconKey: inst.iconKey, loader: inst.modLoader, iconsDir: model.paths.iconsDir, size: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(inst.name)
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text(inst.minecraftVersion)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if inst.modLoader != .vanilla {
                                    Text(inst.modLoader.displayName)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        Spacer()
                    }
                    .padding(12)
                }
            } detail: {
                Group {
                    switch selectedTab ?? .mods {
                    case .console:
                        ConsoleLogView(model: model, instanceID: inst.id)
                    case .versions:
                        VersionsManagementView(model: model, instance: inst)
                    case .mods:
                        ResourcesTableView(model: model, instance: inst, kind: .mod)
                    case .resourcePacks:
                        ResourcesTableView(model: model, instance: inst, kind: .resourcePack)
                    case .shaderPacks:
                        ResourcesTableView(model: model, instance: inst, kind: .shaderPack)
                    case .dataPacks:
                        ResourcesTableView(model: model, instance: inst, kind: .dataPack)
                    case .worlds:
                        WorldsManagementView(model: model, instance: inst)
                    case .servers:
                        ServersManagementView(model: model, instance: inst)
                    case .screenshots:
                        ScreenshotsGalleryView(instance: inst)
                    case .notes:
                        NotesEditorView(model: model, instance: inst)
                    case .settings:
                        InstanceSettingsView(model: model, instance: inst)
                    case .otherLogs:
                        OtherLogsViewer(instance: inst)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(inst.name)
            .navigationSubtitle(selectedTab?.rawValue ?? "Mods")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        exportInstance(inst)
                    } label: {
                        Label("Export .zip", systemImage: "square.and.arrow.up")
                    }
                    .help("Export instance archive")

                    Button {
                        NSWorkspace.shared.open(inst.gameRoot)
                    } label: {
                        Label("Open Folder", systemImage: "folder")
                    }

                    let session = model.launchCoordinator.session(for: inst.id)
                    if session.isBusy {
                        Button(role: .destructive) {
                            model.kill(instanceID: inst.id)
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.red)
                    } else {
                        Button {
                            model.launch(instance: inst)
                            selectedTab = .console
                        } label: {
                            Label("Play", systemImage: "play.fill")
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
            }
            .frame(minWidth: 860, minHeight: 580)
        } else {
            ContentUnavailableView("Instance Not Found", systemImage: "exclamationmark.triangle")
        }
    }

    private func exportInstance(_ inst: MinecraftInstance) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(inst.name).zip"
        if panel.runModal() == .OK, let url = panel.url {
            try? ArchiveImportService.exportPrismInstanceZip(instance: inst, to: url)
        }
    }
}

// MARK: - Versions & Loaders Tab

private struct VersionsManagementView: View {
    @Bindable var model: PrismAppModel
    let instance: MinecraftInstance

    @State private var selectedLoaderToInstall: ModLoaderType = .fabric
    @State private var availableVersions: [MetaVersionList.VersionEntry] = []
    @State private var chosenVersion: String = ""
    @State private var showInstallSheet = false
    @State private var statusText = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Components")
                    .font(.headline)
                Spacer()
                Button("Install Loader…") {
                    showInstallSheet = true
                    Task { await fetchLoaderVersions() }
                }
                .buttonStyle(.glass)
            }
            .padding(14)

            Divider()

            List {
                ForEach(instance.packProfile.components) { comp in
                    HStack(spacing: 12) {
                        Toggle("", isOn: Binding(
                            get: { comp.isEnabled },
                            set: { enabled in
                                var updated = instance
                                if let idx = updated.packProfile.components.firstIndex(where: { $0.uid == comp.uid }) {
                                    updated.packProfile.components[idx].isEnabled = enabled
                                    try? model.instanceStore.updateInstance(updated)
                                }
                            }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .disabled(comp.uid == "net.minecraft")

                        Text(comp.displayName)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .help(comp.uid)

                        Spacer()

                        Text(comp.effectiveVersion)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        if comp.uid != "net.minecraft" {
                            Button {
                                var updated = instance
                                updated.packProfile.removeComponent(uid: comp.uid)
                                try? model.instanceStore.updateInstance(updated)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove component")
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .contextMenu {
                        if comp.uid != "net.minecraft" {
                            Button("Remove", role: .destructive) {
                                var updated = instance
                                updated.packProfile.removeComponent(uid: comp.uid)
                                try? model.instanceStore.updateInstance(updated)
                            }
                        }
                    }
                }
            }

            if !statusText.isEmpty {
                Divider()
                HStack {
                    Text(statusText).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .sheet(isPresented: $showInstallSheet) {
            VStack(spacing: 14) {
                Text("Install Mod Loader").font(.title3.weight(.semibold))
                Picker("Loader", selection: $selectedLoaderToInstall) {
                    ForEach(ModLoaderType.allCases.filter { $0 != .vanilla }) { loader in
                        Text(loader.displayName).tag(loader)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .onChange(of: selectedLoaderToInstall) { _, _ in
                    Task { await fetchLoaderVersions() }
                }

                List(availableVersions.prefix(50), selection: $chosenVersion) { v in
                    HStack {
                        Text(v.version).font(.body.monospacedDigit())
                        Spacer()
                        if v.isRecommended {
                            Text("Recommended").font(.caption).foregroundStyle(.green)
                        }
                    }
                    .contentShape(Rectangle())
                    .tag(v.version)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))

                HStack {
                    Spacer()
                    Button("Cancel") { showInstallSheet = false }.buttonStyle(.glass)
                    Button("Install") {
                        applyLoader()
                        showInstallSheet = false
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(chosenVersion.isEmpty)
                }
            }
            .padding(18)
            .frame(width: 480, height: 420)
        }
    }

    private func fetchLoaderVersions() async {
        guard let uid = selectedLoaderToInstall.metaUID else { return }
        if let list = try? await model.metaClient.fetchVersionList(uid: uid) {
            let matching = list.versions.filter { entry in
                if let mcReq = entry.requires?.first(where: { $0.uid == "net.minecraft" }), let eq = mcReq.equals {
                    return eq == instance.minecraftVersion
                }
                return true
            }
            availableVersions = matching.isEmpty ? list.versions : matching
            chosenVersion = availableVersions.first(where: \.isRecommended)?.version ?? availableVersions.first?.version ?? ""
        }
    }

    private func applyLoader() {
        guard let uid = selectedLoaderToInstall.metaUID, !chosenVersion.isEmpty else { return }
        var updated = instance
        for other in ModLoaderType.allCases where other != .vanilla && other != selectedLoaderToInstall {
            if let otherUID = other.metaUID {
                updated.packProfile.removeComponent(uid: otherUID)
            }
        }
        if selectedLoaderToInstall == .fabric && !instance.minecraftVersion.isEmpty {
            updated.packProfile.setComponentVersion(uid: "net.fabricmc.intermediary", version: instance.minecraftVersion, name: "Intermediary Mappings")
        }
        updated.packProfile.setComponentVersion(uid: uid, version: chosenVersion, name: selectedLoaderToInstall.displayName)
        try? model.instanceStore.updateInstance(updated)
        statusText = "Installed \(selectedLoaderToInstall.displayName) \(chosenVersion)"
    }
}

// MARK: - Worlds Tab

private struct WorldsManagementView: View {
    @Bindable var model: PrismAppModel
    let instance: MinecraftInstance
    @State private var worlds: [MinecraftWorldInfo] = []
    @State private var statusText = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Worlds").font(.headline)
                Spacer()
                Button("Refresh") { reload() }.buttonStyle(.glass)
                Button("Open Saves Folder") {
                    try? FileManager.default.createDirectory(at: instance.savesDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(instance.savesDir)
                }
                .buttonStyle(.glass)
            }
            .padding(14)

            Divider()

            if worlds.isEmpty {
                ContentUnavailableView(
                    "No Worlds",
                    systemImage: "globe.americas",
                    description: Text("Worlds created in Minecraft appear here for quick launch and backup.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(worlds) { world in
                    HStack(spacing: 12) {
                        if let iconURL = world.iconURL, let img = NSImage(contentsOf: iconURL) {
                            Image(nsImage: img)
                                .resizable()
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(.quaternary)
                                .frame(width: 40, height: 40)
                                .overlay(Image(systemName: "globe.americas").foregroundStyle(.secondary))
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(world.name)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            HStack(spacing: 10) {
                                Text(world.gameMode)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if !world.versionName.isEmpty {
                                    Text(world.versionName)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                if let last = world.lastPlayed {
                                    Text(last.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }

                        Spacer()

                        Button("Join") {
                            model.launch(instance: instance, target: MinecraftTarget(world: world.folderName))
                        }
                        .buttonStyle(.glass)
                        .fixedSize()

                        Button("Backup") {
                            backup(world)
                        }
                        .buttonStyle(.glass)
                        .fixedSize()

                        Button {
                            try? FileManager.default.trashItem(at: world.folderURL, resultingItemURL: nil)
                            reload()
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Move to Trash")
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button("Join World") {
                            model.launch(instance: instance, target: MinecraftTarget(world: world.folderName))
                        }
                        Button("Backup .zip…") { backup(world) }
                        Divider()
                        Button("Move to Trash", role: .destructive) {
                            try? FileManager.default.trashItem(at: world.folderURL, resultingItemURL: nil)
                            reload()
                        }
                    }
                }
            }

            if !statusText.isEmpty {
                Divider()
                HStack { Text(statusText).font(.caption).foregroundStyle(.secondary); Spacer() }.padding(10)
            }
        }
        .task(id: instance.id) { await reloadAsync() }
    }

    private func reload() {
        Task { await reloadAsync() }
    }

    private func reloadAsync() async {
        let inst = instance
        worlds = await Task.detached(priority: .userInitiated) {
            MinecraftWorldInfo.scanWorlds(in: inst)
        }.value
    }

    private func backup(_ world: MinecraftWorldInfo) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(world.folderName)-backup.zip"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try MinecraftWorldInfo.backupWorld(world, to: url)
                statusText = "Saved \(url.lastPathComponent)"
            } catch {
                statusText = error.localizedDescription
            }
        }
    }
}

// MARK: - Servers Tab

private struct ServersManagementView: View {
    @Bindable var model: PrismAppModel
    let instance: MinecraftInstance
    @State private var servers: [SavedServerEntry] = []
    @State private var pingResults: [UUID: ServerPingResult] = [:]
    @State private var pingErrors: [UUID: String] = [:]
    @State private var newName = ""
    @State private var newIP = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Server Name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
                TextField("Address", text: $newIP)
                    .textFieldStyle(.roundedBorder)
                Button("Add Server") {
                    guard !newIP.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    let entry = SavedServerEntry(name: newName.isEmpty ? newIP : newName, ip: newIP.trimmingCharacters(in: .whitespaces))
                    servers.append(entry)
                    try? SavedServerEntry.saveServers(servers, to: instance.serversDatURL)
                    newName = ""
                    newIP = ""
                    pingServer(entry)
                }
                .buttonStyle(.glass)
                .fixedSize()

                Button("Ping All") {
                    for s in servers { pingServer(s) }
                }
                .buttonStyle(.glass)
                .fixedSize()
            }
            .padding(14)

            Divider()

            if servers.isEmpty {
                ContentUnavailableView(
                    "No Servers",
                    systemImage: "server.rack",
                    description: Text("Add a server to check live status and join directly.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(servers) { server in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(server.name)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                Text(server.ip)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            if let ping = pingResults[server.id] {
                                Text(ping.motd.isEmpty ? ping.versionName : ping.motd)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else if let err = pingErrors[server.id] {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        if let ping = pingResults[server.id] {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("\(ping.onlinePlayers)/\(ping.maxPlayers)")
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.green)
                                Text("\(ping.latencyMs) ms")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Button("Join") {
                            let hp = server.hostAndPort
                            model.launch(instance: instance, target: MinecraftTarget(address: hp.host, port: hp.port))
                        }
                        .buttonStyle(.glass)
                        .fixedSize()

                        Button {
                            servers.removeAll { $0.id == server.id }
                            try? SavedServerEntry.saveServers(servers, to: instance.serversDatURL)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove server")
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button("Join Server") {
                            let hp = server.hostAndPort
                            model.launch(instance: instance, target: MinecraftTarget(address: hp.host, port: hp.port))
                        }
                        Button("Ping") { pingServer(server) }
                        Divider()
                        Button("Remove", role: .destructive) {
                            servers.removeAll { $0.id == server.id }
                            try? SavedServerEntry.saveServers(servers, to: instance.serversDatURL)
                        }
                    }
                }
            }
        }
        .task(id: instance.id) {
            let url = instance.serversDatURL
            let loaded = await Task.detached(priority: .userInitiated) {
                SavedServerEntry.loadServers(from: url)
            }.value
            servers = loaded
            for s in loaded { pingServer(s) }
        }
    }

    private func pingServer(_ server: SavedServerEntry) {
        let hp = server.hostAndPort
        Task {
            do {
                let res = try await ServerPinger.ping(host: hp.host, port: hp.port)
                pingResults[server.id] = res
                pingErrors.removeValue(forKey: server.id)
            } catch {
                pingErrors[server.id] = error.localizedDescription
            }
        }
    }
}

// MARK: - Screenshots Gallery Tab

private struct ScreenshotsGalleryView: View {
    let instance: MinecraftInstance
    @State private var files: [URL] = []
    @State private var previewURL: URL?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Screenshots").font(.headline)
                Spacer()
                Button("Refresh") { reload() }.buttonStyle(.glass)
                Button("Open Folder") {
                    try? FileManager.default.createDirectory(at: instance.screenshotsDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(instance.screenshotsDir)
                }
                .buttonStyle(.glass)
            }
            .padding(14)
            Divider()

            if files.isEmpty {
                ContentUnavailableView(
                    "No Screenshots",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text("Screenshots taken with F2 in Minecraft appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 260), spacing: 14)], spacing: 14) {
                        ForEach(files, id: \.self) { url in
                            VStack(spacing: 6) {
                                if let img = NSImage(contentsOf: url) {
                                    Image(nsImage: img)
                                        .resizable()
                                        .aspectRatio(16/9, contentMode: .fill)
                                        .frame(height: 115)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                Text(url.lastPathComponent)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .onTapGesture { previewURL = url }
                            .contextMenu {
                                Button("Copy Image") {
                                    if let img = NSImage(contentsOf: url) {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.writeObjects([img])
                                    }
                                }
                                Button("Reveal in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                }
                                Button("Move to Trash", role: .destructive) {
                                    try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
                                    reload()
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .sheet(item: $previewURL) { url in
            VStack(spacing: 12) {
                if let img = NSImage(contentsOf: url) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 820, maxHeight: 540)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                HStack {
                    Text(url.lastPathComponent).font(.callout)
                    Spacer()
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(.glass)
                    Button("Close") { previewURL = nil }
                        .buttonStyle(.glassProminent)
                }
            }
            .padding(18)
        }
        .task(id: instance.id) { await reloadAsync() }
    }

    private func reload() {
        Task { await reloadAsync() }
    }

    private func reloadAsync() async {
        let dir = instance.screenshotsDir
        files = await Task.detached(priority: .userInitiated) {
            let exts: Set<String> = ["png", "jpg", "jpeg", "webp"]
            return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .filter { exts.contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
        }.value
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

// MARK: - Notes Tab

private struct NotesEditorView: View {
    @Bindable var model: PrismAppModel
    let instance: MinecraftInstance
    @State private var notesText: String = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Notes").font(.headline)
                Spacer()
                Button("Save") {
                    var updated = instance
                    updated.notes = notesText
                    try? model.instanceStore.updateInstance(updated)
                }
                .buttonStyle(.glass)
            }
            .padding(14)
            Divider()
            TextEditor(text: $notesText)
                .font(.body)
                .padding(12)
        }
        .onAppear { notesText = instance.notes }
    }
}

// MARK: - Per-Instance Settings Tab

private struct InstanceSettingsView: View {
    @Bindable var model: PrismAppModel
    let instance: MinecraftInstance

    @State private var overrideJava = false
    @State private var javaPath = ""
    @State private var overrideMem = false
    @State private var minMem = 512.0
    @State private var maxMem = 4096.0
    @State private var overrideArgs = false
    @State private var jvmArgs = ""
    @State private var overrideWindow = false
    @State private var winWidth = 854
    @State private var winHeight = 480
    @State private var launchMaximized = false
    @State private var overrideCommands = false
    @State private var wrapperCmd = ""
    @State private var savedBanner = false

    private var maxSystemMiB: Double {
        Double(max(4096, Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))))
    }

    var body: some View {
        Form {
            Section("Java") {
                Toggle("Override global Java path", isOn: $overrideJava)
                if overrideJava {
                    HStack {
                        TextField("Java Binary Path", text: $javaPath)
                        if !model.detectedJavas.isEmpty {
                            Menu("Pick") {
                                ForEach(model.detectedJavas) { j in
                                    Button("Java \(j.version.rawString) (\(j.normalizedArch))") {
                                        javaPath = j.path
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Section("Memory") {
                Toggle("Override global memory settings", isOn: $overrideMem)
                if overrideMem {
                    VStack(alignment: .leading) {
                        Text("Minimum RAM: \(Int(minMem)) MiB").font(.callout.monospacedDigit())
                        Slider(value: $minMem, in: 256...max(512, maxMem), step: 128)
                    }
                    VStack(alignment: .leading) {
                        Text("Maximum RAM: \(Int(maxMem)) MiB").font(.callout.monospacedDigit())
                        Slider(value: $maxMem, in: 512...maxSystemMiB, step: 256)
                    }
                }
            }

            Section("JVM Arguments") {
                Toggle("Override global JVM arguments", isOn: $overrideArgs)
                if overrideArgs {
                    TextField("-XX:+UseG1GC", text: $jvmArgs)
                }
            }

            Section("Game Window") {
                Toggle("Override window size", isOn: $overrideWindow)
                if overrideWindow {
                    Toggle("Start maximized", isOn: $launchMaximized)
                    HStack {
                        TextField("Width", value: $winWidth, format: .number).frame(width: 100)
                        Text("×").foregroundStyle(.secondary)
                        TextField("Height", value: $winHeight, format: .number).frame(width: 100)
                    }
                }
            }

            Section("Commands") {
                Toggle("Override wrapper command", isOn: $overrideCommands)
                if overrideCommands {
                    TextField("Wrapper command", text: $wrapperCmd)
                }
            }

            HStack {
                if savedBanner {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                }
                Spacer()
                Button("Save Settings") { save() }
                    .buttonStyle(.glass)
            }
        }
        .formStyle(.grouped)
        .onAppear { load() }
    }

    private func load() {
        overrideJava = instance.overrideJavaLocation
        javaPath = instance.javaPath.isEmpty ? model.settings.javaPath : instance.javaPath
        overrideMem = instance.overrideMemory
        minMem = Double(instance.overrideMemory ? instance.minMemAlloc : model.settings.minMemAlloc)
        maxMem = Double(instance.overrideMemory ? instance.maxMemAlloc : model.settings.maxMemAlloc)
        overrideArgs = instance.overrideJavaArgs
        jvmArgs = instance.jvmArgs
        overrideWindow = instance.overrideWindow
        winWidth = instance.windowWidth
        winHeight = instance.windowHeight
        launchMaximized = instance.launchMaximized
        overrideCommands = instance.overrideCommands
        wrapperCmd = instance.wrapperCommand
    }

    private func save() {
        var updated = instance
        updated.overrideJavaLocation = overrideJava
        updated.javaPath = javaPath
        updated.overrideMemory = overrideMem
        updated.minMemAlloc = Int(minMem)
        updated.maxMemAlloc = Int(maxMem)
        updated.overrideJavaArgs = overrideArgs
        updated.jvmArgs = jvmArgs
        updated.overrideWindow = overrideWindow
        updated.windowWidth = winWidth
        updated.windowHeight = winHeight
        updated.launchMaximized = launchMaximized
        updated.overrideCommands = overrideCommands
        updated.wrapperCommand = wrapperCmd
        try? model.instanceStore.updateInstance(updated)
        savedBanner = true
    }
}

// MARK: - Other Logs Tab

private struct OtherLogsViewer: View {
    let instance: MinecraftInstance
    @State private var logFiles: [URL] = []
    @State private var selectedFile: URL?
    @State private var fileContent: String = ""
    @State private var uploadedURL: URL?

    var body: some View {
        HSplitView {
            List(logFiles, selection: $selectedFile) { file in
                Text(file.lastPathComponent)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .tag(file)
            }
            .frame(minWidth: 200, maxWidth: 280)

            VStack(spacing: 0) {
                HStack {
                    Text(selectedFile?.lastPathComponent ?? "Select a log file")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    if let uploadedURL {
                        Link(uploadedURL.absoluteString, destination: uploadedURL).font(.caption)
                    }
                    Button("Upload to mclo.gs") {
                        Task {
                            if let url = try? await PasteUploader.uploadToMcLogs(content: fileContent) {
                                uploadedURL = url
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                            }
                        }
                    }
                    .buttonStyle(.glass)
                    .disabled(fileContent.isEmpty)
                }
                .padding(12)
                Divider()
                ScrollView {
                    Text(fileContent)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
        .task(id: instance.id) { await reloadFilesAsync() }
        .onChange(of: selectedFile) { _, url in
            Task { await loadContentAsync(url) }
        }
    }

    private func reloadFilesAsync() async {
        let dirs = [instance.logsDir, instance.gameRoot.appendingPathComponent("crash-reports")]
        let found = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var list: [URL] = []
            for dir in dirs {
                if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    list.append(contentsOf: items.filter { $0.pathExtension == "log" || $0.pathExtension == "gz" || $0.pathExtension == "txt" })
                }
            }
            return list.sorted { $0.lastPathComponent > $1.lastPathComponent }
        }.value
        logFiles = found
        if selectedFile == nil { selectedFile = found.first }
    }

    private func loadContentAsync(_ url: URL?) async {
        uploadedURL = nil
        guard let url else {
            fileContent = ""
            return
        }
        let text = await Task.detached(priority: .userInitiated) {
            guard let raw = try? Data(contentsOf: url) else { return "" }
            if GZipCodec.isGZip(raw), let unzipped = try? GZipCodec.decompress(raw) {
                return String(decoding: unzipped, as: UTF8.self)
            }
            return String(decoding: raw, as: UTF8.self)
        }.value
        fileContent = text
    }
}
