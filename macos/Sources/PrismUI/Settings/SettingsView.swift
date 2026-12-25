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
                .tabItem { Label("Liquid Glass", systemImage: "sparkles") }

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
                LabeledContent("Active Path") {
                    Text(model.paths.dataRoot.path)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.open(model.paths.dataRoot)
                    }
                    .buttonStyle(.glass)
                    Button("Reload Instances & Settings") {
                        model.settings.reload()
                        model.instanceStore.reload()
                        model.accountStore.reload()
                    }
                    .buttonStyle(.glass)
                }
            }

            Section("Console & Lifecycle") {
                Toggle("Show console while game is running", isOn: Binding(
                    get: { model.settings.showConsole },
                    set: { model.settings.showConsole = $0 }
                ))
                Toggle("Show console when game crashes", isOn: Binding(
                    get: { model.settings.showConsoleOnError },
                    set: { model.settings.showConsoleOnError = $0 }
                ))
                Toggle("Close console automatically when game quits cleanly", isOn: Binding(
                    get: { model.settings.autoCloseConsole },
                    set: { model.settings.autoCloseConsole = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var appearanceTab: some View {
        Form {
            Section("macOS Liquid Glass & Integration") {
                Toggle("Show Menu Bar Quick Launch Extra", isOn: Binding(
                    get: { showMenuBarExtra },
                    set: {
                        showMenuBarExtra = $0
                        model.settings.showMenuBarExtra = $0
                    }
                ))
                Toggle("Show Prism Launcher News in Sidebar", isOn: Binding(
                    get: { model.settings.showNews },
                    set: { model.settings.showNews = $0 }
                ))
                Toggle("Enable Cat Pack Artwork", isOn: Binding(
                    get: { model.settings.catPackEnabled },
                    set: { model.settings.catPackEnabled = $0 }
                ))
            }

            Section("Accessibility") {
                Text("Prism Launcher automatically honors macOS System Settings for Reduce Transparency, Reduce Motion, and Light/Dark appearance.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var javaTab: some View {
        Form {
            Section("Java Runtime") {
                Toggle("Automatically pick compatible Java per Minecraft version", isOn: Binding(
                    get: { model.settings.automaticJavaSwitch },
                    set: { model.settings.automaticJavaSwitch = $0 }
                ))
                TextField("Default Java Binary", text: Binding(
                    get: { model.settings.javaPath },
                    set: { model.settings.javaPath = $0 }
                ))
                HStack {
                    Button("Auto-Detect macOS JDKs") {
                        Task { await model.refreshJavaInstallations() }
                    }
                    .buttonStyle(.glass)

                    Menu("Download Managed JDK") {
                        Button("Download Java 21 (Adoptium)") { downloadJava(major: 21) }
                        Button("Download Java 17 (Adoptium)") { downloadJava(major: 17) }
                        Button("Download Java 8 (Azul/Adoptium)") { downloadJava(major: 8) }
                    }
                    .disabled(isDownloadingJava)

                    if !javaDownloadStatus.isEmpty {
                        Text(javaDownloadStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }

                if !model.detectedJavas.isEmpty {
                    ForEach(model.detectedJavas) { j in
                        HStack {
                            Image(systemName: model.settings.javaPath == j.path ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(model.settings.javaPath == j.path ? Color.accentColor : .secondary)
                            Text("Java \(j.version.rawString) · \(j.vendor) (\(j.normalizedArch))")
                                .font(.callout)
                            Spacer()
                            Button("Use") { model.settings.javaPath = j.path }
                                .buttonStyle(.glass)
                        }
                    }
                }
            }

            Section("Default Memory Allocation") {
                VStack(alignment: .leading) {
                    Text("Minimum RAM: \(model.settings.minMemAlloc) MiB")
                    Slider(value: Binding(
                        get: { Double(model.settings.minMemAlloc) },
                        set: { model.settings.minMemAlloc = Int($0) }
                    ), in: 256...max(512, Double(model.settings.maxMemAlloc)), step: 128)
                }
                VStack(alignment: .leading) {
                    Text("Maximum RAM: \(model.settings.maxMemAlloc) MiB (System RAM: \(Int(maxSystemMiB)) MiB)")
                    Slider(value: Binding(
                        get: { Double(model.settings.maxMemAlloc) },
                        set: { model.settings.maxMemAlloc = Int($0) }
                    ), in: 512...maxSystemMiB, step: 256)
                }
                TextField("Global JVM Arguments", text: Binding(
                    get: { model.settings.jvmArgs },
                    set: { model.settings.jvmArgs = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var minecraftTab: some View {
        Form {
            Section("Default Game Window") {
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
                    TextField("Height", value: Binding(
                        get: { model.settings.minecraftWinHeight },
                        set: { model.settings.minecraftWinHeight = $0 }
                    ), format: .number).frame(width: 100)
                }
            }

            Section("macOS Native Libraries") {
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

            Section("Custom Commands") {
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
            Section("API Keys (Optional Overrides)") {
                SecureField("CurseForge API Key override", text: Binding(
                    get: { model.settings.customCurseForgeAPIKey },
                    set: { model.settings.customCurseForgeAPIKey = $0 }
                ))
                SecureField("Modrinth Personal Token", text: Binding(
                    get: { model.settings.customModrinthToken },
                    set: { model.settings.customModrinthToken = $0 }
                ))
                TextField("Microsoft MSA Client ID override", text: Binding(
                    get: { model.settings.customMSAClientID },
                    set: { model.settings.customMSAClientID = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var updatesTab: some View {
        Form {
            Section("Prism Launcher Updates (Appcast)") {
                LabeledContent("Installed Version", value: "\(PrismBuildInfo.version) (macOS SwiftUI)")
                Toggle("Automatically check for updates", isOn: Binding(
                    get: { model.settings.autoCheckUpdates },
                    set: { model.settings.autoCheckUpdates = $0 }
                ))
                HStack {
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
        updateStatus = "Checking prismlauncher.org appcast…"
        Task {
            defer { isCheckingUpdate = false }
            do {
                if let rel = try await AppcastUpdater.checkForUpdates() {
                    availableUpdate = rel
                    updateStatus = "Version \(rel.version) is available!"
                } else {
                    availableUpdate = nil
                    updateStatus = "You are up to date."
                }
            } catch {
                updateStatus = error.localizedDescription
            }
        }
    }

    private func downloadJava(major: Int) {
        isDownloadingJava = true
        javaDownloadStatus = "Fetching Java \(major)…"
        Task {
            defer { isDownloadingJava = false }
            let runtimes = await model.javaDownloader.fetchAvailableRuntimes(major: major, metaClient: model.metaClient)
            guard let first = runtimes.first else {
                javaDownloadStatus = "No Java \(major) build available."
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
