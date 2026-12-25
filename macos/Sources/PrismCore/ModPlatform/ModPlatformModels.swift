import Foundation

public enum ModPlatformProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case modrinth = "Modrinth"
    case curseForge = "CurseForge"

    public var id: String { rawValue }
}

public enum ResourceKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case mod
    case resourcePack
    case shaderPack
    case dataPack
    case modpack

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mod: return "Mods"
        case .resourcePack: return "Resource Packs"
        case .shaderPack: return "Shader Packs"
        case .dataPack: return "Data Packs"
        case .modpack: return "Modpacks"
        }
    }

    public var modrinthProjectType: String {
        switch self {
        case .mod: return "mod"
        case .resourcePack: return "resourcepack"
        case .shaderPack: return "shader"
        case .dataPack: return "datapack"
        case .modpack: return "modpack"
        }
    }

    public var curseForgeClassID: Int {
        switch self {
        case .mod: return 6
        case .resourcePack: return 12
        case .shaderPack: return 6552
        case .dataPack: return 6945
        case .modpack: return 4471
        }
    }

    public func targetDirectory(in instance: MinecraftInstance) -> URL {
        switch self {
        case .mod: return instance.modsDir
        case .resourcePack: return instance.resourcePacksDir
        case .shaderPack: return instance.shaderPacksDir
        case .dataPack: return instance.dataPacksDir
        case .modpack: return instance.gameRoot
        }
    }
}

public struct RemoteProject: Identifiable, Sendable, Hashable {
    public let id: String
    public let provider: ModPlatformProvider
    public let kind: ResourceKind
    public let slug: String
    public let title: String
    public let description: String
    public let bodyMarkdown: String?
    public let author: String
    public let downloads: Int
    public let iconURL: URL?
    public let websiteURL: URL?
    public let categories: [String]
    public let galleryURLs: [URL]
    public let bodyIsHTML: Bool

    public init(
        id: String,
        provider: ModPlatformProvider,
        kind: ResourceKind,
        slug: String,
        title: String,
        description: String,
        bodyMarkdown: String? = nil,
        author: String = "",
        downloads: Int = 0,
        iconURL: URL? = nil,
        websiteURL: URL? = nil,
        categories: [String] = [],
        galleryURLs: [URL] = [],
        bodyIsHTML: Bool = false
    ) {
        self.id = id
        self.provider = provider
        self.kind = kind
        self.slug = slug
        self.title = title
        self.description = description
        self.bodyMarkdown = bodyMarkdown
        self.author = author
        self.downloads = downloads
        self.iconURL = iconURL
        self.websiteURL = websiteURL
        self.categories = categories
        self.galleryURLs = galleryURLs
        self.bodyIsHTML = bodyIsHTML
    }
}

public struct RemoteDependency: Sendable, Hashable {
    public let projectID: String
    public let versionID: String?
    public let required: Bool

    public init(projectID: String, versionID: String? = nil, required: Bool = true) {
        self.projectID = projectID
        self.versionID = versionID
        self.required = required
    }
}

public struct RemoteProjectVersion: Identifiable, Sendable, Hashable {
    public let id: String
    public let projectID: String
    public let provider: ModPlatformProvider
    public let name: String
    public let versionNumber: String
    public let releaseType: String
    public let datePublished: String
    public let gameVersions: [String]
    public let loaders: [String]
    public let fileName: String
    public let downloadURL: URL?
    public let sha512: String?
    public let sha1: String?
    public let fileSize: Int64
    public let dependencies: [RemoteDependency]
    public let websiteFallbackURL: URL?

    public init(
        id: String,
        projectID: String,
        provider: ModPlatformProvider,
        name: String,
        versionNumber: String,
        releaseType: String = "release",
        datePublished: String = "",
        gameVersions: [String] = [],
        loaders: [String] = [],
        fileName: String,
        downloadURL: URL?,
        sha512: String? = nil,
        sha1: String? = nil,
        fileSize: Int64 = 0,
        dependencies: [RemoteDependency] = [],
        websiteFallbackURL: URL? = nil
    ) {
        self.id = id
        self.projectID = projectID
        self.provider = provider
        self.name = name
        self.versionNumber = versionNumber
        self.releaseType = releaseType
        self.datePublished = datePublished
        self.gameVersions = gameVersions
        self.loaders = loaders
        self.fileName = fileName
        self.downloadURL = downloadURL
        self.sha512 = sha512
        self.sha1 = sha1
        self.fileSize = fileSize
        self.dependencies = dependencies
        self.websiteFallbackURL = websiteFallbackURL
    }
}

public struct BlockedModItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let fileName: String
    public let websiteURL: URL
    public let destinationDir: URL
    public var resolvedFileURL: URL?

    public init(id: String, name: String, fileName: String, websiteURL: URL, destinationDir: URL, resolvedFileURL: URL? = nil) {
        self.id = id
        self.name = name
        self.fileName = fileName
        self.websiteURL = websiteURL
        self.destinationDir = destinationDir
        self.resolvedFileURL = resolvedFileURL
    }
}

public struct ModUpdateCandidate: Identifiable, Sendable, Hashable {
    public var id: String { localResource.id }
    public let localResource: LocalResourceItem
    public let latestVersion: RemoteProjectVersion

    public init(localResource: LocalResourceItem, latestVersion: RemoteProjectVersion) {
        self.localResource = localResource
        self.latestVersion = latestVersion
    }
}

public struct LocalResourceItem: Identifiable, Sendable, Hashable {
    public var id: String { fileURL.path }
    public let fileURL: URL
    public let fileName: String
    public let displayName: String
    public let version: String
    public let authors: String
    public let description: String
    public let modID: String?
    public let kind: ResourceKind
    public let isEnabled: Bool
    public let fileSize: Int64
    public let modifiedDate: Date?
    public let provider: ModPlatformProvider?
    public let remoteProjectID: String?
    public let remoteVersionID: String?

    public init(
        fileURL: URL,
        fileName: String,
        displayName: String,
        version: String = "",
        authors: String = "",
        description: String = "",
        modID: String? = nil,
        kind: ResourceKind,
        isEnabled: Bool,
        fileSize: Int64 = 0,
        modifiedDate: Date? = nil,
        provider: ModPlatformProvider? = nil,
        remoteProjectID: String? = nil,
        remoteVersionID: String? = nil
    ) {
        self.fileURL = fileURL
        self.fileName = fileName
        self.displayName = displayName
        self.version = version
        self.authors = authors
        self.description = description
        self.modID = modID
        self.kind = kind
        self.isEnabled = isEnabled
        self.fileSize = fileSize
        self.modifiedDate = modifiedDate
        self.provider = provider
        self.remoteProjectID = remoteProjectID
        self.remoteVersionID = remoteVersionID
    }
}
