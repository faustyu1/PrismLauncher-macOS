import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PrismCore

public struct AccountsManagerView: View {
    @Bindable public var model: PrismAppModel

    @State private var selectedAccountID: String?
    @State private var offlineName: String = ""
    @State private var deviceChallenge: DeviceCodeChallenge?
    @State private var authStatus: String = ""
    @State private var errorMessage: String?
    @State private var authTask: Task<Void, Never>?
    @State private var isSlimPreview: Bool = false
    @State private var animateWalk: Bool = true
    @State private var isUploadingSkin: Bool = false

    public init(model: PrismAppModel) {
        self.model = model
    }

    private var selectedAccount: MinecraftAccount? {
        if let id = selectedAccountID, let found = model.accountStore.accounts.first(where: { $0.id == id }) {
            return found
        }
        return model.accountStore.defaultAccount
    }

    public var body: some View {
        HSplitView {
            // Left: Accounts List & Sign-In
            VStack(spacing: 12) {
                HStack {
                    Text("Accounts").font(.headline)
                    Spacer()
                    Button("Add Microsoft") { startMicrosoftLogin() }
                        .buttonStyle(.glassProminent)
                        .disabled(deviceChallenge != nil)
                }

                List(model.accountStore.accounts, selection: $selectedAccountID) { account in
                    HStack(spacing: 10) {
                        SkinFaceAvatarView(skinData: account.profile?.skin.pngData, size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.profileName).font(.callout.weight(.semibold))
                            Text(account.type.rawValue).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if account.isDefault {
                            Text("Default")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(account.id)
                    .contextMenu {
                        Button("Set as Default") { try? model.accountStore.setDefaultAccount(id: account.id) }
                        if account.type == .msa {
                            Button("Refresh Session") { refresh(account) }
                        }
                        Divider()
                        Button("Remove Account", role: .destructive) {
                            try? model.accountStore.removeAccount(id: account.id)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))

                if let challenge = deviceChallenge {
                    VStack(spacing: 8) {
                        HStack(spacing: 12) {
                            if let qr = QRCodeGenerator.generateImage(from: challenge.verificationURI.absoluteString, size: 96) {
                                Image(nsImage: qr)
                                    .resizable()
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Microsoft Code:").font(.caption).foregroundStyle(.secondary)
                                Text(challenge.userCode).font(.title3.monospaced().weight(.bold)).textSelection(.enabled)
                                Text(authStatus).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Button("Copy & Open Browser") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(challenge.userCode, forType: .string)
                                NSWorkspace.shared.open(challenge.verificationURI)
                            }
                            .buttonStyle(.glassProminent)
                            Button("Cancel") {
                                authTask?.cancel()
                                deviceChallenge = nil
                            }
                            .buttonStyle(.glass)
                        }
                    }
                    .padding(10)
                    .adaptiveGlass(.regular, in: RoundedRectangle(cornerRadius: 12))
                }

                HStack(spacing: 6) {
                    TextField("Offline username", text: $offlineName)
                        .textFieldStyle(.roundedBorder)
                    Button("Add Offline") {
                        guard !offlineName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        if let added = try? model.accountStore.addOfflineAccount(username: offlineName) {
                            selectedAccountID = added.id
                        }
                        offlineName = ""
                    }
                    .buttonStyle(.glass)
                }

                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red).lineLimit(2)
                }
            }
            .padding(14)
            .frame(minWidth: 310, idealWidth: 340)

            // Right: 3D Skin & Cape Studio (Metal / SceneKit)
            VStack(spacing: 12) {
                if let acc = selectedAccount {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(acc.profileName).font(.title3.weight(.bold))
                            Text(acc.profileUUID.isEmpty ? "Offline" : acc.profileUUID)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !acc.isDefault {
                            Button("Set Default") { try? model.accountStore.setDefaultAccount(id: acc.id) }
                                .buttonStyle(.glass)
                        }
                        if acc.type == .msa {
                            Button("Refresh") { refresh(acc) }
                                .buttonStyle(.glass)
                        }
                    }

                    let activeCape = acc.profile?.capes.first(where: { $0.id == acc.profile?.cape })
                    ZStack(alignment: .bottom) {
                        MinecraftSkin3DView(
                            skinData: acc.profile?.skin.pngData,
                            capeData: activeCape?.pngData,
                            isSlim: isSlimPreview,
                            animateWalk: animateWalk
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.12), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            in: RoundedRectangle(cornerRadius: 14)
                        )
                        .backgroundExtensionEffect()

                        GlassEffectContainer(spacing: 10) {
                            HStack(spacing: 12) {
                                Picker("Model", selection: $isSlimPreview) {
                                    Text("Classic").tag(false)
                                    Text("Slim").tag(true)
                                }
                                .labelsHidden()
                                .pickerStyle(.segmented)
                                .fixedSize()

                                Toggle("Animate", isOn: $animateWalk)
                                    .toggleStyle(.checkbox)
                                    .font(.callout)
                                    .fixedSize()

                                if acc.type == .msa {
                                    Button {
                                        pickAndUploadSkin(for: acc)
                                    } label: {
                                        if isUploadingSkin {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Label("Upload Skin…", systemImage: "square.and.arrow.up")
                                        }
                                    }
                                    .buttonStyle(.glassProminent)
                                    .controlSize(.regular)
                                    .fixedSize()
                                    .disabled(isUploadingSkin)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .adaptiveGlass(.regular, in: Capsule())
                        }
                        .padding(.bottom, 14)
                    }

                    if let capes = acc.profile?.capes, !capes.isEmpty, acc.type == .msa {
                        HStack {
                            Text("Cape:").font(.callout)
                            Picker("Cape", selection: Binding(
                                get: { acc.profile?.cape ?? "" },
                                set: { newCape in
                                    updateCape(for: acc, capeID: newCape.isEmpty ? nil : newCape)
                                }
                            )) {
                                Text("None").tag("")
                                ForEach(capes) { cape in
                                    Text(cape.alias).tag(cape.id)
                                }
                            }
                            .labelsHidden()
                        }
                    }
                } else {
                    ContentUnavailableView("No Account Selected", systemImage: "person.crop.circle", description: Text("Sign in with Microsoft or add an offline profile to preview skins in 3D."))
                }
            }
            .padding(14)
            .frame(minWidth: 360)
        }
        .onAppear {
            selectedAccountID = model.accountStore.defaultAccount?.id
            if let variant = selectedAccount?.profile?.skin.variant.uppercased() {
                isSlimPreview = (variant == "SLIM")
            }
        }
        .onChange(of: selectedAccountID) { _, _ in
            if let variant = selectedAccount?.profile?.skin.variant.uppercased() {
                isSlimPreview = (variant == "SLIM")
            }
        }
    }

    private func startMicrosoftLogin() {
        errorMessage = nil
        authStatus = "Requesting device code…"
        authTask = Task {
            do {
                let challenge = try await model.authEngine.startDeviceCode(clientID: model.settings.effectiveMSAClientID)
                deviceChallenge = challenge
                let account = try await model.authEngine.pollDeviceCode(
                    challenge: challenge,
                    clientID: model.settings.effectiveMSAClientID
                ) { status in
                    Task { @MainActor in authStatus = status }
                }
                try model.accountStore.upsertAccount(account)
                selectedAccountID = account.id
                deviceChallenge = nil
            } catch is CancellationError {
                deviceChallenge = nil
            } catch {
                errorMessage = error.localizedDescription
                deviceChallenge = nil
            }
        }
    }

    private func refresh(_ account: MinecraftAccount) {
        errorMessage = nil
        Task {
            do {
                let refreshed = try await model.authEngine.refreshAccount(account, fallbackClientID: model.settings.effectiveMSAClientID)
                try model.accountStore.upsertAccount(refreshed, makeDefaultIfEmpty: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func pickAndUploadSkin(for account: MinecraftAccount) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url, let pngData = try? Data(contentsOf: url) else { return }
        isUploadingSkin = true
        errorMessage = nil
        Task {
            defer { isUploadingSkin = false }
            do {
                try await model.authEngine.uploadSkin(
                    mcAccessToken: account.accessToken,
                    pngData: pngData,
                    variant: isSlimPreview ? "slim" : "classic"
                )
                let updatedProfile = try await model.authEngine.fetchProfile(mcAccessToken: account.accessToken)
                var updated = account
                updated.profile = updatedProfile
                try model.accountStore.upsertAccount(updated, makeDefaultIfEmpty: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func updateCape(for account: MinecraftAccount, capeID: String?) {
        Task {
            do {
                try await model.authEngine.setActiveCape(mcAccessToken: account.accessToken, capeID: capeID)
                var updated = account
                updated.profile?.cape = capeID
                try model.accountStore.upsertAccount(updated, makeDefaultIfEmpty: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
