import Foundation

public struct MetaIndex: Codable, Sendable {
    public struct PackageEntry: Codable, Sendable, Identifiable {
        public let uid: String
        public let name: String?
        public let sha256: String?
        public var id: String { uid }
    }
    public let formatVersion: Int
    public let packages: [PackageEntry]
}

public struct MetaVersionList: Codable, Sendable {
    public struct VersionEntry: Codable, Sendable, Identifiable, Hashable {
        public let version: String
        public let type: String?
        public let releaseTime: String?
        public let recommended: Bool?
        public let sha256: String?
        public let requires: [MetaRequirement]?
        public let conflicts: [MetaRequirement]?

        public var id: String { version }

        public var isRelease: Bool {
            type == "release" || type == nil
        }

        public var isSnapshot: Bool {
            type == "snapshot"
        }

        public var isRecommended: Bool {
            recommended ?? false
        }

        public init(
            version: String,
            type: String? = "release",
            releaseTime: String? = nil,
            recommended: Bool? = nil,
            sha256: String? = nil,
            requires: [MetaRequirement]? = nil,
            conflicts: [MetaRequirement]? = nil
        ) {
            self.version = version
            self.type = type
            self.releaseTime = releaseTime
            self.recommended = recommended
            self.sha256 = sha256
            self.requires = requires
            self.conflicts = conflicts
        }
    }

    public let formatVersion: Int
    public let uid: String
    public let name: String?
    public let versions: [VersionEntry]
}

public struct MetaRule: Codable, Sendable, Equatable {
    public struct OSFilter: Codable, Sendable, Equatable {
        public let name: String?
        public let version: String?

        public init(name: String? = nil, version: String? = nil) {
            self.name = name
            self.version = version
        }
    }

    public let action: String
    public let os: OSFilter?

    public init(action: String, os: OSFilter? = nil) {
        self.action = action
        self.os = os
    }

    public static func evaluate(_ rules: [MetaRule]?, in context: RuntimeContext) -> Bool {
        guard let rules, !rules.isEmpty else { return true }
        var allowed = false
        for rule in rules {
            if let osName = rule.os?.name, !context.classifierMatches(osName) {
                continue
            }
            if rule.action == "allow" {
                allowed = true
            } else if rule.action == "disallow" {
                allowed = false
            }
        }
        return allowed
    }
}

public struct MojangArtifact: Codable, Sendable, Equatable {
    public let url: String
    public let sha1: String?
    public let size: Int64?
    public let path: String?

    public init(url: String, sha1: String? = nil, size: Int64? = nil, path: String? = nil) {
        self.url = url
        self.sha1 = sha1
        self.size = size
        self.path = path
    }
}

public struct MojangLibraryDownloads: Codable, Sendable, Equatable {
    public let artifact: MojangArtifact?
    public let classifiers: [String: MojangArtifact]?
}

public struct AssetIndexInfo: Codable, Sendable, Equatable {
    public let id: String
    public let url: String
    public let sha1: String?
    public let size: Int64?
    public let totalSize: Int64?
}

public struct ExtractRules: Codable, Sendable, Equatable {
    public let exclude: [String]?
}

public struct MetaLibrary: Codable, Sendable, Equatable {
    public let name: String
    public let url: String?
    public let downloads: MojangLibraryDownloads?
    public let natives: [String: String]?
    public let rules: [MetaRule]?
    public let extract: ExtractRules?
    public let mmcHint: String?
    public let mmcAbsoluteUrl: String?
    public let mmcFilename: String?

    enum CodingKeys: String, CodingKey {
        case name, url, downloads, natives, rules, extract
        case mmcHint = "MMC-hint"
        case mmcAbsoluteUrl = "MMC-absoluteUrl"
        case mmcFilename = "MMC-filename"
    }

    public func isActive(in context: RuntimeContext) -> Bool {
        MetaRule.evaluate(rules, in: context)
    }

    public func nativeClassifier(in context: RuntimeContext) -> String? {
        guard let natives else { return nil }
        if let exact = natives[context.classifier] {
            return exact.replacingOccurrences(of: "${arch}", with: "64")
        }
        if context.isLegacyArch, let fallback = natives[context.system] {
            return fallback.replacingOccurrences(of: "${arch}", with: "64")
        }
        return nil
    }

    public func resolvedArtifactDownload() -> (relativePath: String, url: URL, sha1: String?, size: Int64?)? {
        if let artifact = downloads?.artifact, let parsedURL = URL(string: artifact.url), !artifact.url.isEmpty {
            let relPath: String
            if let p = artifact.path, !p.isEmpty {
                relPath = p
            } else if let spec = GradleSpecifier(raw: name) {
                relPath = spec.relativePath
            } else {
                return nil
            }
            return (relPath, parsedURL, artifact.sha1, artifact.size)
        }
        if let abs = mmcAbsoluteUrl, let parsedURL = URL(string: abs), let spec = GradleSpecifier(raw: name) {
            return (spec.relativePath, parsedURL, nil, nil)
        }
        if let spec = GradleSpecifier(raw: name) {
            let base = (url?.isEmpty == false ? url! : "https://libraries.minecraft.net/")
            let normalizedBase = base.hasSuffix("/") ? base : base + "/"
            if let parsedURL = URL(string: normalizedBase + spec.relativePath) {
                return (spec.relativePath, parsedURL, nil, nil)
            }
        }
        return nil
    }

    public func resolvedNativeDownload(in context: RuntimeContext) -> (relativePath: String, url: URL, sha1: String?, size: Int64?)? {
        guard let classifier = nativeClassifier(in: context) else { return nil }
        if let nativeArtifact = downloads?.classifiers?[classifier],
           let parsedURL = URL(string: nativeArtifact.url),
           !nativeArtifact.url.isEmpty {
            let relPath: String
            if let p = nativeArtifact.path, !p.isEmpty {
                relPath = p
            } else if let spec = GradleSpecifier(raw: name) {
                relPath = spec.relativePath(withClassifier: classifier)
            } else {
                return nil
            }
            return (relPath, parsedURL, nativeArtifact.sha1, nativeArtifact.size)
        }
        if let spec = GradleSpecifier(raw: name) {
            let relPath = spec.relativePath(withClassifier: classifier)
            let base = (url?.isEmpty == false ? url! : "https://libraries.minecraft.net/")
            let normalizedBase = base.hasSuffix("/") ? base : base + "/"
            if let parsedURL = URL(string: normalizedBase + relPath) {
                return (relPath, parsedURL, nil, nil)
            }
        }
        return nil
    }
}

public struct MetaVersionFile: Codable, Sendable {
    public let formatVersion: Int?
    public let uid: String?
    public let name: String?
    public let version: String?
    public let type: String?
    public let order: Int?
    public let mainClass: String?
    public let appletClass: String?
    public let minecraftArguments: String?
    public let mainJar: MetaLibrary?
    public let libraries: [MetaLibrary]?
    public let plusLibraries: [MetaLibrary]?
    public let mavenFiles: [MetaLibrary]?
    public let assetIndex: AssetIndexInfo?
    public let assets: String?
    public let plusTraits: [String]?
    public let plusTweakers: [String]?
    public let plusJvmArgs: [String]?
    public let compatibleJavaMajors: [Int]?
    public let requires: [MetaRequirement]?
    public let conflicts: [MetaRequirement]?

    enum CodingKeys: String, CodingKey {
        case formatVersion, uid, name, version, type, order, mainClass, appletClass
        case minecraftArguments, mainJar, libraries, mavenFiles, assetIndex, assets
        case compatibleJavaMajors, requires, conflicts
        case plusLibraries = "+libraries"
        case plusTraits = "+traits"
        case plusTweakers = "+tweakers"
        case plusJvmArgs = "+jvmArgs"
    }

    public var allLibraries: [MetaLibrary] {
        (libraries ?? []) + (plusLibraries ?? [])
    }
}

public struct ResolvedLibraryEntry: Sendable, Equatable {
    public let specifier: String
    public let relativePath: String
    public let url: URL
    public let sha1: String?
    public let size: Int64?
    public let isNative: Bool
    public let extractExcludes: [String]
}

public struct ResolvedLaunchProfile: Sendable {
    public var mainClass: String = ""
    public var appletClass: String?
    public var minecraftVersion: String = ""
    public var minecraftArguments: String = ""
    public var assetIndex: AssetIndexInfo?
    public var assetsID: String?
    public var mainJar: ResolvedLibraryEntry?
    public var libraries: [ResolvedLibraryEntry] = []
    public var natives: [ResolvedLibraryEntry] = []
    public var traits: Set<String> = []
    public var tweakers: [String] = []
    public var jvmArgs: [String] = []
    public var compatibleJavaMajors: [Int] = []
    public var resolvedComponents: [MetaVersionFile] = []

    public init() {}

    public var isLegacy: Bool {
        traits.contains("legacyLaunch") || traits.contains("alphaLaunch")
    }
}
