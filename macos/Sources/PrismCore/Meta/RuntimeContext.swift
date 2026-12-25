import Foundation
import Darwin

public struct RuntimeContext: Sendable, Equatable {
    public var system: String
    public var javaRealArchitecture: String

    public init(system: String = "osx", javaRealArchitecture: String = Self.hostArchitecture()) {
        self.system = system
        self.javaRealArchitecture = javaRealArchitecture
    }

    public static func isRunningUnderRosetta() -> Bool {
        var ret: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("sysctl.proc_translated", &ret, &size, nil, 0) == -1 {
            return false
        }
        return ret == 1
    }

    public static func hostArchitecture() -> String {
        #if arch(arm64)
        return "arm64"
        #else
        return isRunningUnderRosetta() ? "arm64" : "x86_64"
        #endif
    }

    public static func supportedJavaMetaArchitecture() -> String {
        hostArchitecture() == "arm64" ? "mac-os-arm64" : "mac-os-x64"
    }

    public var mappedJavaRealArchitecture: String {
        switch javaRealArchitecture {
        case "amd64", "x64": return "x86_64"
        case "i386", "i686", "x86": return "x86"
        case "aarch64", "arm64": return "arm64"
        case "arm", "armhf": return "arm32"
        default: return javaRealArchitecture
        }
    }

    public var classifier: String {
        "\(system)-\(mappedJavaRealArchitecture)"
    }

    public var isLegacyArch: Bool {
        let mapped = mappedJavaRealArchitecture
        return mapped == "x86_64" || mapped == "x86"
    }

    /// Exact match semantics from PrismLauncher's `RuntimeContext::classifierMatches`.
    public func classifierMatches(_ target: String) -> Bool {
        if target == classifier {
            return true
        }
        if isLegacyArch && target == system {
            return true
        }
        return false
    }
}

public struct GradleSpecifier: Sendable, Equatable, Hashable {
    public let group: String
    public let artifact: String
    public let version: String
    public let classifier: String?
    public let ext: String

    public init?(raw: String) {
        let extParts = raw.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let ext = extParts.count == 2 ? String(extParts[1]) : "jar"
        let mainParts = extParts[0].split(separator: ":", omittingEmptySubsequences: false)
        guard mainParts.count >= 3 else { return nil }
        self.group = String(mainParts[0])
        self.artifact = String(mainParts[1])
        self.version = String(mainParts[2])
        self.classifier = mainParts.count >= 4 && !mainParts[3].isEmpty ? String(mainParts[3]) : nil
        self.ext = ext
    }

    public var artifactPrefix: String {
        "\(group):\(artifact)" + (classifier.map { ":\($0)" } ?? "")
    }

    public var fileName: String {
        if let classifier, !classifier.isEmpty {
            return "\(artifact)-\(version)-\(classifier).\(ext)"
        }
        return "\(artifact)-\(version).\(ext)"
    }

    public var relativePath: String {
        let groupPath = group.replacingOccurrences(of: ".", with: "/")
        return "\(groupPath)/\(artifact)/\(version)/\(fileName)"
    }

    public func relativePath(withClassifier overrideClassifier: String) -> String {
        let groupPath = group.replacingOccurrences(of: ".", with: "/")
        let name = "\(artifact)-\(version)-\(overrideClassifier).\(ext)"
        return "\(groupPath)/\(artifact)/\(version)/\(name)"
    }
}
