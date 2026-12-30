import SwiftUI
import AppKit
import PrismCore

/// Liquid Glass Design System helpers following macOS 26+ HIG with Reduce Transparency / Reduce Motion support.
public struct AdaptiveGlassModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let glass: Glass
    let shape: S

    public init(glass: Glass = .regular, shape: S) {
        self.glass = glass
        self.shape = shape
    }

    public func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        } else {
            content
                .glassEffect(glass, in: shape)
        }
    }
}

public extension View {
    func adaptiveGlass<S: InsettableShape>(_ glass: Glass = .regular, in shape: S) -> some View {
        modifier(AdaptiveGlassModifier(glass: glass, shape: shape))
    }
}

/// Restrained typography label for mod loader metadata (no noisy pills or wrapping).
public struct LoaderBadgePill: View {
    public let loader: ModLoaderType

    public init(loader: ModLoaderType) {
        self.loader = loader
    }

    public var color: Color {
        switch loader {
        case .vanilla: return Color(red: 0.25, green: 0.72, blue: 0.42)
        case .fabric: return Color(red: 0.85, green: 0.64, blue: 0.34)
        case .quilt: return Color(red: 0.62, green: 0.44, blue: 0.88)
        case .forge: return Color(red: 0.36, green: 0.56, blue: 0.92)
        case .neoforge: return Color(red: 0.88, green: 0.42, blue: 0.28)
        case .liteloader: return Color(red: 0.26, green: 0.72, blue: 0.76)
        }
    }

    public var body: some View {
        Text(loader.displayName)
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

public struct InstanceArtworkView: View {
    public let iconKey: String
    public let loader: ModLoaderType
    public let iconsDir: URL
    public var size: CGFloat

    public init(iconKey: String, loader: ModLoaderType, iconsDir: URL, size: CGFloat = 60) {
        self.iconKey = iconKey
        self.loader = loader
        self.iconsDir = iconsDir
        self.size = size
    }

    public var body: some View {
        if let img = IconCatalog.shared.image(forKey: iconKey, iconsDir: iconsDir, loaderFallback: loader) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                    .fill(Color(nsColor: .quaternaryLabelColor))
                Image(systemName: "cube.transparent")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: size, height: size)
        }
    }
}

/// Extracts the crisp 8x8 Minecraft face from a 64x64 or 64x32 skin PNG.
public struct SkinFaceAvatarView: View {
    public let skinData: Data?
    public var size: CGFloat

    public init(skinData: Data?, size: CGFloat = 28) {
        self.skinData = skinData
        self.size = size
    }

    private var faceImage: NSImage? {
        guard let skinData,
              let nsImg = NSImage(data: skinData),
              let cg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let scale = max(1, cg.width / 64)
        let faceRect = CGRect(x: 8 * scale, y: 8 * scale, width: 8 * scale, height: 8 * scale)
        guard faceRect.maxX <= CGFloat(cg.width), faceRect.maxY <= CGFloat(cg.height),
              let cropped = cg.cropping(to: faceRect) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: 8 * scale, height: 8 * scale))
    }

    public var body: some View {
        if let face = faceImage {
            Image(nsImage: face)
                .resizable()
                .interpolation(.none)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: size * 0.85))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

public enum PlaytimeFormatter {
    public static func format(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        if total < 60 { return total == 0 ? "Never played" : "\(total)s" }
        let hours = total / 3600
        let mins = (total % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(mins)m"
        }
        return "\(mins)m"
    }
}
