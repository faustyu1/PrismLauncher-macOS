import Foundation

public actor CurseForgeClient {
    private let session: URLSession
    private let baseURL: URL

    public init(session: URLSession = .shared, baseURL: URL = PrismBuildInfo.curseForgeAPIBaseURL) {
        self.session = session
        self.baseURL = baseURL
    }

    public func search(
        query: String,
        kind: ResourceKind,
        mcVersion: String? = nil,
        loader: ModLoaderType? = nil,
        apiKey: String,
        pageSize: Int = 25,
        index: Int = 0
    ) async throws -> [RemoteProject] {
        guard !apiKey.isEmpty else { throw ModPlatformError.missingAPIKey }
        var comps = URLComponents(url: baseURL.appendingPathComponent("mods/search"), resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "gameId", value: "432"),
            URLQueryItem(name: "classId", value: String(kind.curseForgeClassID)),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "index", value: String(index)),
            URLQueryItem(name: "sortField", value: "2"),
            URLQueryItem(name: "sortOrder", value: "desc")
        ]
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            items.append(URLQueryItem(name: "searchFilter", value: query))
        }
        if let mcVersion, !mcVersion.isEmpty {
            items.append(URLQueryItem(name: "gameVersion", value: mcVersion))
        }
        if kind == .mod, let loaderID = loader?.curseForgeModLoaderID {
            items.append(URLQueryItem(name: "modLoaderType", value: String(loaderID)))
        }
        comps.queryItems = items
        guard let url = comps.url else { return [] }
        let data = try await get(url: url, apiKey: apiKey)
        return try Self.parseSearchResponse(data, defaultKind: kind)
    }

    public func fetchDescription(modID: String, apiKey: String) async throws -> String {
        guard !apiKey.isEmpty else { throw ModPlatformError.missingAPIKey }
        let url = baseURL.appendingPathComponent("mods/\(modID)/description")
        let data = try await get(url: url, apiKey: apiKey)
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let html = root["data"] as? String {
            return html
        }
        return ""
    }

    public func fetchFiles(
        modID: String,
        mcVersion: String? = nil,
        loader: ModLoaderType? = nil,
        apiKey: String
    ) async throws -> [RemoteProjectVersion] {
        guard !apiKey.isEmpty else { throw ModPlatformError.missingAPIKey }
        var comps = URLComponents(url: baseURL.appendingPathComponent("mods/\(modID)/files"), resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = [URLQueryItem(name: "pageSize", value: "40")]
        if let mcVersion, !mcVersion.isEmpty {
            items.append(URLQueryItem(name: "gameVersion", value: mcVersion))
        }
        if let loaderID = loader?.curseForgeModLoaderID {
            items.append(URLQueryItem(name: "modLoaderType", value: String(loaderID)))
        }
        comps.queryItems = items
        guard let url = comps.url else { return [] }
        let data = try await get(url: url, apiKey: apiKey)
        return try Self.parseFilesResponse(data, projectID: modID)
    }

    public func fetchFile(modID: Int, fileID: Int, apiKey: String) async throws -> RemoteProjectVersion? {
        guard !apiKey.isEmpty else { throw ModPlatformError.missingAPIKey }
        let url = baseURL.appendingPathComponent("mods/\(modID)/files/\(fileID)")
        let data = try await get(url: url, apiKey: apiKey)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let obj = root["data"] as? [String: Any] else { return nil }
        return Self.parseSingleFile(obj, fallbackProjectID: String(modID))
    }

    public func matchFingerprints(_ fingerprints: [UInt32], apiKey: String) async throws -> [UInt32: RemoteProjectVersion] {
        guard !apiKey.isEmpty, !fingerprints.isEmpty else { return [:] }
        let url = baseURL.appendingPathComponent("fingerprints/432")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["fingerprints": fingerprints])

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ModPlatformError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let matches = dataObj["exactMatches"] as? [[String: Any]] else {
            return [:]
        }
        var result: [UInt32: RemoteProjectVersion] = [:]
        for match in matches {
            guard let file = match["file"] as? [String: Any],
                  let fp = file["fileFingerprint"] as? UInt32 ?? (file["fileFingerprint"] as? Int).map(UInt32.init),
                  let parsed = Self.parseSingleFile(file, fallbackProjectID: String((match["id"] as? Int) ?? 0)) else {
                continue
            }
            result[fp] = parsed
        }
        return result
    }

    // MARK: - Pure Parsers (Unit-Testable)

    public static func parseSearchResponse(_ data: Data, defaultKind: ResourceKind) throws -> [RemoteProject] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else {
            return []
        }
        return items.compactMap { item in
            guard let idNum = item["id"] as? Int,
                  let name = item["name"] as? String else { return nil }
            let slug = item["slug"] as? String ?? String(idNum)
            let authors = (item["authors"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ") ?? ""
            let logo = (item["logo"] as? [String: Any])?["thumbnailUrl"] as? String
            let links = item["links"] as? [String: Any]
            let webStr = links?["websiteUrl"] as? String ?? "https://www.curseforge.com/minecraft/mc-mods/\(slug)"
            let cats = (item["categories"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let gallery = (item["screenshots"] as? [[String: Any]])?.compactMap { ($0["url"] as? String).flatMap(URL.init(string:)) } ?? []
            return RemoteProject(
                id: String(idNum),
                provider: .curseForge,
                kind: defaultKind,
                slug: slug,
                title: name,
                description: item["summary"] as? String ?? "",
                author: authors,
                downloads: item["downloadCount"] as? Int ?? 0,
                iconURL: logo.flatMap(URL.init(string:)),
                websiteURL: URL(string: webStr),
                categories: cats,
                galleryURLs: gallery,
                bodyIsHTML: true
            )
        }
    }

    public static func parseFilesResponse(_ data: Data, projectID: String) throws -> [RemoteProjectVersion] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else {
            return []
        }
        return items.compactMap { parseSingleFile($0, fallbackProjectID: projectID) }
    }

    public static func parseSingleFile(_ obj: [String: Any], fallbackProjectID: String) -> RemoteProjectVersion? {
        guard let fileID = obj["id"] as? Int,
              let fileName = obj["fileName"] as? String else { return nil }
        let modID = (obj["modId"] as? Int).map(String.init) ?? fallbackProjectID
        let dlStr = obj["downloadUrl"] as? String
        let releaseTypeInt = obj["releaseType"] as? Int ?? 1
        let releaseType = releaseTypeInt == 1 ? "release" : (releaseTypeInt == 2 ? "beta" : "alpha")

        var sha1: String?
        if let hashes = obj["hashes"] as? [[String: Any]] {
            for h in hashes where (h["algo"] as? Int) == 1 {
                sha1 = h["value"] as? String
            }
        }
        let depsRaw = obj["dependencies"] as? [[String: Any]] ?? []
        let deps: [RemoteDependency] = depsRaw.compactMap { d in
            guard let depModID = d["modId"] as? Int else { return nil }
            let relType = d["relationType"] as? Int ?? 2
            return RemoteDependency(projectID: String(depModID), required: relType == 3)
        }

        return RemoteProjectVersion(
            id: String(fileID),
            projectID: modID,
            provider: .curseForge,
            name: (obj["displayName"] as? String) ?? fileName,
            versionNumber: String(fileID),
            releaseType: releaseType,
            datePublished: (obj["fileDate"] as? String) ?? "",
            gameVersions: (obj["gameVersions"] as? [String]) ?? [],
            loaders: [],
            fileName: fileName,
            downloadURL: dlStr.flatMap(URL.init(string:)),
            sha512: nil,
            sha1: sha1,
            fileSize: (obj["fileLength"] as? Int64) ?? Int64((obj["fileLength"] as? Int) ?? 0),
            dependencies: deps,
            websiteFallbackURL: URL(string: "https://www.curseforge.com/projects/\(modID)/files/\(fileID)")
        )
    }

    private func get(url: URL, apiKey: String) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ModPlatformError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return data
    }
}
