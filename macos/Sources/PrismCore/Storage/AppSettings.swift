import Foundation
import Observation

@MainActor
@Observable
public final class AppSettings {
    public let paths: PrismPaths
    public private(set) var ini: INIFile

    public init(paths: PrismPaths) {
        self.paths = paths
        if FileManager.default.fileExists(atPath: paths.configFile.path),
           let loaded = try? INIFile.load(from: paths.configFile) {
            self.ini = loaded
        } else {
            self.ini = INIFile(entries: Self.defaultEntries())
        }
    }

    public static func defaultEntries() -> [String: String] {
        let totalRAMMiB = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
        let defaultMaxMem = totalRAMMiB < 6144 ? max(512, Int(Double(totalRAMMiB) / 1.5)) : 4096
        return [
            "ConfigVersion": "1.3",
            "MinMemAlloc": "512",
            "MaxMemAlloc": String(defaultMaxMem),
            "MinecraftWinWidth": "854",
            "MinecraftWinHeight": "480",
            "LaunchMaximized": "false",
            "ShowConsole": "false",
            "ShowConsoleOnError": "true",
            "AutoCloseConsole": "false",
            "CloseAfterLaunch": "false",
            "QuitAfterGameStop": "false",
            "AutomaticJavaSwitch": "true",
            "AutomaticJavaDownload": "false",
            "AutoDetectJava": "true",
            "UseNativeOpenAL": "false",
            "UseNativeGLFW": "false",
            "UseNativeSDL": "false",
            "NumberOfConcurrentDownloads": "6",
            "NumberOfConcurrentTasks": "10",
            "NetworkTimeout": "60",
            "Language": "en_US",
            "SetupWizardDone": "false",
            "ShowNews": "true",
            "ShowMenuBarExtra": "true",
            "GlassAccentStyle": "system",
            "CatPackEnabled": "false",
            "SelectedCatPack": "kitteh",
            "AutoCheckUpdates": "true",
            "ProxyType": "None",
            "ProxyAddr": "127.0.0.1",
            "ProxyPort": "8080",
            "PastebinType": "0"
        ]
    }

    public func save() {
        try? ini.save(to: paths.configFile, createBackup: true)
    }

    public func reload() {
        if let loaded = try? INIFile.load(from: paths.configFile) {
            self.ini = loaded
        }
    }

    // MARK: - Typed Properties

    public var javaPath: String {
        get { ini.string("JavaPath") }
        set { ini.set("JavaPath", newValue); save() }
    }

    public var minMemAlloc: Int {
        get { ini.int("MinMemAlloc", default: 512) }
        set { ini.set("MinMemAlloc", newValue); save() }
    }

    public var maxMemAlloc: Int {
        get { ini.int("MaxMemAlloc", default: 4096) }
        set { ini.set("MaxMemAlloc", newValue); save() }
    }

    public var jvmArgs: String {
        get { ini.string("JvmArgs") }
        set { ini.set("JvmArgs", newValue); save() }
    }

    public var minecraftWinWidth: Int {
        get { ini.int("MinecraftWinWidth", default: 854) }
        set { ini.set("MinecraftWinWidth", newValue); save() }
    }

    public var minecraftWinHeight: Int {
        get { ini.int("MinecraftWinHeight", default: 480) }
        set { ini.set("MinecraftWinHeight", newValue); save() }
    }

    public var launchMaximized: Bool {
        get { ini.bool("LaunchMaximized", default: false) }
        set { ini.set("LaunchMaximized", newValue); save() }
    }

    public var showConsole: Bool {
        get { ini.bool("ShowConsole", default: false) }
        set { ini.set("ShowConsole", newValue); save() }
    }

    public var showConsoleOnError: Bool {
        get { ini.bool("ShowConsoleOnError", default: true) }
        set { ini.set("ShowConsoleOnError", newValue); save() }
    }

    public var autoCloseConsole: Bool {
        get { ini.bool("AutoCloseConsole", default: false) }
        set { ini.set("AutoCloseConsole", newValue); save() }
    }

    public var closeAfterLaunch: Bool {
        get { ini.bool("CloseAfterLaunch", default: false) }
        set { ini.set("CloseAfterLaunch", newValue); save() }
    }

    public var automaticJavaSwitch: Bool {
        get { ini.bool("AutomaticJavaSwitch", default: true) }
        set { ini.set("AutomaticJavaSwitch", newValue); save() }
    }

    public var automaticJavaDownload: Bool {
        get { ini.bool("AutomaticJavaDownload", default: false) }
        set { ini.set("AutomaticJavaDownload", newValue); save() }
    }

    public var useNativeGLFW: Bool {
        get { ini.bool("UseNativeGLFW", default: false) }
        set { ini.set("UseNativeGLFW", newValue); save() }
    }

    public var useNativeOpenAL: Bool {
        get { ini.bool("UseNativeOpenAL", default: false) }
        set { ini.set("UseNativeOpenAL", newValue); save() }
    }

    public var useNativeSDL: Bool {
        get { ini.bool("UseNativeSDL", default: false) }
        set { ini.set("UseNativeSDL", newValue); save() }
    }

    public var customGLFWPath: String {
        get { ini.string("CustomGLFWPath") }
        set { ini.set("CustomGLFWPath", newValue); save() }
    }

    public var customOpenALPath: String {
        get { ini.string("CustomOpenALPath") }
        set { ini.set("CustomOpenALPath", newValue); save() }
    }

    public var customSDLPath: String {
        get { ini.string("CustomSDLPath") }
        set { ini.set("CustomSDLPath", newValue); save() }
    }

    public var concurrentDownloads: Int {
        get { max(1, min(32, ini.int("NumberOfConcurrentDownloads", default: 6))) }
        set { ini.set("NumberOfConcurrentDownloads", newValue); save() }
    }

    public var customCurseForgeAPIKey: String {
        get { ini.string("FlameKeyOverride") }
        set { ini.set("FlameKeyOverride", newValue); save() }
    }

    public var effectiveCurseForgeAPIKey: String {
        let custom = customCurseForgeAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? PrismBuildInfo.defaultCurseForgeAPIKey : custom
    }

    public var customModrinthToken: String {
        get { ini.string("ModrinthToken") }
        set { ini.set("ModrinthToken", newValue); save() }
    }

    public var customMSAClientID: String {
        get { ini.string("MSAClientIDOverride") }
        set { ini.set("MSAClientIDOverride", newValue); save() }
    }

    public var effectiveMSAClientID: String {
        let custom = customMSAClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? PrismBuildInfo.msaClientID : custom
    }

    public var setupWizardDone: Bool {
        get { ini.bool("SetupWizardDone", default: false) }
        set { ini.set("SetupWizardDone", newValue); save() }
    }

    public var showNews: Bool {
        get { ini.bool("ShowNews", default: true) }
        set { ini.set("ShowNews", newValue); save() }
    }

    public var showMenuBarExtra: Bool {
        get { ini.bool("ShowMenuBarExtra", default: true) }
        set { ini.set("ShowMenuBarExtra", newValue); save() }
    }

    public var glassAccentStyle: String {
        get { ini.string("GlassAccentStyle", default: "system") }
        set { ini.set("GlassAccentStyle", newValue); save() }
    }

    public var catPackEnabled: Bool {
        get { ini.bool("CatPackEnabled", default: false) }
        set { ini.set("CatPackEnabled", newValue); save() }
    }

    public var autoCheckUpdates: Bool {
        get { ini.bool("AutoCheckUpdates", default: true) }
        set { ini.set("AutoCheckUpdates", newValue); save() }
    }

    public var preLaunchCommand: String {
        get { ini.string("PreLaunchCommand") }
        set { ini.set("PreLaunchCommand", newValue); save() }
    }

    public var wrapperCommand: String {
        get { ini.string("WrapperCommand") }
        set { ini.set("WrapperCommand", newValue); save() }
    }

    public var postExitCommand: String {
        get { ini.string("PostExitCommand") }
        set { ini.set("PostExitCommand", newValue); save() }
    }

    public var proxyType: String {
        get { ini.string("ProxyType", default: "None") }
        set { ini.set("ProxyType", newValue); save() }
    }

    public var proxyAddr: String {
        get { ini.string("ProxyAddr", default: "127.0.0.1") }
        set { ini.set("ProxyAddr", newValue); save() }
    }

    public var proxyPort: Int {
        get { ini.int("ProxyPort", default: 8080) }
        set { ini.set("ProxyPort", newValue); save() }
    }
}
