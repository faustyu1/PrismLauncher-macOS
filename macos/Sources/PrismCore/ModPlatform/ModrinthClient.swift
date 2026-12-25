import Foundation

public enum ModPlatformError: Error, LocalizedError, Sendable {
    case httpError(Int, String)
    case invalidArchive(String)
    case blockedDownload(BlockedModItem)
    case missingAPIKey

    public var errorDescription: String? {
        switch self {
        case .httpError(let code, let msg): return "API error (HTTP \(code)): \(msg)"
        case .invalidArchive(let msg): return "Invalid archive: \(msg)"
        case .blockedDownload(let item): return "\(item.name) must be downloaded manually from CurseForge."
        case .missingAPIKey: return "CurseForge API key is missing."
        }
    }
}

public actor ModrinthClient {
    private let session: URLSession
    private let baseURL: URL

    public init(session: URLSession = .shared, baseURL: URL = PrismBuildInfo.modrinthAPIBaseURL) {
        self.session = session
        self.baseURL = baseURL
    }

    public func search(
        query: String,
        kind: ResourceKind,
        mcVersion: String? = nil,
        loader: ModLoaderType? = nil,
        sort: String = "relevance",
        limit: Int = 25,
        offset: Int = 0
    ) async throws -> [RemoteProject] {
        var facets: [[String]] = [["project_type:\(kind.modrinthProjectType)"]]
        if let mcVersion, !mcVersion.isEmpty {
            facets.append(["versions:\(mcVersion)"])
        }
        if kind == .mod, let slug = loader?.modrinthSlug {
            facets.append(["categories:\(slug)"])
        } else if kind == .dataPack {
            facets.append(["categories:datapack"])
        }

        let facetsData = try JSONSerialization.data(withJSONObject: facets)
        let facetsStr = String(decoding: facetsData, as: UTF8.self)

        var comps = URLComponents(url: baseURL.appendingPathComponent("search"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "facets", value: facetsStr),
            URLQueryItem(name: "index", value: sort),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset))
        ]
        guard let url = comps.url else { return [] }
        let data = try await get(url: url)
        return try Self.parseSearchResponse(data, defaultKind: kind)
    }

    public func fetchProject(idOrSlug: String, token: String = "") async throws -> RemoteProject {
        let url = baseURL.appendingPathComponent("project/\(idOrSlug)")
        let data = try await get(url: url, token: token)
        return try Self.parseProjectDetail(data)
    }

    public func fetchVersions(
        projectID: String,
        mcVersion: String? = nil,
        loader: ModLoaderType? = nil,
        token: String = ""
    ) async throws -> [RemoteProjectVersion] {
        var comps = URLComponents(url: baseURL.appendingPathComponent("project/\(projectID)/version"), resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = []
        if let mcVersion, !mcVersion.isEmpty {
            items.append(URLQueryItem(name: "game_versions", value: "[\"\(mcVersion)\"]"))
        }
        if let slug = loader?.modrinthSlug {
            items.append(URLQueryItem(name: "loaders", value: "[\"\(slug)\"]"))
        }
        if !items.isEmpty { comps.queryItems = items }
        guard let url = comps.url else { return [] }
        let data = try await get(url: url, token: token)
        return try Self.parseVersionsResponse(data, projectID: projectID)
    }

    public func checkUpdates(
        sha512ToResource: [String: LocalResourceItem],
        mcVersion: String,
        loader: ModLoaderType
    ) async throws -> [ModUpdateCandidate] {
        guard !sha512ToResource.isEmpty else { return [] }
        let loaders = loader.modrinthSlug.map { [$0] } ?? []
        let bodyObj: [String: Any] = [
            "hashes": Array(sha512ToResource.keys),
            "algorithm": "sha512",
            "loaders": loaders,
            "game_versions": mcVersion.isEmpty ? [] : [mcVersion]
        ]
        let url = baseURL.appendingPathComponent("version_files/update")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ModPlatformError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
            return []
        }

        var updates: [ModUpdateCandidate] = []
        for (oldHash, verObj) in dict {
            guard let local = sha512ToResource[oldHash],
                  let version = Self.parseSingleVersion(verObj, fallbackProjectID: local.remoteProjectID ?? "") else { continue }
            if version.sha512?.lowercased() != oldHash.lowercased() {
                updates.append(ModUpdateCandidate(localResource: local, latestVersion: version))
            }
        }
        return updates
    }

    // MARK: - Pure Parsers (Unit-Testable)

    public static func parseSearchResponse(_ data: Data, defaultKind: ResourceKind) throws -> [RemoteProject] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hits = root["hits"] as? [[String: Any]] else {
            return []
        }
        return hits.compactMap { hit in
            guard let id = hit["project_id"] as? String,
                  let title = hit["title"] as? String else { return nil }
            let slug = hit["slug"] as? String ?? id
            let typeStr = hit["project_type"] as? String ?? defaultKind.modrinthProjectType
            let kind = mapKind(typeStr, fallback: defaultKind)
            return RemoteProject(
                id: id,
                provider: .modrinth,
                kind: kind,
                slug: slug,
                title: title,
                description: hit["description"] as? String ?? "",
                author: hit["author"] as? String ?? "",
                downloads: hit["downloads"] as? Int ?? 0,
                iconURL: (hit["icon_url"] as? String).flatMap(URL.init(string:)),
                websiteURL: URL(string: "https://modrinth.com/\(typeStr)/\(slug)"),
                categories: hit["categories"] as? [String] ?? []
            )
        }
    }

    public static func parseProjectDetail(_ data: Data) throws -> RemoteProject {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = obj["id"] as? String,
              let title = obj["title"] as? String else {
            throw ModPlatformError.invalidArchive("Malformed Modrinth project JSON")
        }
        let slug = obj["slug"] as? String ?? id
        let typeStr = obj["project_type"] as? String ?? "mod"
        let gallery = (obj["gallery"] as? [[String: Any]])?.compactMap { item -> URL? in
            let urlStr = (item["url"] as? String) ?? (item["raw_url"] as? String)
            return urlStr.flatMap(URL.init(string:))
        } ?? []
        return RemoteProject(
            id: id,
            provider: .modrinth,
            kind: mapKind(typeStr, fallback: .mod),
            slug: slug,
            title: title,
            description: obj["description"] as? String ?? "",
            bodyMarkdown: obj["body"] as? String,
            author: "",
            downloads: obj["downloads"] as? Int ?? 0,
            iconURL: (obj["icon_url"] as? String).flatMap(URL.init(string:)),
            websiteURL: URL(string: "https://modrinth.com/\(typeStr)/\(slug)"),
            categories: obj["categories"] as? [String] ?? [],
            galleryURLs: gallery,
            bodyIsHTML: false
        )
    }

    public static func parseVersionsResponse(_ data: Data, projectID: String) throws -> [RemoteProjectVersion] {
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return arr.compactMap { parseSingleVersion($0, fallbackProjectID: projectID) }
    }

    public static func parseSingleVersion(_ obj: [String: Any], fallbackProjectID: String) -> RemoteProjectVersion? {
        guard let id = obj["id"] as? String,
              let files = obj["files"] as? [[String: Any]],
              let primary = files.first(where: { ($0["primary"] as? Bool) == true }) ?? files.first,
              let fileName = primary["filename"] as? String,
              let urlStr = primary["url"] as? String else {
            return nil
        }
        let hashes = primary["hashes"] as? [String: String] ?? [:]
        let depsRaw = obj["dependencies"] as? [[String: Any]] ?? []
        let deps: [RemoteDependency] = depsRaw.compactMap { d in
            guard let pid = d["project_id"] as? String else { return nil }
            let depType = d["dependency_type"] as? String ?? "optional"
            return RemoteDependency(projectID: pid, versionID: d["version_id"] as? String, required: depType == "required")
        }
        return RemoteProjectVersion(
            id: id,
            projectID: (obj["project_id"] as? String) ?? fallbackProjectID,
            provider: .modrinth,
            name: (obj["name"] as? String) ?? (obj["version_number"] as? String) ?? fileName,
            versionNumber: (obj["version_number"] as? String) ?? id,
            releaseType: (obj["version_type"] as? String) ?? "release",
            datePublished: (obj["date_published"] as? String) ?? "",
            gameVersions: (obj["game_versions"] as? [String]) ?? [],
            loaders: (obj["loaders"] as? [String]) ?? [],
            fileName: fileName,
            downloadURL: URL(string: urlStr),
            sha512: hashes["sha512"],
            sha1: hashes["sha1"],
            fileSize: (primary["size"] as? Int64) ?? Int64((primary["size"] as? Int) ?? 0),
            dependencies: deps
        )
    }

    private static func mapKind(_ raw: String, fallback: ResourceKind) -> ResourceKind {
        switch raw {
        case "mod": return .mod
        case "resourcepack": return .resourcePack
        case "shader": return .shaderPack
        case "datapack": return .dataPack
        case "modpack": return .modpack
        default: return fallback
        }
    }

    private func get(url: URL, token: String = "") async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        if !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ModPlatformError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return data
    }
}
