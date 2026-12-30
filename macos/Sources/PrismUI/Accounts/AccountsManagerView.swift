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
    @State private var isUpdatingCape: Bool = false
    @State private var isRefreshingAccount: Bool = false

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
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.profileName)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(account.type.rawValue)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if account.isDefault {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .help("Default account")
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .tag(account.id)
                    .contextMenu {
                        Button("Set as Default") { try? model.accountStore.setDefaultAccount(id: account.id) }
                        if account.type == .msa {
                            Button("Refresh Session") { refresh(account) }
                        }
                        if !account.profileUUID.isEmpty {
                            Button("Copy UUID") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(account.profileUUID, forType: .string)
                            }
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
                                Text("Microsoft Code").font(.caption).foregroundStyle(.secondary)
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

                HStack(spacing: 8) {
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
                    .fixedSize()
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
            .frame(minWidth: 310, idealWidth: 340)

            // Right: 3D Skin & Cape Preview
            VStack(spacing: 12) {
                if let acc = selectedAccount {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(acc.profileName).font(.title3.weight(.semibold))
                            Text(acc.type == .msa ? "Microsoft Account" : "Offline Account")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .help(acc.profileUUID.isEmpty ? "Offline profile" : "UUID: \(acc.profileUUID)")
                        }
                        Spacer()
                        if !acc.isDefault {
                            Button("Set Default") { try? model.accountStore.setDefaultAccount(id: acc.id) }
                                .buttonStyle(.glass)
                        }
                        if acc.type == .msa {
                            Button {
                                refresh(acc)
                            } label: {
                                if isRefreshingAccount {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Refresh")
                                }
                            }
                            .buttonStyle(.glass)
                            .disabled(isRefreshingAccount)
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
                            Color(nsColor: .controlBackgroundColor).opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )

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
                                    .buttonStyle(.glass)
                                    .fixedSize()
                                    .disabled(isUploadingSkin)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .adaptiveGlass(.regular, in: Capsule())
                        }
                        .padding(.bottom, 14)
                    }

                    if let capes = acc.profile?.capes, !capes.isEmpty, acc.type == .msa {
                        HStack(spacing: 8) {
                            Text("Cape")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Picker("Cape", selection: Binding(
                                get: { acc.profile?.cape ?? "" },
                                set: { newCape in
                                    let currentCape = acc.profile?.cape ?? ""
                                    guard newCape != currentCape else { return }
                                    updateCape(for: acc, capeID: newCape.isEmpty ? nil : newCape)
                                }
                            )) {
                                Text("None").tag("")
                                ForEach(capes) { cape in
                                    Text(cape.alias).tag(cape.id)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                            .disabled(isUpdatingCape)

                            if isUpdatingCape {
                                ProgressView().controlSize(.small)
                            }
                            Spacer()
                        }
                    }
                } else {
                    ContentUnavailableView(
                        "No Account Selected",
                        systemImage: "person.crop.circle",
                        description: Text("Add a Microsoft or offline account to launch Minecraft and customize skins.")
                    )
                }
            }
            .padding(16)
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
        authStatus = "Requesting code…"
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
        isRefreshingAccount = true
        Task {
            defer { isRefreshingAccount = false }
            do {
                let refreshed = try await model.authEngine.refreshAccount(account, fallbackClientID: model.settings.effectiveMSAClientID)
                try model.accountStore.upsertAccount(refreshed, makeDefaultIfEmpty: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func ensureFreshAccount(_ account: MinecraftAccount, forceRefresh: Bool = false) async throws -> MinecraftAccount {
        guard account.type == .msa else { return account }
        let needsRefresh = forceRefresh
            || account.ygg?.isExpired == true
            || account.accessToken.isEmpty
            || account.accessToken == "0"
        guard needsRefresh else { return account }
        let refreshed = try await model.authEngine.refreshAccount(
            account,
            fallbackClientID: model.settings.effectiveMSAClientID
        )
        try model.accountStore.upsertAccount(refreshed, makeDefaultIfEmpty: false)
        return refreshed
    }

    private func withFreshMinecraftToken<T>(
        for account: MinecraftAccount,
        operation: (MinecraftAccount) async throws -> T
    ) async throws -> (MinecraftAccount, T) {
        let current = try await ensureFreshAccount(account, forceRefresh: false)
        do {
            let result = try await operation(current)
            return (current, result)
        } catch AuthEngineError.httpError(401, _) where account.type == .msa {
            let refreshed = try await ensureFreshAccount(current, forceRefresh: true)
            let result = try await operation(refreshed)
            return (refreshed, result)
        }
    }

    private func pickAndUploadSkin(for account: MinecraftAccount) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url, let pngData = try? Data(contentsOf: url) else { return }
        isUploadingSkin = true
        errorMessage = nil
        let variant = isSlimPreview ? "slim" : "classic"
        Task {
            defer { isUploadingSkin = false }
            do {
                let (freshAccount, updatedProfile) = try await withFreshMinecraftToken(for: account) { acc in
                    try await model.authEngine.uploadSkin(
                        mcAccessToken: acc.accessToken,
                        pngData: pngData,
                        variant: variant
                    )
                    return try await model.authEngine.fetchProfile(mcAccessToken: acc.accessToken)
                }
                var updated = freshAccount
                updated.profile = updatedProfile
                try model.accountStore.upsertAccount(updated, makeDefaultIfEmpty: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func updateCape(for account: MinecraftAccount, capeID: String?) {
        errorMessage = nil
        isUpdatingCape = true
        Task {
            defer { isUpdatingCape = false }
            do {
                let (freshAccount, _) = try await withFreshMinecraftToken(for: account) { acc in
                    try await model.authEngine.setActiveCape(mcAccessToken: acc.accessToken, capeID: capeID)
                }
                var updated = freshAccount
                updated.profile?.cape = capeID
                try model.accountStore.upsertAccount(updated, makeDefaultIfEmpty: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
