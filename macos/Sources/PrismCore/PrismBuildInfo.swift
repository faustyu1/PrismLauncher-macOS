import Foundation

public enum PrismBuildInfo: Sendable {
    public static let appName = "Prism Launcher"
    public static let bundleIdentifier = "org.prismlauncher.PrismLauncher"
    public static let version = "12.0.0"
    public static let userAgent = "PrismLauncher/\(version) (macOS; SwiftUI)"
    public static let metaBaseURL = URL(string: "https://meta.prismlauncher.org/v1/")!
    public static let modrinthAPIBaseURL = URL(string: "https://api.modrinth.com/v2")!
    public static let curseForgeAPIBaseURL = URL(string: "https://api.curseforge.com/v1")!
    public static let msaClientID = "c36a9fb6-4f2a-41ff-90bd-ae7cc92031eb"
    public static let defaultCurseForgeAPIKey = "$2a$10$wuAJuNZuted3NORVmpgUC.m8sI.pv1tOPKZyBgLFGjxFp/br0lZCC"
    public static let newsRSSURL = URL(string: "https://prismlauncher.org/feed/feed.xml")!
    public static let appcastURL = URL(string: "https://prismlauncher.org/feed/appcast.xml")!
}
