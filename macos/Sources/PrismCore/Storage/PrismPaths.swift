import Foundation

public struct PrismPaths: Sendable, Equatable {
    public let dataRoot: URL
    public let jarsDirectory: URL?

    public init(dataRoot: URL, jarsDirectory: URL? = nil) {
        self.dataRoot = dataRoot.standardizedFileURL
        self.jarsDirectory = jarsDirectory ?? Self.discoverJarsDirectory()
    }

    /// Resolves data directory in priority order:
    /// 1. `--demo` CLI flag (isolated `/tmp/prism-swift-demo`, auto-seeded on launch)
    /// 2. `--dir <path>` or `-d <path>` CLI argument
    /// 3. `PRISMLAUNCHER_DATA_DIR` environment variable
    /// 4. Default `~/Library/Application Support/PrismLauncher`
    public static func resolveDefault(
        arguments: [String] = CommandLine.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> PrismPaths {
        if isDemoMode(arguments: arguments, environment: environment) {
            return PrismPaths(dataRoot: DemoStorageSeeder.defaultDemoDirectory)
        }
        if let dirArg = parseDirArgument(from: arguments) {
            return PrismPaths(dataRoot: URL(fileURLWithPath: (dirArg as NSString).expandingTildeInPath, isDirectory: true))
        }
        if let envDir = environment["PRISMLAUNCHER_DATA_DIR"], !envDir.isEmpty {
            return PrismPaths(dataRoot: URL(fileURLWithPath: (envDir as NSString).expandingTildeInPath, isDirectory: true))
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return PrismPaths(dataRoot: appSupport.appendingPathComponent("PrismLauncher", isDirectory: true))
    }

    public static func isDemoMode(
        arguments: [String] = CommandLine.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        arguments.contains("--demo") || environment["PRISMLAUNCHER_DEMO"] == "1"
    }

    public static func parseDirArgument(from arguments: [String]) -> String? {
        var i = 1
        while i < arguments.count {
            let arg = arguments[i]
            if (arg == "--dir" || arg == "-d") && i + 1 < arguments.count {
                return arguments[i + 1]
            }
            if arg.hasPrefix("--dir=") {
                return String(arg.dropFirst("--dir=".count))
            }
            i += 1
        }
        return nil
    }

    public var configFile: URL { dataRoot.appendingPathComponent("prismlauncher.cfg") }
    public var accountsFile: URL { dataRoot.appendingPathComponent("accounts.json") }
    public var instancesDir: URL { dataRoot.appendingPathComponent("instances", isDirectory: true) }
    public var instGroupsFile: URL { instancesDir.appendingPathComponent("instgroups.json") }
    public var legacyInstGroupsFile: URL { dataRoot.appendingPathComponent("instgroups.json") }
    public var assetsDir: URL { dataRoot.appendingPathComponent("assets", isDirectory: true) }
    public var librariesDir: URL { dataRoot.appendingPathComponent("libraries", isDirectory: true) }
    public var metaDir: URL { dataRoot.appendingPathComponent("meta", isDirectory: true) }
    public var iconsDir: URL { dataRoot.appendingPathComponent("icons", isDirectory: true) }
    public var javaDir: URL { dataRoot.appendingPathComponent("java", isDirectory: true) }
    public var logsDir: URL { dataRoot.appendingPathComponent("logs", isDirectory: true) }
    public var cacheDir: URL { dataRoot.appendingPathComponent("cache", isDirectory: true) }
    public var skinsDir: URL { dataRoot.appendingPathComponent("skins", isDirectory: true) }
    public var catPacksDir: URL { dataRoot.appendingPathComponent("catpacks", isDirectory: true) }

    public func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        for dir in [dataRoot, instancesDir, assetsDir, librariesDir, metaDir, iconsDir, javaDir, logsDir, cacheDir, skinsDir] {
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
    }

    public func jarURL(named name: String) -> URL? {
        let fm = FileManager.default
        if let jarsDir = jarsDirectory {
            let candidate = jarsDir.appendingPathComponent(name)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return Self.discoverJarsDirectory().map { $0.appendingPathComponent(name) }.flatMap {
            fm.fileExists(atPath: $0.path) ? $0 : nil
        }
    }

    public static func discoverJarsDirectory() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("jars", isDirectory: true))
        }
        if let execURL = Bundle.main.executableURL {
            candidates.append(execURL.deletingLastPathComponent().appendingPathComponent("jars", isDirectory: true))
            candidates.append(execURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/jars", isDirectory: true))
        }

        // Development paths relative to current working directory or source tree
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent("Resources/jars", isDirectory: true))
        candidates.append(cwd.appendingPathComponent("macos/Resources/jars", isDirectory: true))

        // Walk up from #filePath (works reliably during `swift test`)
        var sourceURL = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 {
            sourceURL.deleteLastPathComponent()
            candidates.append(sourceURL.appendingPathComponent("Resources/jars", isDirectory: true))
        }

        for dir in candidates {
            let check = dir.appendingPathComponent("NewLaunch.jar")
            if fm.fileExists(atPath: check.path) {
                return dir.standardizedFileURL
            }
        }
        return nil
    }

    /// Creates a one-time `.bak` backup before first write if the target file exists and no backup exists yet.
    public static func ensureBackupIfNeeded(for fileURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        let backupURL = fileURL.appendingPathExtension("bak")
        guard !fm.fileExists(atPath: backupURL.path) else { return }
        try? fm.copyItem(at: fileURL, to: backupURL)
    }
}
