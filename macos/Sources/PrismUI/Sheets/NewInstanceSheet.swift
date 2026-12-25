import SwiftUI
import UniformTypeIdentifiers
import PrismCore

public struct NewInstanceSheet: View {
    public enum SourceTab: String, CaseIterable, Identifiable {
        case custom = "Custom"
        case modrinth = "Modrinth"
        case curseForge = "CurseForge"
        case importArchive = "Import"

        public var id: String { rawValue }
        public var icon: String {
            switch self {
            case .custom: return "cube.box"
            case .modrinth: return "leaf.fill"
            case .curseForge: return "flame.fill"
            case .importArchive: return "square.and.arrow.down"
            }
        }
    }

    @Bindable public var model: PrismAppModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SourceTab = .custom
    @State private var name: String = ""
    @State private var group: String = ""
    @State private var showSnapshots: Bool = false
    @State private var mcVersions: [MetaVersionList.VersionEntry] = []
    @State private var selectedMCVersion: String = ""
    @State private var selectedLoader: ModLoaderType = .vanilla
    @State private var loaderVersions: [MetaVersionList.VersionEntry] = []
    @State private var selectedLoaderVersion: String = ""
    @State private var isLoadingVersions: Bool = false
    @State private var errorMessage: String?
    @State private var importPath: URL?
    @State private var isBusy: Bool = false
    @State private var progressMessage: String = ""

    // Modpack Search State
    @State private var packQuery: String = ""
    @State private var packResults: [RemoteProject] = []
    @State private var selectedPack: RemoteProject?
    @State private var packVersions: [RemoteProjectVersion] = []
    @State private var selectedPackVersionID: String?
    @State private var blockedMods: [BlockedModItem] = []
    @State private var showBlockedSheet: Bool = false

    public var onCreated: (MinecraftInstance) -> Void

    public init(
        model: PrismAppModel,
        onCreated: @escaping (MinecraftInstance) -> Void
    ) {
        self.model = model
        self.onCreated = onCreated
    }

    private var filteredMCVersions: [MetaVersionList.VersionEntry] {
        mcVersions.filter { showSnapshots ? true : $0.isRelease }
    }

    public var body: some View {
        NavigationSplitView {
            List(SourceTab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(165)
        } detail: {
            VStack(spacing: 0) {
                headerFields
                Divider()
                switch selectedTab {
                case .custom:
                    customCreationBody
                case .modrinth:
                    modpackBrowserBody(provider: .modrinth)
                case .curseForge:
                    modpackBrowserBody(provider: .curseForge)
                case .importArchive:
                    importArchiveBody
                }
                Divider()
                footerBar
            }
        }
        .frame(width: 780, height: 560)
        .sheet(isPresented: $showBlockedSheet) {
            BlockedModsSheet(items: blockedMods) {
                dismiss()
            }
        }
        .task {
            if let pending = model.pendingImportURL {
                importPath = pending
                selectedTab = .importArchive
                name = pending.deletingPathExtension().lastPathComponent
                model.pendingImportURL = nil
            }
            await loadMinecraftVersions()
        }
        .onChange(of: selectedTab) { _, tab in
            if tab == .modrinth {
                Task { await searchModpacks(provider: .modrinth) }
            } else if tab == .curseForge {
                Task { await searchModpacks(provider: .curseForge) }
            }
        }
        .onChange(of: selectedLoader) { _, _ in
            Task { await loadModLoaderVersions() }
        }
        .onChange(of: selectedMCVersion) { _, newVer in
            if name.isEmpty && !newVer.isEmpty { name = newVer }
            if selectedLoader != .vanilla { Task { await loadModLoaderVersions() } }
        }
        .onChange(of: selectedPack) { _, pack in
            if let pack {
                name = pack.title
                Task { await loadModpackVersions(pack) }
            }
        }
    }

    private var headerFields: some View {
        HStack(spacing: 12) {
            TextField("Instance Name", text: $name)
                .textFieldStyle(.roundedBorder)
            TextField("Group (optional)", text: $group)
                .textFieldStyle(.roundedBorder)
                .frame(width: 180)
        }
        .padding(14)
    }

    private var customCreationBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Minecraft Version")
                    .font(.headline)
                Spacer()
                Toggle("Show Snapshots", isOn: $showSnapshots)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }

            if isLoadingVersions && mcVersions.isEmpty {
                ProgressView("Loading versions from meta.prismlauncher.org…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredMCVersions, selection: $selectedMCVersion) { ver in
                    HStack {
                        Text(ver.version)
                            .font(.body.monospacedDigit())
                        Spacer()
                        Text(ver.type ?? "release")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .tag(ver.version)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            HStack {
                Text("Mod Loader")
                    .font(.headline)
                Picker("Mod Loader", selection: $selectedLoader) {
                    ForEach(ModLoaderType.allCases) { loader in
                        Text(loader.displayName).tag(loader)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            if selectedLoader != .vanilla {
                HStack {
                    Text("\(selectedLoader.displayName) Version:")
                        .font(.callout)
                    Picker("Loader Version", selection: $selectedLoaderVersion) {
                        ForEach(loaderVersions.prefix(40)) { ver in
                            Text(ver.version + (ver.isRecommended ? " (Recommended)" : "")).tag(ver.version)
                        }
                    }
                    .labelsHidden()
                }
            }
        }
        .padding(14)
    }

    private func modpackBrowserBody(provider: ModPlatformProvider) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("Search \(provider.rawValue) modpacks…", text: $packQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await searchModpacks(provider: provider) } }
                Button("Search") {
                    Task { await searchModpacks(provider: provider) }
                }
                .buttonStyle(.glass)
            }

            List(packResults, selection: $selectedPack) { pack in
                HStack(spacing: 10) {
                    AsyncImage(url: pack.iconURL) { phase in
                        if let img = phase.image {
                            img.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: "archivebox.fill").foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(pack.title).font(.callout.weight(.semibold))
                        Text(pack.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Text("\(pack.downloads.formatted(.number.notation(.compactName)))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .tag(pack)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

            if !packVersions.isEmpty {
                HStack {
                    Text("Pack Version:").font(.callout)
                    Picker("Pack Version", selection: $selectedPackVersionID) {
                        ForEach(packVersions.prefix(25)) { ver in
                            Text(ver.name).tag(Optional(ver.id))
                        }
                    }
                    .labelsHidden()
                }
            }
        }
        .padding(14)
    }

    private var importArchiveBody: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "archivebox.fill")
                .font(.system(size: 42))
                .foregroundStyle(Color.accentColor)
            Text("Import Modpack or Instance Archive")
                .font(.headline)
            Text("Supports Modrinth (.mrpack), CurseForge (.zip), and Prism/MultiMC instance (.zip) archives.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            if let importPath {
                Text(importPath.path)
                    .font(.caption.monospaced())
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }

            Button("Choose Archive…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.zip, UTType(filenameExtension: "mrpack") ?? .data]
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url {
                    importPath = url
                    if name.isEmpty {
                        name = url.deletingPathExtension().lastPathComponent
                    }
                }
            }
            .buttonStyle(.glass)
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity)
    }

    private var footerBar: some View {
        HStack {
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red).lineLimit(2)
            } else if !progressMessage.isEmpty {
                ProgressView().controlSize(.small)
                Text(progressMessage).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .buttonStyle(.glass)
            Button(submitButtonTitle) {
                performSubmit()
            }
            .buttonStyle(.glassProminent)
            .disabled(isSubmitDisabled)
        }
        .padding(14)
    }

    private var submitButtonTitle: String {
        switch selectedTab {
        case .custom: return "Create Instance"
        case .modrinth, .curseForge: return "Install Modpack"
        case .importArchive: return "Import Archive"
        }
    }

    private var isSubmitDisabled: Bool {
        if isBusy { return true }
        switch selectedTab {
        case .custom: return selectedMCVersion.isEmpty
        case .modrinth, .curseForge: return selectedPackVersionID == nil
        case .importArchive: return importPath == nil
        }
    }

    private func loadMinecraftVersions() async {
        isLoadingVersions = true
        defer { isLoadingVersions = false }
        do {
            let list = try await model.metaClient.fetchVersionList(uid: "net.minecraft")
            mcVersions = list.versions
            if selectedMCVersion.isEmpty {
                selectedMCVersion = list.versions.first(where: { $0.isRecommended || $0.isRelease })?.version ?? list.versions.first?.version ?? ""
            }
        } catch {
            mcVersions = [
                .init(version: "1.21.4", type: "release", recommended: true),
                .init(version: "1.21.1", type: "release"),
                .init(version: "1.20.1", type: "release")
            ]
            if selectedMCVersion.isEmpty { selectedMCVersion = "1.21.4" }
        }
    }

    private func loadModLoaderVersions() async {
        guard let uid = selectedLoader.metaUID else {
            loaderVersions = []
            selectedLoaderVersion = ""
            return
        }
        do {
            let list = try await model.metaClient.fetchVersionList(uid: uid)
            let filtered = list.versions.filter { entry in
                guard let reqs = entry.requires, !reqs.isEmpty else { return true }
                if let mcReq = reqs.first(where: { $0.uid == "net.minecraft" }), let eq = mcReq.equals {
                    return eq == selectedMCVersion
                }
                return true
            }
            loaderVersions = filtered.isEmpty ? list.versions : filtered
            selectedLoaderVersion = loaderVersions.first(where: \.isRecommended)?.version ?? loaderVersions.first?.version ?? ""
        } catch {
            loaderVersions = []
            selectedLoaderVersion = ""
        }
    }

    private func searchModpacks(provider: ModPlatformProvider) async {
        errorMessage = nil
        do {
            switch provider {
            case .modrinth:
                packResults = try await model.modrinthClient.search(query: packQuery, kind: .modpack)
            case .curseForge:
                packResults = try await model.curseForgeClient.search(query: packQuery, kind: .modpack, apiKey: model.settings.effectiveCurseForgeAPIKey)
            }
            selectedPack = packResults.first
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadModpackVersions(_ pack: RemoteProject) async {
        do {
            switch pack.provider {
            case .modrinth:
                packVersions = try await model.modrinthClient.fetchVersions(projectID: pack.id)
            case .curseForge:
                packVersions = try await model.curseForgeClient.fetchFiles(modID: pack.id, apiKey: model.settings.effectiveCurseForgeAPIKey)
            }
            selectedPackVersionID = packVersions.first?.id
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performSubmit() {
        errorMessage = nil
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalGroup = group.trimmingCharacters(in: .whitespacesAndNewlines)
        let groupOpt = finalGroup.isEmpty ? nil : finalGroup

        switch selectedTab {
        case .custom:
            let finalName = trimmedName.isEmpty ? selectedMCVersion : trimmedName
            do {
                let created = try model.instanceStore.createInstance(
                    name: finalName,
                    minecraftVersion: selectedMCVersion,
                    modLoader: selectedLoader,
                    modLoaderVersion: selectedLoader == .vanilla ? nil : selectedLoaderVersion,
                    iconKey: selectedLoader == .vanilla ? "default" : selectedLoader.rawValue,
                    group: groupOpt
                )
                onCreated(created)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }

        case .importArchive:
            guard let archiveURL = importPath else { return }
            runImport(archiveURL: archiveURL, nameOverride: trimmedName.isEmpty ? nil : trimmedName, group: groupOpt)

        case .modrinth, .curseForge:
            guard let ver = packVersions.first(where: { $0.id == selectedPackVersionID }),
                  let dlURL = ver.downloadURL else {
                errorMessage = "Selected modpack version has no direct download URL."
                return
            }
            isBusy = true
            progressMessage = "Downloading modpack archive…"
            Task {
                do {
                    let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent(ver.fileName)
                    try await model.downloadManager.downloadSingle(DownloadTaskItem(
                        url: dlURL,
                        destination: tempFile,
                        sha1: ver.sha1,
                        sha512: ver.sha512,
                        expectedSize: ver.fileSize
                    ))
                    let result = try await ArchiveImportService.importArchive(
                        at: tempFile,
                        nameOverride: trimmedName.isEmpty ? nil : trimmedName,
                        group: groupOpt,
                        instanceStore: model.instanceStore,
                        downloadManager: model.downloadManager,
                        curseForgeClient: model.curseForgeClient,
                        curseForgeAPIKey: model.settings.effectiveCurseForgeAPIKey
                    ) { _, msg in
                        Task { @MainActor in progressMessage = msg }
                    }
                    try? FileManager.default.removeItem(at: tempFile)
                    isBusy = false
                    onCreated(result.instance)
                    if !result.blockedMods.isEmpty {
                        blockedMods = result.blockedMods
                        showBlockedSheet = true
                    } else {
                        dismiss()
                    }
                } catch {
                    isBusy = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func runImport(archiveURL: URL, nameOverride: String?, group: String?) {
        isBusy = true
        progressMessage = "Importing archive…"
        Task {
            defer { isBusy = false }
            do {
                let result = try await ArchiveImportService.importArchive(
                    at: archiveURL,
                    nameOverride: nameOverride,
                    group: group,
                    instanceStore: model.instanceStore,
                    downloadManager: model.downloadManager,
                    curseForgeClient: model.curseForgeClient,
                    curseForgeAPIKey: model.settings.effectiveCurseForgeAPIKey
                ) { _, msg in
                    Task { @MainActor in progressMessage = msg }
                }
                onCreated(result.instance)
                if !result.blockedMods.isEmpty {
                    blockedMods = result.blockedMods
                    showBlockedSheet = true
                } else {
                    dismiss()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
