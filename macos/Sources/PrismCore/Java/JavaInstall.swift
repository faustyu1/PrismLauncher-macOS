import Foundation

public struct JavaVersion: Sendable, Equatable, Hashable, Comparable, CustomStringConvertible {
    public let rawString: String
    public let major: Int
    public let minor: Int
    public let security: Int

    public init(_ raw: String) {
        self.rawString = raw
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let mainPart = cleaned.split(separator: "-", maxSplits: 1).first.map(String.init) ?? cleaned
        let normalized = mainPart.replacingOccurrences(of: "_", with: ".")
        let parts = normalized.split(separator: ".").compactMap { Int($0) }

        if parts.first == 1, parts.count >= 2 {
            // Legacy Java 1.8.0_xxx -> major 8
            self.major = parts[1]
            self.minor = parts.count >= 3 ? parts[2] : 0
            self.security = parts.count >= 4 ? parts[3] : 0
        } else {
            self.major = parts.first ?? 0
            self.minor = parts.count >= 2 ? parts[1] : 0
            self.security = parts.count >= 3 ? parts[2] : 0
        }
    }

    public var isModular: Bool { major >= 9 }
    public var defaultsToUTF8: Bool { major >= 18 }
    public var description: String { rawString }

    public static func < (lhs: JavaVersion, rhs: JavaVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.security < rhs.security
    }
}

public struct JavaInstall: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { path }
    public let path: String
    public let version: JavaVersion
    public let arch: String
    public let vendor: String
    public let isManaged: Bool

    public init(path: String, version: JavaVersion, arch: String, vendor: String, isManaged: Bool = false) {
        self.path = path
        self.version = version
        self.arch = arch
        self.vendor = vendor
        self.isManaged = isManaged
    }

    public var normalizedArch: String {
        switch arch {
        case "aarch64", "arm64": return "arm64"
        case "amd64", "x86_64", "x64": return "x86_64"
        default: return arch
        }
    }

    public var isNativeAppleSilicon: Bool {
        normalizedArch == "arm64"
    }
}

public enum JavaDiscovery {
    /// Discovers candidate `java` binary paths on macOS, matching `launcher/java/JavaUtils.cpp` + Homebrew OpenJDK paths.
    public static func candidatePaths(paths: PrismPaths) -> [String] {
        var candidates: [String] = []
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path

        // 1. Prism managed Java directory
        if let managedEntries = try? fm.contentsOfDirectory(atPath: paths.javaDir.path) {
            for entry in managedEntries {
                let base = paths.javaDir.appendingPathComponent(entry).path
                candidates.append("\(base)/Contents/Home/bin/java")
                candidates.append("\(base)/jre.bundle/Contents/Home/bin/java")
                candidates.append("\(base)/bin/java")
            }
        }

        // 2. Standard macOS JVM directories
        let jvmDirs = [
            "/Library/Java/JavaVirtualMachines",
            "\(home)/Library/Java/JavaVirtualMachines",
            "/System/Library/Java/JavaVirtualMachines"
        ]
        for dir in jvmDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items {
                candidates.append("\(dir)/\(item)/Contents/Home/bin/java")
                candidates.append("\(dir)/\(item)/Contents/Home/jre/bin/java")
                candidates.append("\(dir)/\(item)/Contents/Commands/java")
            }
        }

        // 3. Homebrew OpenJDK installations (Apple Silicon & Intel)
        for brewPrefix in ["/opt/homebrew/opt", "/usr/local/opt"] {
            if let items = try? fm.contentsOfDirectory(atPath: brewPrefix) {
                for item in items where item == "openjdk" || item.hasPrefix("openjdk@") {
                    candidates.append("\(brewPrefix)/\(item)/libexec/openjdk.jdk/Contents/Home/bin/java")
                    candidates.append("\(brewPrefix)/\(item)/bin/java")
                }
            }
        }

        // 4. SDKMAN & asdf
        let sdkmanRoot = ProcessInfo.processInfo.environment["SDKMAN_DIR"] ?? "\(home)/.sdkman"
        if let items = try? fm.contentsOfDirectory(atPath: "\(sdkmanRoot)/candidates/java") {
            for item in items {
                candidates.append("\(sdkmanRoot)/candidates/java/\(item)/bin/java")
            }
        }
        let asdfRoot = ProcessInfo.processInfo.environment["ASDF_DATA_DIR"] ?? "\(home)/.asdf"
        if let items = try? fm.contentsOfDirectory(atPath: "\(asdfRoot)/installs/java") {
            for item in items {
                candidates.append("\(asdfRoot)/installs/java/\(item)/bin/java")
            }
        }

        // 5. JAVA_HOME and PATH
        if let javaHome = ProcessInfo.processInfo.environment["JAVA_HOME"], !javaHome.isEmpty {
            candidates.append("\(javaHome)/bin/java")
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for component in pathEnv.split(separator: ":") {
                candidates.append("\(component)/java")
            }
        }

        // Deduplicate by resolved symlink path and filter to existing executables (excluding stub /usr/bin/java)
        var seenCanonical: Set<String> = []
        var uniqueValid: [String] = []
        for raw in candidates {
            guard raw != "/usr/bin/java" else { continue }
            guard fm.isExecutableFile(atPath: raw) else { continue }
            let resolved = URL(fileURLWithPath: raw).resolvingSymlinksInPath().path
            guard resolved != "/usr/bin/java" else { continue }
            if seenCanonical.insert(resolved).inserted {
                uniqueValid.append(resolved)
            }
        }
        return uniqueValid
    }

    public static func detectAll(paths: PrismPaths) async -> [JavaInstall] {
        let candidates = candidatePaths(paths: paths)
        let managedPrefix = paths.javaDir.standardizedFileURL.path

        return await withTaskGroup(of: JavaInstall?.self) { group in
            for candidate in candidates {
                group.addTask {
                    await JavaChecker.check(javaPath: candidate, paths: paths, isManaged: candidate.hasPrefix(managedPrefix))
                }
            }
            var installs: [JavaInstall] = []
            for await result in group {
                if let install = result {
                    installs.append(install)
                }
            }
            return installs.sorted { lhs, rhs in
                if lhs.version != rhs.version { return lhs.version > rhs.version }
                if lhs.isNativeAppleSilicon != rhs.isNativeAppleSilicon { return lhs.isNativeAppleSilicon }
                return lhs.path < rhs.path
            }
        }
    }

    public static func selectBest(from installs: [JavaInstall], compatibleMajors: [Int]) -> JavaInstall? {
        if !compatibleMajors.isEmpty {
            for major in compatibleMajors {
                let matching = installs.filter { $0.version.major == major }
                if let native = matching.first(where: { $0.isNativeAppleSilicon }) {
                    return native
                }
                if let any = matching.first {
                    return any
                }
            }
        }
        return installs.first(where: { $0.isNativeAppleSilicon }) ?? installs.first
    }
}

public enum JavaChecker {
    /// Checks a `java` binary using PrismLauncher's `JavaCheck.jar` (with `-version` fallback).
    public static func check(javaPath: String, paths: PrismPaths, isManaged: Bool = false) async -> JavaInstall? {
        if let jarURL = paths.jarURL(named: "JavaCheck.jar") {
            if let output = await runProcess(executable: javaPath, arguments: ["-jar", jarURL.path]) {
                var props: [String: String] = [:]
                for line in output.split(whereSeparator: \.isNewline) {
                    let parts = line.split(separator: "=", maxSplits: 1)
                    if parts.count == 2 {
                        props[String(parts[0]).trimmingCharacters(in: .whitespaces)] =
                            String(parts[1]).trimmingCharacters(in: .whitespaces)
                    }
                }
                if let ver = props["java.version"], !ver.isEmpty {
                    return JavaInstall(
                        path: javaPath,
                        version: JavaVersion(ver),
                        arch: props["os.arch"] ?? RuntimeContext.hostArchitecture(),
                        vendor: props["java.vendor"] ?? "Unknown",
                        isManaged: isManaged
                    )
                }
            }
        }

        // Fallback: `java -XshowSettings:properties -version`
        if let output = await runProcess(executable: javaPath, arguments: ["-XshowSettings:properties", "-version"]) {
            var version = ""
            var arch = RuntimeContext.hostArchitecture()
            var vendor = "Unknown"
            for line in output.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("java.version = ") {
                    version = String(trimmed.dropFirst("java.version = ".count))
                } else if trimmed.hasPrefix("os.arch = ") {
                    arch = String(trimmed.dropFirst("os.arch = ".count))
                } else if trimmed.hasPrefix("java.vendor = ") {
                    vendor = String(trimmed.dropFirst("java.vendor = ".count))
                }
            }
            if !version.isEmpty {
                return JavaInstall(
                    path: javaPath,
                    version: JavaVersion(version),
                    arch: arch,
                    vendor: vendor,
                    isManaged: isManaged
                )
            }
        }
        return nil
    }

    private static func runProcess(executable: String, arguments: [String]) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            process.terminationHandler = { proc in
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                guard proc.terminationStatus == 0 else {
                    continuation.resume(returning: nil)
                    return
                }
                let combined = (String(data: outData, encoding: .utf8) ?? "") + "\n" + (String(data: errData, encoding: .utf8) ?? "")
                continuation.resume(returning: combined)
            }

            do {
                try process.run()
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }
}
