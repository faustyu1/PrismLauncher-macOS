import SwiftUI
import AppKit
import PrismCore

public struct PrismSettingsView: View {
    @Bindable public var model: PrismAppModel
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra: Bool = true
    @State private var updateStatus: String = ""
    @State private var availableUpdate: AppcastRelease?
    @State private var isCheckingUpdate: Bool = false
    @State private var javaDownloadStatus: String = ""
    @State private var isDownloadingJava: Bool = false

    public init(model: PrismAppModel) {
        self.model = model
    }

    private var maxSystemMiB: Double {
        Double(max(4096, Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))))
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }

            appearanceTab
                .tabItem { Label("Appearance", systemImage: "paintbrush") }

            AccountsManagerView(model: model)
                .tabItem { Label("Accounts", systemImage: "person.crop.circle") }

            javaTab
                .tabItem { Label("Java", systemImage: "cup.and.saucer") }

            minecraftTab
                .tabItem { Label("Minecraft", systemImage: "cube.box") }

            networkAPIsTab
                .tabItem { Label("Network & APIs", systemImage: "network") }

            updatesTab
                .tabItem { Label("Updates", systemImage: "arrow.triangle.2.circlepath") }
        }
        .frame(width: 720, height: 500)
    }

    private var generalTab: some View {
        Form {
            Section("Data Directory") {
                LabeledContent("Location") {
                    Text(model.paths.dataRoot.path)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(spacing: 8) {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.open(model.paths.dataRoot)
                    }
                    .buttonStyle(.glass)
                    Button("Reload Data") {
                        model.settings.reload()
                        model.instanceStore.reload()
                        model.accountStore.reload()
                    }
                    .buttonStyle(.glass)
                }
            }

            Section("Console") {
                Toggle("Show console while game is running", isOn: Binding(
                    get: { model.settings.showConsole },
                    set: { model.settings.showConsole = $0 }
                ))
                Toggle("Show console on crash", isOn: Binding(
                    get: { model.settings.showConsoleOnError },
                    set: { model.settings.showConsoleOnError = $0 }
                ))
                Toggle("Close console when game exits cleanly", isOn: Binding(
                    get: { model.settings.autoCloseConsole },
                    set: { model.settings.autoCloseConsole = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var appearanceTab: some View {
        Form {
            Section("Interface") {
                Toggle("Show menu bar quick launch", isOn: Binding(
                    get: { showMenuBarExtra },
                    set: {
                        showMenuBarExtra = $0
                        model.settings.showMenuBarExtra = $0
                    }
                ))
                Toggle("Show news in sidebar", isOn: Binding(
                    get: { model.settings.showNews },
                    set: { model.settings.showNews = $0 }
                ))
                Toggle("Enable cat pack artwork", isOn: Binding(
                    get: { model.settings.catPackEnabled },
                    set: { model.settings.catPackEnabled = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var javaTab: some View {
        Form {
            Section("Java Runtime") {
                Toggle("Pick compatible Java automatically per version", isOn: Binding(
                    get: { model.settings.automaticJavaSwitch },
                    set: { model.settings.automaticJavaSwitch = $0 }
                ))
                TextField("Default Java Binary", text: Binding(
                    get: { model.settings.javaPath },
                    set: { model.settings.javaPath = $0 }
                ))
                HStack(spacing: 8) {
                    Button("Scan System") {
                        Task { await model.refreshJavaInstallations() }
                    }
                    .buttonStyle(.glass)

                    Menu("Download JDK") {
                        Button("Java 21 (Adoptium)") { downloadJava(major: 21) }
                        Button("Java 17 (Adoptium)") { downloadJava(major: 17) }
                        Button("Java 8 (Adoptium)") { downloadJava(major: 8) }
                    }
                    .disabled(isDownloadingJava)

                    if !javaDownloadStatus.isEmpty {
                        Text(javaDownloadStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if !model.detectedJavas.isEmpty {
                    ForEach(model.detectedJavas) { j in
                        HStack(spacing: 10) {
                            Image(systemName: model.settings.javaPath == j.path ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(model.settings.javaPath == j.path ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Java \(j.version.rawString)")
                                    .font(.callout.weight(.medium))
                                Text("\(j.vendor) (\(j.normalizedArch))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Use") { model.settings.javaPath = j.path }
                                .buttonStyle(.glass)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { model.settings.javaPath = j.path }
                    }
                }
            }

            Section("Memory") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Minimum RAM: \(model.settings.minMemAlloc) MiB")
                        .font(.callout.monospacedDigit())
                    Slider(value: Binding(
                        get: { Double(model.settings.minMemAlloc) },
                        set: { model.settings.minMemAlloc = Int($0) }
                    ), in: 256...max(512, Double(model.settings.maxMemAlloc)), step: 128)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Maximum RAM: \(model.settings.maxMemAlloc) MiB")
                        .font(.callout.monospacedDigit())
                        .help("System RAM: \(Int(maxSystemMiB)) MiB")
                    Slider(value: Binding(
                        get: { Double(model.settings.maxMemAlloc) },
                        set: { model.settings.maxMemAlloc = Int($0) }
                    ), in: 512...maxSystemMiB, step: 256)
                }
                TextField("JVM Arguments", text: Binding(
                    get: { model.settings.jvmArgs },
                    set: { model.settings.jvmArgs = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var minecraftTab: some View {
        Form {
            Section("Game Window") {
                Toggle("Start maximized", isOn: Binding(
                    get: { model.settings.launchMaximized },
                    set: { model.settings.launchMaximized = $0 }
                ))
                HStack {
                    TextField("Width", value: Binding(
                        get: { model.settings.minecraftWinWidth },
                        set: { model.settings.minecraftWinWidth = $0 }
                    ), format: .number).frame(width: 100)
                    Text("×")
                        .foregroundStyle(.secondary)
                    TextField("Height", value: Binding(
                        get: { model.settings.minecraftWinHeight },
                        set: { model.settings.minecraftWinHeight = $0 }
                    ), format: .number).frame(width: 100)
                }
            }

            Section("Native Libraries") {
                Toggle("Use custom libglfw.dylib", isOn: Binding(
                    get: { model.settings.useNativeGLFW },
                    set: { model.settings.useNativeGLFW = $0 }
                ))
                if model.settings.useNativeGLFW {
                    TextField("libglfw.dylib path", text: Binding(
                        get: { model.settings.customGLFWPath },
                        set: { model.settings.customGLFWPath = $0 }
                    ))
                }
                Toggle("Use custom libopenal.dylib", isOn: Binding(
                    get: { model.settings.useNativeOpenAL },
                    set: { model.settings.useNativeOpenAL = $0 }
                ))
                if model.settings.useNativeOpenAL {
                    TextField("libopenal.dylib path", text: Binding(
                        get: { model.settings.customOpenALPath },
                        set: { model.settings.customOpenALPath = $0 }
                    ))
                }
            }

            Section("Commands") {
                TextField("Wrapper Command", text: Binding(
                    get: { model.settings.wrapperCommand },
                    set: { model.settings.wrapperCommand = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var networkAPIsTab: some View {
        Form {
            Section("Downloads") {
                Stepper("Concurrent Downloads: \(model.settings.concurrentDownloads)", value: Binding(
                    get: { model.settings.concurrentDownloads },
                    set: { model.settings.concurrentDownloads = $0 }
                ), in: 1...24)
            }
            Section("API Keys") {
                SecureField("CurseForge API Key", text: Binding(
                    get: { model.settings.customCurseForgeAPIKey },
                    set: { model.settings.customCurseForgeAPIKey = $0 }
                ))
                SecureField("Modrinth Personal Token", text: Binding(
                    get: { model.settings.customModrinthToken },
                    set: { model.settings.customModrinthToken = $0 }
                ))
                TextField("Microsoft Client ID", text: Binding(
                    get: { model.settings.customMSAClientID },
                    set: { model.settings.customMSAClientID = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var updatesTab: some View {
        Form {
            Section("Updates") {
                LabeledContent("Version", value: PrismBuildInfo.version)
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { model.settings.autoCheckUpdates },
                    set: { model.settings.autoCheckUpdates = $0 }
                ))
                HStack(spacing: 10) {
                    Button {
                        checkUpdates()
                    } label: {
                        if isCheckingUpdate {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(isCheckingUpdate)

                    if !updateStatus.isEmpty {
                        Text(updateStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let rel = availableUpdate, let url = rel.downloadURL {
                    Link("Download Prism Launcher \(rel.version)", destination: url)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func checkUpdates() {
        isCheckingUpdate = true
        updateStatus = "Checking…"
        Task {
            defer { isCheckingUpdate = false }
            do {
                if let rel = try await AppcastUpdater.checkForUpdates() {
                    availableUpdate = rel
                    updateStatus = "Version \(rel.version) is available."
                } else {
                    availableUpdate = nil
                    updateStatus = "Up to date."
                }
            } catch {
                updateStatus = error.localizedDescription
            }
        }
    }

    private func downloadJava(major: Int) {
        isDownloadingJava = true
        javaDownloadStatus = "Downloading Java \(major)…"
        Task {
            defer { isDownloadingJava = false }
            let runtimes = await model.javaDownloader.fetchAvailableRuntimes(major: major, metaClient: model.metaClient)
            guard let first = runtimes.first else {
                javaDownloadStatus = "No Java \(major) build found."
                return
            }
            do {
                let installed = try await model.javaDownloader.install(runtime: first) { _, msg in
                    Task { @MainActor in javaDownloadStatus = msg }
                }
                model.settings.javaPath = installed.path
                await model.refreshJavaInstallations()
                javaDownloadStatus = "Installed Java \(installed.version.rawString)"
            } catch {
                javaDownloadStatus = error.localizedDescription
            }
        }
    }
}
