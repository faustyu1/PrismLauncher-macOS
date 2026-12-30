import SwiftUI
import AppKit
import PrismCore

public struct ConsoleLogView: View {
    @Bindable public var model: PrismAppModel
    public let instanceID: String

    @State private var selectedLevels: Set<LogLevel> = Set(LogLevel.allCases)
    @State private var searchText: String = ""
    @State private var autoScroll: Bool = true
    @State private var isUploading: Bool = false
    @State private var uploadedURL: URL?
    @State private var uploadError: String?

    public init(model: PrismAppModel, instanceID: String) {
        self.model = model
        self.instanceID = instanceID
    }

    private var session: InstanceRunSession {
        model.launchCoordinator.session(for: instanceID)
    }

    private var instance: MinecraftInstance? {
        model.instanceStore.instance(id: instanceID)
    }

    private var filteredLogs: [LogEntry] {
        session.logs.filter { entry in
            guard selectedLevels.contains(entry.level) else { return false }
            if searchText.isEmpty { return true }
            return entry.message.localizedCaseInsensitiveContains(searchText)
                || (entry.thread?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()
            logStreamArea
            Divider()
            bottomStatusBar
        }
        .navigationTitle(instance?.name ?? instanceID)
        .navigationSubtitle("Console")
    }

    private var topControlBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach([LogLevel.info, .warning, .error, .fatal, .launcher], id: \.self) { level in
                    let active = selectedLevels.contains(level)
                    Button {
                        if active {
                            selectedLevels.remove(level)
                        } else {
                            selectedLevels.insert(level)
                        }
                    } label: {
                        Text(level.rawValue)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(active ? filterTint(for: level).opacity(0.18) : Color.clear, in: Capsule())
                            .foregroundStyle(active ? filterTint(for: level) : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            TextField("Filter logs…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)

            Toggle("Auto-scroll", isOn: $autoScroll)
                .toggleStyle(.checkbox)
                .font(.caption)
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var logStreamArea: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(filteredLogs) { entry in
                        Text(entry.formattedLine)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(color(for: entry.level))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(entry.id)
                    }
                }
                .padding(14)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: session.logs.count) { _, _ in
                if autoScroll, let last = filteredLogs.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private var bottomStatusBar: some View {
        HStack(spacing: 10) {
            Text("\(filteredLogs.count) lines")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            if let uploadedURL {
                Link(uploadedURL.absoluteString, destination: uploadedURL)
                    .font(.caption)
            } else if let uploadError {
                Text(uploadError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }

            Spacer()

            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(session.fullLogText, forType: .string)
            }
            .buttonStyle(.glass)

            Button {
                uploadLogs()
            } label: {
                if isUploading {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Upload to mclo.gs", systemImage: "icloud.and.arrow.up")
                }
            }
            .buttonStyle(.glass)
            .disabled(session.logs.isEmpty || isUploading)

            Button("Clear") {
                session.clearLogs()
            }
            .buttonStyle(.glass)

            if session.isBusy {
                Button(role: .destructive) {
                    model.kill(instanceID: instanceID)
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
            } else if let inst = instance {
                Button {
                    model.launch(instance: inst)
                } label: {
                    Label("Launch", systemImage: "play.fill")
                }
                .buttonStyle(.glassProminent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func filterTint(for level: LogLevel) -> Color {
        switch level {
        case .warning: return .orange
        case .error, .fatal: return .red
        default: return .primary
        }
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .launcher: return .accentColor
        case .trace, .debug: return .secondary
        case .info, .message: return .primary
        case .warning: return .orange
        case .error: return .red
        case .fatal: return Color(red: 0.9, green: 0.15, blue: 0.2)
        }
    }

    private func uploadLogs() {
        isUploading = true
        uploadError = nil
        uploadedURL = nil
        let text = session.fullLogText
        let authSession = session.lastSession
        Task {
            defer { isUploading = false }
            do {
                let url = try await PasteUploader.uploadToMcLogs(content: text, session: authSession)
                uploadedURL = url
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            } catch {
                uploadError = error.localizedDescription
            }
        }
    }
}
