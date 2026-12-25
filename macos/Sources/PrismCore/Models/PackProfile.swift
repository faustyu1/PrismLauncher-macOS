import Foundation

public enum ModLoaderType: String, CaseIterable, Codable, Sendable, Identifiable {
    case vanilla
    case fabric
    case quilt
    case forge
    case neoforge
    case liteloader

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vanilla: return "Vanilla"
        case .fabric: return "Fabric"
        case .quilt: return "Quilt"
        case .forge: return "Forge"
        case .neoforge: return "NeoForge"
        case .liteloader: return "LiteLoader"
        }
    }

    public var metaUID: String? {
        switch self {
        case .vanilla: return nil
        case .fabric: return "net.fabricmc.fabric-loader"
        case .quilt: return "org.quiltmc.quilt-loader"
        case .forge: return "net.minecraftforge"
        case .neoforge: return "net.neoforged"
        case .liteloader: return "com.mumfrey.liteloader"
        }
    }

    public var modrinthSlug: String? {
        switch self {
        case .vanilla: return nil
        case .fabric: return "fabric"
        case .quilt: return "quilt"
        case .forge: return "forge"
        case .neoforge: return "neoforge"
        case .liteloader: return "liteloader"
        }
    }

    public var curseForgeModLoaderID: Int? {
        switch self {
        case .vanilla: return nil
        case .forge: return 1
        case .fabric: return 4
        case .quilt: return 5
        case .neoforge: return 6
        case .liteloader: return 3
        }
    }

    public static func from(metaUID: String) -> ModLoaderType? {
        switch metaUID {
        case "net.fabricmc.fabric-loader": return .fabric
        case "org.quiltmc.quilt-loader": return .quilt
        case "net.minecraftforge": return .forge
        case "net.neoforged": return .neoforge
        case "com.mumfrey.liteloader": return .liteloader
        default: return nil
        }
    }
}

public struct MetaRequirement: Codable, Sendable, Equatable, Hashable {
    public var uid: String
    public var equals: String?
    public var suggests: String?

    public init(uid: String, equals: String? = nil, suggests: String? = nil) {
        self.uid = uid
        self.equals = equals
        self.suggests = suggests
    }
}

public struct PackComponent: Codable, Sendable, Equatable, Identifiable {
    public var uid: String
    public var version: String?
    public var dependencyOnly: Bool?
    public var important: Bool?
    public var disabled: Bool?
    public var cachedName: String?
    public var cachedVersion: String?
    public var cachedRequires: [MetaRequirement]?
    public var cachedConflicts: [MetaRequirement]?
    public var cachedVolatile: Bool?

    public var id: String { uid }

    public var effectiveVersion: String {
        version ?? cachedVersion ?? ""
    }

    public var displayName: String {
        if let cachedName, !cachedName.isEmpty { return cachedName }
        switch uid {
        case "net.minecraft": return "Minecraft"
        case "org.lwjgl3": return "LWJGL 3"
        case "org.lwjgl": return "LWJGL 2"
        case "net.fabricmc.fabric-loader": return "Fabric Loader"
        case "net.fabricmc.intermediary": return "Intermediary Mappings"
        case "org.quiltmc.quilt-loader": return "Quilt Loader"
        case "org.quiltmc.hashed": return "Hashed Mojmap"
        case "net.minecraftforge": return "Forge"
        case "net.neoforged": return "NeoForge"
        case "com.mumfrey.liteloader": return "LiteLoader"
        default: return uid
        }
    }

    public var isEnabled: Bool {
        get { !(disabled ?? false) }
        set { disabled = newValue ? nil : true }
    }

    public init(
        uid: String,
        version: String? = nil,
        dependencyOnly: Bool? = nil,
        important: Bool? = nil,
        disabled: Bool? = nil,
        cachedName: String? = nil,
        cachedVersion: String? = nil,
        cachedRequires: [MetaRequirement]? = nil,
        cachedConflicts: [MetaRequirement]? = nil,
        cachedVolatile: Bool? = nil
    ) {
        self.uid = uid
        self.version = version
        self.dependencyOnly = dependencyOnly
        self.important = important
        self.disabled = disabled
        self.cachedName = cachedName
        self.cachedVersion = cachedVersion
        self.cachedRequires = cachedRequires
        self.cachedConflicts = cachedConflicts
        self.cachedVolatile = cachedVolatile
    }
}

public struct PackProfile: Codable, Sendable, Equatable {
    public var formatVersion: Int
    public var components: [PackComponent]

    public init(formatVersion: Int = 1, components: [PackComponent] = []) {
        self.formatVersion = formatVersion
        self.components = components
    }

    public static func load(from url: URL) throws -> PackProfile {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(PackProfile.self, from: data)
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }

    public var minecraftVersion: String {
        component(uid: "net.minecraft")?.effectiveVersion ?? ""
    }

    public var primaryModLoader: ModLoaderType {
        for component in components where component.isEnabled {
            if let loader = ModLoaderType.from(metaUID: component.uid) {
                return loader
            }
        }
        return .vanilla
    }

    public var supportedModLoaders: Set<ModLoaderType> {
        var result: Set<ModLoaderType> = []
        for component in components where component.isEnabled {
            if let loader = ModLoaderType.from(metaUID: component.uid) {
                result.insert(loader)
                if loader == .quilt { result.insert(.fabric) }
                if loader == .neoforge { result.insert(.forge) }
            }
        }
        return result
    }

    public func component(uid: String) -> PackComponent? {
        components.first { $0.uid == uid }
    }

    public mutating func setComponentVersion(uid: String, version: String, name: String? = nil, important: Bool = false) {
        if let idx = components.firstIndex(where: { $0.uid == uid }) {
            components[idx].version = version
            components[idx].cachedVersion = version
            if let name { components[idx].cachedName = name }
            if important { components[idx].important = true }
        } else {
            components.append(PackComponent(
                uid: uid,
                version: version,
                important: important ? true : nil,
                cachedName: name,
                cachedVersion: version
            ))
        }
    }

    public mutating func removeComponent(uid: String) {
        components.removeAll { $0.uid == uid }
    }
}
