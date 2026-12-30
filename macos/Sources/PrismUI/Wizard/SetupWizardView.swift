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
            HStack(spacing: 12) {
                InstanceArtworkView(
                    iconKey: "prismlauncher",
                    loader: .vanilla,
                    iconsDir: model.paths.iconsDir,
                    size: 40
                )
                Text("Set Up Prism Launcher")
                    .font(.title2.weight(.semibold))
                Spacer()
                Text("\(step + 1) / 3")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            Group {
                switch step {
                case 0: javaStep
                case 1: accountStep
                default: preferencesStep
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
        .frame(width: 560, height: 440)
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

            if model.isScanningJava {
                ProgressView("Scanning Java installations…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.detectedJavas.isEmpty {
                ContentUnavailableView(
                    "No Java Found",
                    systemImage: "cup.and.saucer",
                    description: Text("Download Java 21 below to launch Minecraft.")
                )
            } else {
                List(model.detectedJavas) { java in
                    HStack(spacing: 10) {
                        Image(systemName: model.settings.javaPath == java.path ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(model.settings.javaPath == java.path ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Java \(java.version.rawString)")
                                .font(.callout.weight(.medium))
                            Text(java.path)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Text("\(java.vendor) (\(java.normalizedArch))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { model.settings.javaPath = java.path }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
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
                    Text(javaDownloadStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var accountStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Account")
                .font(.headline)

            if !model.accountStore.accounts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.accountStore.accounts) { acc in
                        Label("\(acc.profileName) (\(acc.type.rawValue))", systemImage: "person.crop.circle")
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Offline username", text: $offlineUsername)
                    .textFieldStyle(.roundedBorder)
                Button("Add Offline") {
                    guard !offlineUsername.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    _ = try? model.accountStore.addOfflineAccount(username: offlineUsername)
                    offlineUsername = ""
                }
                .buttonStyle(.glass)
                .fixedSize()
            }
            Spacer()
        }
    }

    private var preferencesStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Preferences")
                .font(.headline)
            Toggle("Show menu bar quick launch", isOn: Binding(
                get: { model.settings.showMenuBarExtra },
                set: { model.settings.showMenuBarExtra = $0 }
            ))
            Toggle("Pick compatible Java automatically per version", isOn: Binding(
                get: { model.settings.automaticJavaSwitch },
                set: { model.settings.automaticJavaSwitch = $0 }
            ))
            Toggle("Show news in sidebar", isOn: Binding(
                get: { model.settings.showNews },
                set: { model.settings.showNews = $0 }
            ))
            Spacer()
        }
    }

    private func downloadJava21() {
        isDownloadingJava = true
        javaDownloadStatus = "Downloading Java 21…"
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
