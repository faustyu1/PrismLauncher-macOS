import SwiftUI
import PrismCore

public struct SetupWizardView: View {
    @Bindable public var model: PrismAppModel
    @Environment(\.dismiss) private var dismiss

    @State private var step: Int = 0
    @State private var offlineUsername: String = ""
    @State private var isDownloadingJava: Bool = false
    @State private var javaDownloadStatus: String = ""

    public init(model: PrismAppModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(systemName: "cube.transparent.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                Text("Welcome to Prism Launcher")
                    .font(.title2.weight(.bold))
                Text("Native macOS edition with Liquid Glass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 24)
            .padding(.bottom, 16)

            Divider()

            Group {
                switch step {
                case 0: javaStep
                case 1: accountStep
                default: appearanceStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)

            Divider()

            HStack {
                if step > 0 {
                    Button("Back") { step -= 1 }
                        .buttonStyle(.glass)
                }
                Spacer()
                Text("Step \(step + 1) of 3")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if step < 2 {
                    Button("Continue") { step += 1 }
                        .buttonStyle(.glassProminent)
                } else {
                    Button("Finish") {
                        model.settings.setupWizardDone = true
                        dismiss()
                    }
                    .buttonStyle(.glassProminent)
                }
            }
            .padding(16)
        }
        .frame(width: 560, height: 460)
        .task {
            if model.detectedJavas.isEmpty {
                await model.refreshJavaInstallations()
            }
        }
    }

    private var javaStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Java Runtime")
                .font(.headline)
            Text("Minecraft requires Java 17 or 21 on Apple Silicon Macs.")
                .font(.callout)
                .foregroundStyle(.secondary)

            if model.isScanningJava {
                ProgressView("Scanning macOS Java installations…")
            } else if model.detectedJavas.isEmpty {
                ContentUnavailableView("No Java Found", systemImage: "cup.and.saucer", description: Text("Download Adoptium Java 21 automatically or install OpenJDK."))
            } else {
                List(model.detectedJavas) { java in
                    HStack {
                        Image(systemName: model.settings.javaPath == java.path ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(model.settings.javaPath == java.path ? Color.accentColor : .secondary)
                        VStack(alignment: .leading) {
                            Text("Java \(java.version.rawString) (\(java.normalizedArch))")
                                .font(.callout.weight(.semibold))
                            Text(java.path)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(java.vendor).font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { model.settings.javaPath = java.path }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Button("Rescan") {
                    Task { await model.refreshJavaInstallations() }
                }
                .buttonStyle(.glass)

                Button {
                    downloadJava21()
                } label: {
                    if isDownloadingJava {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Download Java 21", systemImage: "arrow.down.circle")
                    }
                }
                .buttonStyle(.glass)
                .disabled(isDownloadingJava)

                if !javaDownloadStatus.isEmpty {
                    Text(javaDownloadStatus).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var accountStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Account")
                .font(.headline)
            Text("You can sign in with a Microsoft account now or add an offline profile for local testing.")
                .font(.callout)
                .foregroundStyle(.secondary)

            if !model.accountStore.accounts.isEmpty {
                ForEach(model.accountStore.accounts) { acc in
                    Label("\(acc.profileName) (\(acc.type.rawValue))", systemImage: "person.crop.circle.badge.checkmark")
                }
            }

            HStack {
                TextField("Offline player name", text: $offlineUsername)
                    .textFieldStyle(.roundedBorder)
                Button("Add Offline") {
                    guard !offlineUsername.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    _ = try? model.accountStore.addOfflineAccount(username: offlineUsername)
                    offlineUsername = ""
                }
                .buttonStyle(.glass)
            }
        }
    }

    private var appearanceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("macOS Integration & Liquid Glass")
                .font(.headline)
            Toggle("Show Prism Launcher in Menu Bar for quick launch", isOn: Binding(
                get: { model.settings.showMenuBarExtra },
                set: { model.settings.showMenuBarExtra = $0 }
            ))
            Toggle("Automatic Java version switching per instance", isOn: Binding(
                get: { model.settings.automaticJavaSwitch },
                set: { model.settings.automaticJavaSwitch = $0 }
            ))
            Toggle("Show Prism Launcher News in sidebar", isOn: Binding(
                get: { model.settings.showNews },
                set: { model.settings.showNews = $0 }
            ))
            Spacer()
        }
    }

    private func downloadJava21() {
        isDownloadingJava = true
        javaDownloadStatus = "Fetching Adoptium metadata…"
        Task {
            defer { isDownloadingJava = false }
            let runtimes = await model.javaDownloader.fetchAvailableRuntimes(major: 21, metaClient: model.metaClient)
            guard let first = runtimes.first else {
                javaDownloadStatus = "No Java 21 runtime found."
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
