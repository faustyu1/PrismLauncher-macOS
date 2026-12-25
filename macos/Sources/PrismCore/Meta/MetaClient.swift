import Foundation

public enum MetaClientError: Error, LocalizedError, Sendable {
    case invalidURL(String)
    case httpError(Int, URL)
    case missingVersion(uid: String, version: String)
    case unresolvedMainClass

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let s): return "Invalid metadata URL: \(s)"
        case .httpError(let code, let url): return "Metadata server returned HTTP \(code) for \(url.absoluteString)"
        case .missingVersion(let uid, let ver): return "Could not resolve version \(ver) for component \(uid)"
        case .unresolvedMainClass: return "Resolved launch profile is missing a mainClass."
        }
    }
}

public actor MetaClient {
    public let paths: PrismPaths
    public let baseURL: URL
    private let session: URLSession
    private var versionListCache: [String: MetaVersionList] = [:]
    private var versionFileCache: [String: MetaVersionFile] = [:]

    public init(
        paths: PrismPaths,
        baseURL: URL = PrismBuildInfo.metaBaseURL,
        session: URLSession = .shared
    ) {
        self.paths = paths
        self.baseURL = baseURL
        self.session = session
    }

    public func fetchVersionList(uid: String, forceRefresh: Bool = false) async throws -> MetaVersionList {
        if !forceRefresh, let cached = versionListCache[uid] {
            return cached
        }
        let localFile = paths.metaDir.appendingPathComponent(uid, isDirectory: true).appendingPathComponent("index.json")
        if !forceRefresh, let data = try? Data(contentsOf: localFile),
           let decoded = try? JSONDecoder().decode(MetaVersionList.self, from: data) {
            versionListCache[uid] = decoded
            return decoded
        }

        let url = baseURL.appendingPathComponent(uid).appendingPathComponent("index.json")
        do {
            let data = try await downloadData(from: url)
            let decoded = try JSONDecoder().decode(MetaVersionList.self, from: data)
            try saveCacheData(data, to: localFile)
            versionListCache[uid] = decoded
            return decoded
        } catch {
            // Fallback to disk cache if network fails
            if let data = try? Data(contentsOf: localFile),
               let decoded = try? JSONDecoder().decode(MetaVersionList.self, from: data) {
                versionListCache[uid] = decoded
                return decoded
            }
            throw error
        }
    }

    public func fetchVersionFile(uid: String, version: String, forceRefresh: Bool = false) async throws -> MetaVersionFile {
        let cacheKey = "\(uid)/\(version)"
        if !forceRefresh, let cached = versionFileCache[cacheKey] {
            return cached
        }
        let localFile = paths.metaDir.appendingPathComponent(uid, isDirectory: true).appendingPathComponent("\(version).json")
        if !forceRefresh, let data = try? Data(contentsOf: localFile),
           let decoded = try? JSONDecoder().decode(MetaVersionFile.self, from: data) {
            versionFileCache[cacheKey] = decoded
            return decoded
        }

        let url = baseURL.appendingPathComponent(uid).appendingPathComponent("\(version).json")
        do {
            let data = try await downloadData(from: url)
            let decoded = try JSONDecoder().decode(MetaVersionFile.self, from: data)
            try saveCacheData(data, to: localFile)
            versionFileCache[cacheKey] = decoded
            return decoded
        } catch {
            if let data = try? Data(contentsOf: localFile),
               let decoded = try? JSONDecoder().decode(MetaVersionFile.self, from: data) {
                versionFileCache[cacheKey] = decoded
                return decoded
            }
            throw error
        }
    }

    /// Resolves all components of an instance (including transitive `requires` and local `patches/*.json`)
    /// into a unified `ResolvedLaunchProfile`.
    public func resolveLaunchProfile(
        for instance: MinecraftInstance,
        context: RuntimeContext = RuntimeContext(),
        offline: Bool = false
    ) async throws -> ResolvedLaunchProfile {
        var loadedFiles: [String: MetaVersionFile] = [:]
        var queue: [(uid: String, version: String)] = []

        for comp in instance.packProfile.components where comp.isEnabled {
            let ver = comp.effectiveVersion
            guard !ver.isEmpty else { continue }
            queue.append((comp.uid, ver))
        }

        var visited: Set<String> = []
        while !queue.isEmpty {
            let (uid, ver) = queue.removeFirst()
            if visited.contains(uid) { continue }
            visited.insert(uid)

            let versionFile: MetaVersionFile
            let patchURL = instance.patchesDir.appendingPathComponent("\(uid).json")
            if FileManager.default.fileExists(atPath: patchURL.path),
               let patchData = try? Data(contentsOf: patchURL),
               let patchDecoded = try? JSONDecoder().decode(MetaVersionFile.self, from: patchData) {
                versionFile = patchDecoded
            } else if offline {
                let localFile = paths.metaDir.appendingPathComponent(uid, isDirectory: true).appendingPathComponent("\(ver).json")
                let data = try Data(contentsOf: localFile)
                versionFile = try JSONDecoder().decode(MetaVersionFile.self, from: data)
            } else {
                versionFile = try await fetchVersionFile(uid: uid, version: ver)
            }

            loadedFiles[uid] = versionFile

            for req in versionFile.requires ?? [] {
                guard !visited.contains(req.uid) else { continue }
                let desiredVer = req.equals ?? req.suggests ?? ""
                if !desiredVer.isEmpty {
                    queue.append((req.uid, desiredVer))
                }
            }
        }

        // Order components by their declared `order` (default 0) so higher-order loaders override lower-order base versions
        let ordered = loadedFiles.values.sorted { ($0.order ?? 0) < ($1.order ?? 0) }
        return Self.merge(versionFiles: ordered, context: context)
    }

    /// Pure deterministic merge of ordered `MetaVersionFile`s into a `ResolvedLaunchProfile` (unit-testable offline).
    public static func merge(versionFiles: [MetaVersionFile], context: RuntimeContext) -> ResolvedLaunchProfile {
        var profile = ResolvedLaunchProfile()
        profile.resolvedComponents = versionFiles

        var librariesByPrefix: [String: ResolvedLibraryEntry] = [:]
        var libraryOrder: [String] = []
        var nativesByPrefix: [String: ResolvedLibraryEntry] = [:]
        var nativeOrder: [String] = []

        for vf in versionFiles {
            if vf.uid == "net.minecraft", let ver = vf.version, !ver.isEmpty {
                profile.minecraftVersion = ver
            }
            if let mc = vf.mainClass, !mc.isEmpty {
                profile.mainClass = mc
            }
            if let ac = vf.appletClass, !ac.isEmpty {
                profile.appletClass = ac
            }
            if let args = vf.minecraftArguments, !args.isEmpty {
                profile.minecraftArguments = args
            }
            if let ai = vf.assetIndex {
                profile.assetIndex = ai
            }
            if let a = vf.assets, !a.isEmpty {
                profile.assetsID = a
            }
            if let mj = vf.mainJar, let dl = mj.resolvedArtifactDownload() {
                profile.mainJar = ResolvedLibraryEntry(
                    specifier: mj.name,
                    relativePath: dl.relativePath,
                    url: dl.url,
                    sha1: dl.sha1,
                    size: dl.size,
                    isNative: false,
                    extractExcludes: []
                )
            }
            for trait in vf.plusTraits ?? [] {
                profile.traits.insert(trait)
            }
            for tw in vf.plusTweakers ?? [] where !profile.tweakers.contains(tw) {
                profile.tweakers.append(tw)
            }
            for jarg in vf.plusJvmArgs ?? [] {
                profile.jvmArgs.append(jarg)
            }
            if let majors = vf.compatibleJavaMajors, !majors.isEmpty {
                profile.compatibleJavaMajors = majors
            }

            for lib in vf.allLibraries {
                guard lib.isActive(in: context) else { continue }
                let prefix = GradleSpecifier(raw: lib.name)?.artifactPrefix ?? lib.name

                // Regular artifact jar (skip if library is natives-only with no artifact)
                if lib.natives == nil || lib.downloads?.artifact != nil {
                    if let dl = lib.resolvedArtifactDownload() {
                        let entry = ResolvedLibraryEntry(
                            specifier: lib.name,
                            relativePath: dl.relativePath,
                            url: dl.url,
                            sha1: dl.sha1,
                            size: dl.size,
                            isNative: false,
                            extractExcludes: []
                        )
                        if librariesByPrefix[prefix] == nil {
                            libraryOrder.append(prefix)
                        }
                        librariesByPrefix[prefix] = entry
                    }
                }

                // Native classifier jar (if applicable for this macOS arch)
                if let nativeDL = lib.resolvedNativeDownload(in: context) {
                    let natKey = "\(prefix):native"
                    let natEntry = ResolvedLibraryEntry(
                        specifier: lib.name,
                        relativePath: nativeDL.relativePath,
                        url: nativeDL.url,
                        sha1: nativeDL.sha1,
                        size: nativeDL.size,
                        isNative: true,
                        extractExcludes: lib.extract?.exclude ?? ["META-INF/"]
                    )
                    if nativesByPrefix[natKey] == nil {
                        nativeOrder.append(natKey)
                    }
                    nativesByPrefix[natKey] = natEntry
                }
            }
        }

        profile.libraries = libraryOrder.compactMap { librariesByPrefix[$0] }
        profile.natives = nativeOrder.compactMap { nativesByPrefix[$0] }
        return profile
    }

    private func downloadData(from url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 30
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MetaClientError.httpError(http.statusCode, url)
        }
        return data
    }

    private func saveCacheData(_ data: Data, to fileURL: URL) throws {
        let dir = fileURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try data.write(to: fileURL, options: .atomic)
    }
}
