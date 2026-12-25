import Foundation
import AppKit

/// Fast, cached loader for both user custom icons (`icons/`) and all 32 bundled PrismLauncher built-in instance icons.
public final class IconCatalog: @unchecked Sendable {
    public static let shared = IconCatalog()

    private let cache = NSCache<NSString, NSImage>()
    private let builtinDir: URL?

    public static let builtinAliases: [String: String] = [
        "default": "grass",
        "fabric": "fabricmc",
        "quilt": "quiltmc",
        "neoforge": "neoforged",
        "ender_pearl": "enderpearl",
        "prism": "prismlauncher",
        "anvil": "forge"
    ]

    public static let orderedBuiltinKeys: [String] = [
        "grass", "prismlauncher", "fabricmc", "neoforged", "forge", "quiltmc", "liteloader",
        "modrinth", "ftb_logo", "diamond", "creeper", "squarecreeper", "enderman", "enderpearl",
        "tnt", "netherstar", "flame", "fox", "bee", "chicken", "skeleton", "steve", "herobrine",
        "brick", "dirt", "stone", "planks", "iron", "gold", "gear", "magitech", "meat"
    ]

    private init() {
        cache.countLimit = 256
        self.builtinDir = Self.discoverBuiltinIconsDirectory()
    }

    public func image(forKey rawKey: String, iconsDir: URL, loaderFallback: ModLoaderType? = nil) -> NSImage? {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveKey = key.isEmpty ? "default" : key
        let cacheKey = "\(iconsDir.path)::\(effectiveKey)::\(loaderFallback?.rawValue ?? "")" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        // 1. User custom icon in PrismLauncher's `icons/` folder (including nested `Folder » Name` keys)
        if let custom = loadUserIcon(key: effectiveKey, iconsDir: iconsDir) {
            cache.setObject(custom, forKey: cacheKey)
            return custom
        }

        // 2. Bundled Prism built-in icon (exact key or alias)
        let mappedKey = Self.builtinAliases[effectiveKey.lowercased()] ?? effectiveKey.lowercased()
        if let builtin = loadBuiltinIcon(named: mappedKey) {
            cache.setObject(builtin, forKey: cacheKey)
            return builtin
        }

        // 3. Loader-specific built-in fallback if iconKey was unknown
        if let loaderFallback {
            let loaderIconName: String
            switch loaderFallback {
            case .vanilla: loaderIconName = "grass"
            case .fabric: loaderIconName = "fabricmc"
            case .quilt: loaderIconName = "quiltmc"
            case .forge: loaderIconName = "forge"
            case .neoforge: loaderIconName = "neoforged"
            case .liteloader: loaderIconName = "liteloader"
            }
            if let fallback = loadBuiltinIcon(named: loaderIconName) {
                cache.setObject(fallback, forKey: cacheKey)
                return fallback
            }
        }

        // 4. Final fallback: Prism's classic grass block
        if let grass = loadBuiltinIcon(named: "grass") {
            cache.setObject(grass, forKey: cacheKey)
            return grass
        }
        return nil
    }

    public func allAvailableKeys(iconsDir: URL) -> [(key: String, isCustom: Bool)] {
        var list: [(String, Bool)] = []
        let fm = FileManager.default
        let exts: Set<String> = ["png", "svg", "jpg", "jpeg", "icns", "webp"]

        if let entries = try? fm.contentsOfDirectory(at: iconsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for url in entries where exts.contains(url.pathExtension.lowercased()) {
                list.append((url.deletingPathExtension().lastPathComponent, true))
            }
        }
        list.sort { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }

        let customSet = Set(list.map(\.0))
        for builtin in Self.orderedBuiltinKeys where !customSet.contains(builtin) {
            if loadBuiltinIcon(named: builtin) != nil {
                list.append((builtin, false))
            }
        }
        return list
    }

    private func loadUserIcon(key: String, iconsDir: URL) -> NSImage? {
        let fm = FileManager.default
        let relativeKey = key.replacingOccurrences(of: " » ", with: "/")
        let exts = ["png", "svg", "webp", "jpg", "jpeg", "icns"]

        for ext in exts {
            let url = iconsDir.appendingPathComponent("\(relativeKey).\(ext)")
            if fm.fileExists(atPath: url.path), let img = loadImage(at: url) {
                return img
            }
        }
        let exact = iconsDir.appendingPathComponent(relativeKey)
        if fm.fileExists(atPath: exact.path), let img = loadImage(at: exact) {
            return img
        }
        return nil
    }

    private func loadBuiltinIcon(named name: String) -> NSImage? {
        let fm = FileManager.default
        if let dir = builtinDir {
            for ext in ["png", "svg"] {
                let url = dir.appendingPathComponent("\(name).\(ext)")
                if fm.fileExists(atPath: url.path), let img = loadImage(at: url) {
                    return img
                }
            }
        }
        // Also check repo source paths directly for `swift test` / `swift run` outside `.app` bundle
        for repoDir in Self.repoFallbackIconDirs() {
            for ext in ["png", "svg"] {
                let url = repoDir.appendingPathComponent("\(name).\(ext)")
                if fm.fileExists(atPath: url.path), let img = loadImage(at: url) {
                    return img
                }
            }
        }
        return nil
    }

    private func loadImage(at url: URL) -> NSImage? {
        guard let img = NSImage(contentsOf: url) else { return nil }
        if url.pathExtension.lowercased() == "svg" {
            // Ensure SVG renders crisply at high resolution instead of tiny 24x24 default
            img.size = NSSize(width: 256, height: 256)
        }
        return img
    }

    private static func discoverBuiltinIconsDirectory() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("instance_icons", isDirectory: true))
        }
        if let execURL = Bundle.main.executableURL {
            candidates.append(execURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/instance_icons", isDirectory: true))
        }
        for dir in candidates {
            if fm.fileExists(atPath: dir.path) {
                return dir
            }
        }
        return nil
    }

    private static func repoFallbackIconDirs() -> [URL] {
        var sourceURL = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 {
            sourceURL.deleteLastPathComponent()
            let scalable = sourceURL.appendingPathComponent("launcher/resources/multimc/scalable/instances", isDirectory: true)
            let raster = sourceURL.appendingPathComponent("launcher/resources/multimc/128x128/instances", isDirectory: true)
            if FileManager.default.fileExists(atPath: scalable.path) {
                return [scalable, raster]
            }
        }
        return []
    }
}
