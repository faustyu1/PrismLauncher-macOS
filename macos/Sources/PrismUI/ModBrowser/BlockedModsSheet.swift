import SwiftUI
import AppKit
import PrismCore

public struct BlockedModsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State public var items: [BlockedModItem]
    @State private var scanDirectory: URL
    @State private var statusText: String = "Download blocked mods in your browser, then click Scan Downloads."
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
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Manual Download Required (CurseForge)")
                        .font(.title3.weight(.semibold))
                    Text("Some CurseForge authors disable third-party downloads. Open their links and save the JARs into Downloads.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open All Links") {
                    for item in items where item.resolvedFileURL == nil {
                        NSWorkspace.shared.open(item.websiteURL)
                    }
                }
                .buttonStyle(.glass)
            }

            List($items) { $item in
                HStack {
                    Image(systemName: item.resolvedFileURL != nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(item.resolvedFileURL != nil ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.callout.weight(.semibold))
                        Text(item.fileName).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if item.resolvedFileURL != nil {
                        Text("Added").font(.caption.weight(.medium)).foregroundStyle(.green)
                    } else {
                        Button("Open Page") {
                            NSWorkspace.shared.open(item.websiteURL)
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack {
                Text(statusText).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Scan Downloads") { scanDownloads() }
                    .buttonStyle(.glass)
                Button(remainingCount == 0 ? "Finish" : "Close") {
                    onResolved()
                    dismiss()
                }
                .buttonStyle(.glassProminent)
            }
        }
        .padding(18)
        .frame(width: 620, height: 420)
    }

    private func scanDownloads() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: scanDirectory, includingPropertiesForKeys: nil) else {
            statusText = "Could not read \(scanDirectory.path). Grant Downloads access in System Settings."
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
        statusText = foundCount > 0 ? "Copied \(foundCount) downloaded file(s) into instance." : "No matching JARs found yet in \(scanDirectory.lastPathComponent)."
    }
}
