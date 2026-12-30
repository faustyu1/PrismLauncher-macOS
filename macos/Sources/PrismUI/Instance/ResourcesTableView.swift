import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PrismCore

public struct ResourcesTableView: View {
    @Bindable public var model: PrismAppModel
    public let instance: MinecraftInstance
    public let kind: ResourceKind

    @State private var items: [LocalResourceItem] = []
    @State private var isLoading: Bool = true
    @State private var searchText: String = ""
    @State private var showBrowser: Bool = false
    @State private var isCheckingUpdates: Bool = false
    @State private var updateCandidates: [ModUpdateCandidate] = []
    @State private var statusMessage: String = ""
    @State private var isDropTargeted: Bool = false

    public init(model: PrismAppModel, instance: MinecraftInstance, kind: ResourceKind) {
        self.model = model
        self.instance = instance
        self.kind = kind
    }

    private var filteredItems: [LocalResourceItem] {
        guard !searchText.isEmpty else { return items }
        return items.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchText)
            || $0.fileName.localizedCaseInsensitiveContains(searchText)
            || $0.authors.localizedCaseInsensitiveContains(searchText)
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Filter \(kind.displayName.lowercased())…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)

                Spacer()

                if !updateCandidates.isEmpty {
                    Button("Update \(updateCandidates.count)") {
                        applyAllUpdates()
                    }
                    .buttonStyle(.glassProminent)
                    .fixedSize()
                }

                Button {
                    checkForUpdates()
                } label: {
                    if isCheckingUpdates {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Check Updates", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(.glass)
                .fixedSize()
                .disabled(isCheckingUpdates || items.isEmpty)

                Button {
                    showBrowser = true
                } label: {
                    Label("Download \(kind.displayName)", systemImage: "plus")
                }
                .buttonStyle(.glass)
                .fixedSize()

                Button {
                    let dir = kind.targetDirectory(in: instance)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(dir)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.glass)
                .fixedSize()
                .help("Open \(kind.displayName) Folder")
            }
            .padding(14)

            Divider()

            if isLoading && items.isEmpty {
                ProgressView("Loading \(kind.displayName.lowercased())…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredItems.isEmpty {
                ContentUnavailableView {
                    Label("No \(kind.displayName)", systemImage: "shippingbox")
                } description: {
                    Text("Download from Modrinth or CurseForge, or drop files here.")
                } actions: {
                    Button("Download \(kind.displayName)") { showBrowser = true }
                        .buttonStyle(.glassProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(filteredItems) { item in
                        HStack(spacing: 12) {
                            Toggle("", isOn: Binding(
                                get: { item.isEnabled },
                                set: { newValue in
                                    _ = try? ResourceScanner.setEnabled(newValue, for: item)
                                    reload()
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .labelsHidden()

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.displayName)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(item.isEnabled ? .primary : .secondary)
                                    .lineLimit(1)
                                Text(item.fileName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 12)

                            if !item.version.isEmpty {
                                Text(item.version)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            if let provider = item.provider {
                                Text(provider.rawValue)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 72, alignment: .trailing)
                                    .lineLimit(1)
                            }

                            Text(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 60, alignment: .trailing)
                                .lineLimit(1)

                            Button {
                                try? ResourceScanner.deleteResource(item)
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
                            Button(item.isEnabled ? "Disable" : "Enable") {
                                _ = try? ResourceScanner.setEnabled(!item.isEnabled, for: item)
                                reload()
                            }
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
                            }
                            Divider()
                            Button("Move to Trash", role: .destructive) {
                                try? ResourceScanner.deleteResource(item)
                                reload()
                            }
                        }
                    }
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }

            if !statusMessage.isEmpty {
                Divider()
                HStack {
                    Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .sheet(isPresented: $showBrowser) {
            ResourceBrowserSheet(model: model, instance: instance, kind: kind) {
                reload()
            }
        }
        .task(id: "\(instance.id)::\(kind.rawValue)") {
            await reloadAsync()
        }
    }

    private func reload() {
        Task { await reloadAsync() }
    }

    private func reloadAsync() async {
        isLoading = items.isEmpty
        let scanned = await ResourceScanner.scanAsync(kind: kind, in: instance)
        items = scanned
        isLoading = false
    }

    private func checkForUpdates() {
        isCheckingUpdates = true
        statusMessage = "Checking for updates…"
        let currentItems = items
        Task {
            defer { isCheckingUpdates = false }
            var hashMap: [String: LocalResourceItem] = [:]
            for item in currentItems {
                if let data = try? Data(contentsOf: item.fileURL) {
                    let sha512 = DownloadManager.sha512Hex(of: data)
                    hashMap[sha512] = item
                }
            }
            do {
                let candidates = try await model.modrinthClient.checkUpdates(
                    sha512ToResource: hashMap,
                    mcVersion: instance.minecraftVersion,
                    loader: instance.modLoader
                )
                updateCandidates = candidates
                statusMessage = candidates.isEmpty ? "Up to date." : "\(candidates.count) update(s) available."
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func applyAllUpdates() {
        let toApply = updateCandidates
        updateCandidates = []
        statusMessage = "Updating \(toApply.count) file(s)…"
        Task {
            let destDir = kind.targetDirectory(in: instance)
            var updated = 0
            for candidate in toApply {
                guard let url = candidate.latestVersion.downloadURL else { continue }
                let newDest = destDir.appendingPathComponent(candidate.latestVersion.fileName)
                do {
                    try await model.downloadManager.downloadSingle(DownloadTaskItem(
                        url: url,
                        destination: newDest,
                        sha1: candidate.latestVersion.sha1,
                        sha512: candidate.latestVersion.sha512,
                        expectedSize: candidate.latestVersion.fileSize
                    ))
                    if candidate.localResource.fileURL != newDest {
                        try? FileManager.default.removeItem(at: candidate.localResource.fileURL)
                    }
                    updated += 1
                } catch {
                    statusMessage = "Failed updating \(candidate.localResource.displayName): \(error.localizedDescription)"
                }
            }
            reload()
            statusMessage = "Updated \(updated) file(s)."
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let destDir = kind.targetDirectory(in: instance)
        try? FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let srcURL = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    let dst = destDir.appendingPathComponent(srcURL.lastPathComponent)
                    try? FileManager.default.removeItem(at: dst)
                    try? FileManager.default.copyItem(at: srcURL, to: dst)
                    Task { @MainActor in reload() }
                }
            }
        }
        return true
    }
}
