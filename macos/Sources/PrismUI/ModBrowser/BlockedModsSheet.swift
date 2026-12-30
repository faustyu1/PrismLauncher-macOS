import SwiftUI
import AppKit
import PrismCore

public struct BlockedModsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State public var items: [BlockedModItem]
    @State private var scanDirectory: URL
    @State private var statusText: String = ""
    public var onResolved: () -> Void

    public init(items: [BlockedModItem], onResolved: @escaping () -> Void = {}) {
        self._items = State(initialValue: items)
        self._scanDirectory = State(initialValue: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads"))
        self.onResolved = onResolved
    }

    private var remainingCount: Int {
        items.filter { $0.resolvedFileURL == nil }.count
    }

    public var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Manual Downloads Required")
                        .font(.title3.weight(.semibold))
                    Text("Open each page in your browser, save the files to Downloads, then scan.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open All Links") {
                    for item in items where item.resolvedFileURL == nil {
                        NSWorkspace.shared.open(item.websiteURL)
                    }
                }
                .buttonStyle(.glass)
                .fixedSize()
            }

            List($items) { $item in
                HStack(spacing: 10) {
                    Image(systemName: item.resolvedFileURL != nil ? "checkmark.circle.fill" : "arrow.down.circle")
                        .foregroundStyle(item.resolvedFileURL != nil ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(.callout.weight(.medium))
                        Text(item.fileName).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if item.resolvedFileURL != nil {
                        Text("Added").font(.caption).foregroundStyle(.green)
                    } else {
                        Button("Open Page") {
                            NSWorkspace.shared.open(item.websiteURL)
                        }
                        .buttonStyle(.glass)
                    }
                }
                .padding(.vertical, 2)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                if !statusText.isEmpty {
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if remainingCount > 0 {
                    Button("Close") {
                        onResolved()
                        dismiss()
                    }
                    .buttonStyle(.glass)
                    Button("Scan Downloads") { scanDownloads() }
                        .buttonStyle(.glassProminent)
                } else {
                    Button("Done") {
                        onResolved()
                        dismiss()
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(18)
        .frame(width: 620, height: 420)
    }

    private func scanDownloads() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: scanDirectory, includingPropertiesForKeys: nil) else {
            statusText = "Could not read Downloads. Grant folder access in System Settings."
            return
        }
        var foundCount = 0
        for idx in items.indices where items[idx].resolvedFileURL == nil {
            let expected = items[idx].fileName
            if let match = files.first(where: { $0.lastPathComponent == expected }) {
                try? fm.createDirectory(at: items[idx].destinationDir, withIntermediateDirectories: true)
                let dest = items[idx].destinationDir.appendingPathComponent(expected)
                try? fm.removeItem(at: dest)
                if (try? fm.copyItem(at: match, to: dest)) != nil {
                    items[idx].resolvedFileURL = dest
                    foundCount += 1
                }
            }
        }
        statusText = foundCount > 0 ? "Added \(foundCount) file(s)." : "No matching files found in Downloads."
    }
}
