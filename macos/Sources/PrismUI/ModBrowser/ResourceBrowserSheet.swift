import SwiftUI
import AppKit
import PrismCore

public struct ResourceBrowserSheet: View {
    public enum SortOption: String, CaseIterable, Identifiable {
        case relevance = "Relevance"
        case downloads = "Downloads"
        case updated = "Updated"
        case newest = "Newest"

        public var id: String { rawValue }
        public var modrinthValue: String { rawValue.lowercased() }
    }

    @Bindable public var model: PrismAppModel
    public let instance: MinecraftInstance
    public let kind: ResourceKind
    public var onInstalled: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var provider: ModPlatformProvider = .modrinth
    @State private var sortOption: SortOption = .relevance
    @State private var searchQuery: String = ""
    @State private var results: [RemoteProject] = []
    @State private var selectedProject: RemoteProject?
    @State private var detailedProject: RemoteProject?
    @State private var versions: [RemoteProjectVersion] = []
    @State private var selectedVersionID: String?
    @State private var installedProjectIDs: Set<String> = []
    @State private var isSearching: Bool = false
    @State private var isLoadingDetails: Bool = false
    @State private var isInstalling: Bool = false
    @State private var installStatus: String = ""
    @State private var errorMessage: String?
    @State private var blockedMods: [BlockedModItem] = []
    @State private var showBlockedSheet: Bool = false
    @State private var previewImageURL: URL?

    public init(
        model: PrismAppModel,
        instance: MinecraftInstance,
        kind: ResourceKind,
        onInstalled: @escaping () -> Void = {}
    ) {
        self.model = model
        self.instance = instance
        self.kind = kind
        self.onInstalled = onInstalled
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebarBrowser
                    .frame(width: 325)
                Divider()
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 940, height: 620)
        .sheet(isPresented: $showBlockedSheet) {
            BlockedModsSheet(items: blockedMods) {
                refreshInstalledIDs()
                onInstalled()
            }
        }
        .sheet(item: $previewImageURL) { imgURL in
            VStack(spacing: 12) {
                AsyncImage(url: imgURL) { phase in
                    if let img = phase.image {
                        img.resizable().aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: 860, maxHeight: 540)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                HStack {
                    Spacer()
                    Button("Close") { previewImageURL = nil }
                        .buttonStyle(.glassProminent)
                }
            }
            .padding(18)
        }
        .task {
            refreshInstalledIDs()
            await performSearch()
        }
        .onChange(of: provider) { _, _ in
            selectedProject = nil
            detailedProject = nil
            versions = []
            Task { await performSearch() }
        }
        .onChange(of: sortOption) { _, _ in
            Task { await performSearch() }
        }
        .onChange(of: selectedProject) { _, newProj in
            if let newProj {
                Task { await loadDetails(for: newProj) }
            }
        }
    }

    // MARK: - Sidebar Results

    private var sidebarBrowser: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Picker("Provider", selection: $provider) {
                    ForEach(ModPlatformProvider.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search \(kind.displayName.lowercased())…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .onSubmit { Task { await performSearch() } }
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                            Task { await performSearch() }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))

                HStack {
                    Text("MC \(instance.minecraftVersion) · \(instance.modLoader.displayName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Picker("Sort", selection: $sortOption) {
                        ForEach(SortOption.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
            }
            .padding(12)

            Divider()

            if isSearching && results.isEmpty {
                ProgressView("Searching \(provider.rawValue)…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                ContentUnavailableView("No Results", systemImage: "magnifyingglass", description: Text("Try a different search term."))
            } else {
                List(results, selection: $selectedProject) { project in
                    HStack(spacing: 10) {
                        AsyncImage(url: project.iconURL) { phase in
                            if let image = phase.image {
                                image.resizable().aspectRatio(contentMode: .fill)
                            } else {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(.quaternary)
                                    .overlay(Image(systemName: "shippingbox.fill").foregroundStyle(.secondary))
                            }
                        }
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Text(project.title)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                if installedProjectIDs.contains(project.id) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                }
                            }
                            Text(project.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            HStack(spacing: 8) {
                                if !project.author.isEmpty {
                                    Text(project.author)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                Label(project.downloads.formatted(.number.notation(.compactName)), systemImage: "arrow.down.circle")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .tag(project)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    // MARK: - Project Detail Pane

    private var detailPane: some View {
        VStack(spacing: 0) {
            if let project = detailedProject ?? selectedProject {
                // Header with Icon, Title, Version Picker & Install Action
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 14) {
                        AsyncImage(url: project.iconURL) { phase in
                            if let img = phase.image {
                                img.resizable().aspectRatio(contentMode: .fill)
                            } else {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(.quaternary)
                                    .overlay(Image(systemName: "shippingbox.fill").font(.title2).foregroundStyle(.secondary))
                            }
                        }
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(project.title)
                                    .font(.title2.weight(.bold))
                                    .lineLimit(1)
                                if installedProjectIDs.contains(project.id) {
                                    Label("Installed", systemImage: "checkmark.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(.green.opacity(0.15), in: Capsule())
                                }
                            }
                            Text(project.description)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)

                            HStack(spacing: 10) {
                                Label("\(project.downloads.formatted(.number.notation(.compactName))) downloads", systemImage: "arrow.down.circle")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if !project.author.isEmpty {
                                    Text("by \(project.author)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if let web = project.websiteURL {
                                    Link(destination: web) {
                                        Label(project.provider.rawValue, systemImage: "arrow.up.right.square")
                                            .font(.caption)
                                    }
                                }
                            }
                        }
                        Spacer()
                    }

                    // Version Selector + Install Action Row
                    HStack(spacing: 10) {
                        if isLoadingDetails && versions.isEmpty {
                            ProgressView().controlSize(.small)
                            Text("Loading compatible versions…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if versions.isEmpty {
                            Text("No compatible versions for MC \(instance.minecraftVersion) (\(instance.modLoader.displayName))")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else {
                            Picker("Version", selection: $selectedVersionID) {
                                ForEach(versions.prefix(30)) { v in
                                    Text("\(v.name) · \(v.fileName)")
                                        .tag(Optional(v.id))
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 380)
                        }

                        Spacer()

                        Button {
                            installSelected()
                        } label: {
                            if isInstalling {
                                ProgressView().controlSize(.small)
                                    .padding(.horizontal, 12)
                            } else {
                                Label(installedProjectIDs.contains(project.id) ? "Reinstall" : "Install", systemImage: "arrow.down.circle.fill")
                            }
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(isInstalling || selectedVersionID == nil)
                    }

                    // Optional Gallery Strip
                    if !project.galleryURLs.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(project.galleryURLs.prefix(8), id: \.self) { url in
                                    AsyncImage(url: url) { phase in
                                        if let img = phase.image {
                                            img.resizable().aspectRatio(contentMode: .fill)
                                        } else {
                                            Color.secondary.opacity(0.15)
                                        }
                                    }
                                    .frame(width: 148, height: 84)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.1), lineWidth: 1))
                                    .onTapGesture { previewImageURL = url }
                                }
                            }
                        }
                    }
                }
                .padding(16)

                Divider()

                // Native WKWebView Markdown + HTML + Remote Images Description
                if let body = project.bodyMarkdown, !body.isEmpty {
                    RichDescriptionWebView(bodyText: body, isHTML: project.bodyIsHTML)
                        .padding(.horizontal, 14)
                        .padding(.top, 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isLoadingDetails {
                    ProgressView("Loading description…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("No Extended Description", systemImage: "doc.text", description: Text(project.description))
                }
            } else {
                ContentUnavailableView(
                    "Browse \(kind.displayName)",
                    systemImage: "arrow.down.circle",
                    description: Text("Select a project on the left to inspect its description, screenshots, and compatible versions.")
                )
            }

            Divider()

            HStack {
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                } else if !installStatus.isEmpty {
                    Label(installStatus, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.glass)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Actions

    private func refreshInstalledIDs() {
        let local = ResourceScanner.scan(kind: kind, in: instance)
        installedProjectIDs = Set(local.compactMap(\.remoteProjectID))
    }

    private func performSearch() async {
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        do {
            switch provider {
            case .modrinth:
                results = try await model.modrinthClient.search(
                    query: searchQuery,
                    kind: kind,
                    mcVersion: instance.minecraftVersion.isEmpty ? nil : instance.minecraftVersion,
                    loader: kind == .mod ? instance.modLoader : nil,
                    sort: sortOption.modrinthValue
                )
            case .curseForge:
                results = try await model.curseForgeClient.search(
                    query: searchQuery,
                    kind: kind,
                    mcVersion: instance.minecraftVersion.isEmpty ? nil : instance.minecraftVersion,
                    loader: kind == .mod ? instance.modLoader : nil,
                    apiKey: model.settings.effectiveCurseForgeAPIKey
                )
            }
            if selectedProject == nil || !results.contains(where: { $0.id == selectedProject?.id }) {
                selectedProject = results.first
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadDetails(for project: RemoteProject) async {
        isLoadingDetails = true
        errorMessage = nil
        detailedProject = project
        versions = []
        selectedVersionID = nil
        defer { isLoadingDetails = false }

        do {
            let mcVer = instance.minecraftVersion.isEmpty ? nil : instance.minecraftVersion
            let loader = kind == .mod ? instance.modLoader : nil
            switch project.provider {
            case .modrinth:
                async let detail = model.modrinthClient.fetchProject(idOrSlug: project.id, token: model.settings.customModrinthToken)
                async let vers = model.modrinthClient.fetchVersions(projectID: project.id, mcVersion: mcVer, loader: loader, token: model.settings.customModrinthToken)
                if let loaded = try? await detail {
                    // Preserve author from search result when detail endpoint omits author
                    detailedProject = RemoteProject(
                        id: loaded.id,
                        provider: loaded.provider,
                        kind: loaded.kind,
                        slug: loaded.slug,
                        title: loaded.title,
                        description: loaded.description,
                        bodyMarkdown: loaded.bodyMarkdown,
                        author: loaded.author.isEmpty ? project.author : loaded.author,
                        downloads: loaded.downloads,
                        iconURL: loaded.iconURL ?? project.iconURL,
                        websiteURL: loaded.websiteURL ?? project.websiteURL,
                        categories: loaded.categories,
                        galleryURLs: loaded.galleryURLs,
                        bodyIsHTML: false
                    )
                }
                versions = try await vers
            case .curseForge:
                async let descHTML = model.curseForgeClient.fetchDescription(modID: project.id, apiKey: model.settings.effectiveCurseForgeAPIKey)
                async let vers = model.curseForgeClient.fetchFiles(
                    modID: project.id,
                    mcVersion: mcVer,
                    loader: loader,
                    apiKey: model.settings.effectiveCurseForgeAPIKey
                )
                let html = (try? await descHTML) ?? ""
                detailedProject = RemoteProject(
                    id: project.id,
                    provider: .curseForge,
                    kind: project.kind,
                    slug: project.slug,
                    title: project.title,
                    description: project.description,
                    bodyMarkdown: html,
                    author: project.author,
                    downloads: project.downloads,
                    iconURL: project.iconURL,
                    websiteURL: project.websiteURL,
                    categories: project.categories,
                    galleryURLs: project.galleryURLs,
                    bodyIsHTML: true
                )
                versions = try await vers
            }
            selectedVersionID = versions.first?.id
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func installSelected() {
        guard let project = detailedProject ?? selectedProject,
              let ver = versions.first(where: { $0.id == selectedVersionID }) else { return }

        isInstalling = true
        errorMessage = nil
        installStatus = "Installing \(project.title)…"

        Task {
            defer { isInstalling = false }
            let destDir = kind.targetDirectory(in: instance)
            do {
                try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
                guard let url = ver.downloadURL else {
                    if let web = ver.websiteFallbackURL {
                        blockedMods = [BlockedModItem(
                            id: "\(project.id)-\(ver.id)",
                            name: project.title,
                            fileName: ver.fileName,
                            websiteURL: web,
                            destinationDir: destDir
                        )]
                        showBlockedSheet = true
                    }
                    return
                }

                let destFile = destDir.appendingPathComponent(ver.fileName)
                try await model.downloadManager.downloadSingle(DownloadTaskItem(
                    url: url,
                    destination: destFile,
                    sha1: ver.sha1,
                    sha512: ver.sha512,
                    expectedSize: ver.fileSize
                ))
                ResourceScanner.writePackwizMetadata(
                    in: destDir,
                    fileName: ver.fileName,
                    displayName: project.title,
                    provider: project.provider,
                    projectID: project.id,
                    versionID: ver.id,
                    sha512: ver.sha512
                )

                if kind == .mod && project.provider == .modrinth {
                    for dep in ver.dependencies where dep.required {
                        if let depVers = try? await model.modrinthClient.fetchVersions(
                            projectID: dep.projectID,
                            mcVersion: instance.minecraftVersion,
                            loader: instance.modLoader
                        ), let chosenDep = depVers.first, let depURL = chosenDep.downloadURL {
                            installStatus = "Installing dependency \(chosenDep.fileName)…"
                            let depDest = destDir.appendingPathComponent(chosenDep.fileName)
                            try? await model.downloadManager.downloadSingle(DownloadTaskItem(
                                url: depURL,
                                destination: depDest,
                                sha1: chosenDep.sha1,
                                sha512: chosenDep.sha512,
                                expectedSize: chosenDep.fileSize
                            ))
                        }
                    }
                }

                installedProjectIDs.insert(project.id)
                installStatus = "Installed \(ver.fileName)"
                onInstalled()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
