import Foundation
import CryptoKit

public struct AvailableJavaRuntime: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let version: JavaVersion
    public let vendor: String
    public let runtimeOS: String
    public let downloadURL: URL
    public let checksumSHA256: String?
    public let packageType: String
}

public enum JavaDownloadError: Error, LocalizedError, Sendable {
    case unsupportedArchive(String)
    case checksumMismatch
    case extractionFailed(String)
    case javaBinaryNotFound

    public var errorDescription: String? {
        switch self {
        case .unsupportedArchive(let t): return "Unsupported Java package type: \(t)"
        case .checksumMismatch: return "Downloaded Java archive failed SHA-256 verification."
        case .extractionFailed(let msg): return "Failed to extract Java runtime: \(msg)"
        case .javaBinaryNotFound: return "Extracted Java runtime did not contain a java executable."
        }
    }
}

public actor JavaDownloader {
    public let paths: PrismPaths
    private let session: URLSession

    public static let providerUIDs: [(uid: String, label: String)] = [
        ("net.adoptium.java", "Adoptium Temurin"),
        ("com.azul.java", "Azul Zulu"),
        ("net.minecraft.java", "Mojang Java")
    ]

    public init(paths: PrismPaths, session: URLSession = .shared) {
        self.paths = paths
        self.session = session
    }

    private struct JavaRuntimeMetaFile: Decodable {
        struct RuntimeEntry: Decodable {
            struct VersionInfo: Decodable {
                let name: String
            }
            struct ChecksumInfo: Decodable {
                let type: String?
                let hash: String?
            }
            let name: String?
            let vendor: String?
            let runtimeOS: String?
            let url: String?
            let downloadType: String?
            let packageType: String?
            let version: VersionInfo?
            let checksum: ChecksumInfo?
        }
        let runtimes: [RuntimeEntry]?
    }

    public func fetchAvailableRuntimes(major: Int, metaClient: MetaClient) async -> [AvailableJavaRuntime] {
        let targetOS = RuntimeContext.supportedJavaMetaArchitecture()
        var results: [AvailableJavaRuntime] = []

        for provider in Self.providerUIDs {
            let versionKey = "java\(major)"
            let url = PrismBuildInfo.metaBaseURL
                .appendingPathComponent(provider.uid)
                .appendingPathComponent("\(versionKey).json")
            var req = URLRequest(url: url)
            req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await session.data(for: req),
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let meta = try? JSONDecoder().decode(JavaRuntimeMetaFile.self, from: data) else {
                continue
            }

            for rt in meta.runtimes ?? [] {
                guard rt.runtimeOS == targetOS,
                      rt.downloadType == "archive",
                      let rawURL = rt.url,
                      let dlURL = URL(string: rawURL),
                      let verName = rt.version?.name else { continue }
                let rtName = rt.name ?? "\(provider.label)-\(verName)"
                results.append(AvailableJavaRuntime(
                    id: "\(provider.uid)-\(rtName)",
                    name: rtName,
                    version: JavaVersion(verName),
                    vendor: rt.vendor ?? provider.label,
                    runtimeOS: targetOS,
                    downloadURL: dlURL,
                    checksumSHA256: rt.checksum?.type?.lowercased() == "sha256" ? rt.checksum?.hash : nil,
                    packageType: rt.packageType ?? "tar.gz"
                ))
            }
        }

        return results.sorted { $0.version > $1.version }
    }

    public func install(
        runtime: AvailableJavaRuntime,
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> JavaInstall {
        try paths.ensureDirectoriesExist()
        progress?(0.05, "Downloading \(runtime.name)…")

        var req = URLRequest(url: runtime.downloadURL)
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        let (tempURL, response) = try await session.download(for: req)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MetaClientError.httpError(http.statusCode, runtime.downloadURL)
        }

        progress?(0.6, "Verifying checksum…")
        if let expected = runtime.checksumSHA256?.lowercased() {
            let fileData = try Data(contentsOf: tempURL)
            let digest = SHA256.hash(data: fileData).map { String(format: "%02x", $0) }.joined()
            guard digest == expected else {
                throw JavaDownloadError.checksumMismatch
            }
        }

        let targetDir = paths.javaDir.appendingPathComponent(runtime.name, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        progress?(0.75, "Extracting runtime…")
        let proc = Process()
        if runtime.packageType == "zip" {
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            proc.arguments = ["-q", tempURL.path, "-d", targetDir.path]
        } else {
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            proc.arguments = ["-xf", tempURL.path, "-C", targetDir.path, "--strip-components=1"]
        }
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw JavaDownloadError.extractionFailed("Exit status \(proc.terminationStatus)")
        }

        progress?(0.92, "Verifying Java binary…")
        let possibleBinaries = [
            targetDir.appendingPathComponent("Contents/Home/bin/java").path,
            targetDir.appendingPathComponent("bin/java").path,
            targetDir.appendingPathComponent("jre.bundle/Contents/Home/bin/java").path
        ]
        guard let javaBin = possibleBinaries.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw JavaDownloadError.javaBinaryNotFound
        }

        progress?(1.0, "Installed \(runtime.name)")
        if let checked = await JavaChecker.check(javaPath: javaBin, paths: paths, isManaged: true) {
            return checked
        }
        return JavaInstall(path: javaBin, version: runtime.version, arch: RuntimeContext.hostArchitecture(), vendor: runtime.vendor, isManaged: true)
    }
}
