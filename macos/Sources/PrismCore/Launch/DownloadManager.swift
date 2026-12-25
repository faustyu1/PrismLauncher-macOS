import Foundation
import CryptoKit

public struct DownloadTaskItem: Sendable, Hashable {
    public let url: URL
    public let destination: URL
    public let sha1: String?
    public let sha256: String?
    public let sha512: String?
    public let expectedSize: Int64?

    public init(
        url: URL,
        destination: URL,
        sha1: String? = nil,
        sha256: String? = nil,
        sha512: String? = nil,
        expectedSize: Int64? = nil
    ) {
        self.url = url
        self.destination = destination
        self.sha1 = sha1
        self.sha256 = sha256
        self.sha512 = sha512
        self.expectedSize = expectedSize
    }
}

public enum DownloadError: Error, LocalizedError, Sendable {
    case httpError(Int, URL)
    case checksumMismatch(URL)
    case extractionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .httpError(let code, let url): return "Download failed (HTTP \(code)): \(url.lastPathComponent)"
        case .checksumMismatch(let url): return "Checksum mismatch for \(url.lastPathComponent)"
        case .extractionFailed(let msg): return "Failed to extract archive: \(msg)"
        }
    }
}

public actor DownloadManager {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func downloadAll(
        _ items: [DownloadTaskItem],
        maxConcurrent: Int = 6,
        onProgress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) async throws {
        guard !items.isEmpty else { return }
        let total = items.count
        let limit = max(1, maxConcurrent)
        var completed = 0

        try await withThrowingTaskGroup(of: String.self) { group in
            var nextIndex = 0
            while nextIndex < min(limit, items.count) {
                let item = items[nextIndex]
                nextIndex += 1
                group.addTask {
                    try await self.downloadSingle(item)
                    return item.destination.lastPathComponent
                }
            }

            while let filename = try await group.next() {
                completed += 1
                onProgress?(completed, total, filename)
                if nextIndex < items.count {
                    let item = items[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        try await self.downloadSingle(item)
                        return item.destination.lastPathComponent
                    }
                }
            }
        }
    }

    public func downloadSingle(_ item: DownloadTaskItem, retries: Int = 2) async throws {
        if Self.verifyExistingFile(item) {
            return
        }

        let dir = item.destination.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        var lastError: Error?
        for attempt in 0...retries {
            try Task.checkCancellation()
            do {
                var req = URLRequest(url: item.url)
                req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
                req.timeoutInterval = 60

                let (data, response) = try await session.data(for: req)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw DownloadError.httpError(http.statusCode, item.url)
                }

                if !Self.verifyData(data, sha1: item.sha1, sha256: item.sha256, sha512: item.sha512) {
                    throw DownloadError.checksumMismatch(item.url)
                }

                try data.write(to: item.destination, options: .atomic)
                return
            } catch {
                lastError = error
                if attempt < retries {
                    try? await Task.sleep(for: .milliseconds(300 * (attempt + 1)))
                }
            }
        }
        throw lastError ?? DownloadError.httpError(0, item.url)
    }

    public static func verifyExistingFile(_ item: DownloadTaskItem) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: item.destination.path) else { return false }
        if item.sha1 == nil && item.sha256 == nil && item.sha512 == nil {
            if let expectedSize = item.expectedSize,
               let attrs = try? fm.attributesOfItem(atPath: item.destination.path),
               let size = attrs[.size] as? Int64 {
                return size == expectedSize
            }
            return true
        }
        guard let data = try? Data(contentsOf: item.destination) else { return false }
        return verifyData(data, sha1: item.sha1, sha256: item.sha256, sha512: item.sha512)
    }

    public static func verifyData(_ data: Data, sha1: String?, sha256: String?, sha512: String?) -> Bool {
        if let expected = sha1?.lowercased(), !expected.isEmpty {
            let actual = Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if actual != expected { return false }
        }
        if let expected = sha256?.lowercased(), !expected.isEmpty {
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if actual != expected { return false }
        }
        if let expected = sha512?.lowercased(), !expected.isEmpty {
            let actual = SHA512.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if actual != expected { return false }
        }
        return true
    }

    public static func sha1Hex(of data: Data) -> String {
        Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha512Hex(of data: Data) -> String {
        SHA512.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

public enum AssetDownloader {
    private struct AssetIndexFile: Decodable {
        struct AssetObject: Decodable {
            let hash: String
            let size: Int64
        }
        let objects: [String: AssetObject]
        let virtual: Bool?
        let mapToResources: Bool?

        enum CodingKeys: String, CodingKey {
            case objects, virtual
            case mapToResources = "map_to_resources"
        }
    }

    public static func downloadAssets(
        profile: ResolvedLaunchProfile,
        paths: PrismPaths,
        downloader: DownloadManager,
        maxConcurrent: Int = 8,
        onProgress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) async throws {
        guard let indexInfo = profile.assetIndex, let indexURL = URL(string: indexInfo.url) else {
            return
        }
        let indexesDir = paths.assetsDir.appendingPathComponent("indexes", isDirectory: true)
        let indexFile = indexesDir.appendingPathComponent("\(indexInfo.id).json")

        try await downloader.downloadSingle(DownloadTaskItem(
            url: indexURL,
            destination: indexFile,
            sha1: indexInfo.sha1,
            expectedSize: indexInfo.size
        ))

        let data = try Data(contentsOf: indexFile)
        let parsed = try JSONDecoder().decode(AssetIndexFile.self, from: data)
        let objectsDir = paths.assetsDir.appendingPathComponent("objects", isDirectory: true)

        var seenHashes: Set<String> = []
        var tasks: [DownloadTaskItem] = []
        for (_, obj) in parsed.objects {
            guard obj.hash.count >= 2, seenHashes.insert(obj.hash).inserted else { continue }
            let prefix = String(obj.hash.prefix(2))
            let dest = objectsDir
                .appendingPathComponent(prefix, isDirectory: true)
                .appendingPathComponent(obj.hash)
            if FileManager.default.fileExists(atPath: dest.path) { continue }
            if let url = URL(string: "https://resources.download.minecraft.net/\(prefix)/\(obj.hash)") {
                tasks.append(DownloadTaskItem(url: url, destination: dest, sha1: obj.hash, expectedSize: obj.size))
            }
        }

        try await downloader.downloadAll(tasks, maxConcurrent: maxConcurrent, onProgress: onProgress)
    }
}

public enum NativeExtractor {
    public static func extractNatives(
        profile: ResolvedLaunchProfile,
        paths: PrismPaths,
        destinationDir: URL
    ) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationDir.path) {
            try fm.removeItem(at: destinationDir)
        }
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        for native in profile.natives {
            let jarPath = paths.librariesDir.appendingPathComponent(native.relativePath)
            guard fm.fileExists(atPath: jarPath.path) else { continue }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            var args = ["-o", "-q", jarPath.path, "-d", destinationDir.path]
            if !native.extractExcludes.isEmpty {
                args.append("-x")
                args.append(contentsOf: native.extractExcludes.map { $0.hasSuffix("/") ? "\($0)*" : $0 })
            }
            proc.arguments = args
            try proc.run()
            proc.waitUntilExit()
        }
    }
}
