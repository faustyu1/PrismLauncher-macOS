import SwiftUI
import AppKit
import PrismCore

/// Liquid Glass Design System helpers following macOS 26+ HIG with full Reduce Transparency / Reduce Motion adaptation.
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
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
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

public struct LoaderBadgePill: View {
    public let loader: ModLoaderType

    public init(loader: ModLoaderType) {
        self.loader = loader
    }

    public var color: Color {
        switch loader {
        case .vanilla: return Color(red: 0.25, green: 0.78, blue: 0.42)
        case .fabric: return Color(red: 0.89, green: 0.66, blue: 0.34)
        case .quilt: return Color(red: 0.65, green: 0.42, blue: 0.92)
        case .forge: return Color(red: 0.33, green: 0.56, blue: 0.96)
        case .neoforge: return Color(red: 0.92, green: 0.38, blue: 0.25)
        case .liteloader: return Color(red: 0.22, green: 0.76, blue: 0.78)
        }
    }

    public var iconName: String {
        switch loader {
        case .vanilla: return "cube.fill"
        case .fabric: return "scroll.fill"
        case .quilt: return "square.grid.2x2.fill"
        case .forge: return "hammer.fill"
        case .neoforge: return "flame.fill"
        case .liteloader: return "feather"
        }
    }

    public var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(loader.displayName)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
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
        Group {
            if let img = IconCatalog.shared.image(forKey: iconKey, iconsDir: iconsDir, loaderFallback: loader) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .fill(LinearGradient(
                            colors: [LoaderBadgePill(loader: loader).color, LoaderBadgePill(loader: loader).color.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                    Image(systemName: "cube.transparent.fill")
                        .font(.system(size: size * 0.44, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 6, y: 3)
    }
}

/// Extracts the crisp 8x8 Minecraft face (+ hat overlay) from a 64x64 or 64x32 skin PNG.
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
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                )
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: size * 0.85))
                .foregroundStyle(Color.accentColor)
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
