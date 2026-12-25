import Foundation
import Observation

public struct MinecraftInstance: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let directory: URL
    public var config: INIFile
    public var packProfile: PackProfile
    public var group: String?

    public init(id: String, directory: URL, config: INIFile, packProfile: PackProfile, group: String? = nil) {
        self.id = id
        self.directory = directory.standardizedFileURL
        self.config = config
        self.packProfile = packProfile
        self.group = group
    }

    public var configFileURL: URL { directory.appendingPathComponent("instance.cfg") }
    public var packProfileURL: URL { directory.appendingPathComponent("mmc-pack.json") }
    public var patchesDir: URL { directory.appendingPathComponent("patches", isDirectory: true) }
    public var nativesDir: URL { directory.appendingPathComponent("natives", isDirectory: true) }

    /// Resolves `minecraft/` or `.minecraft/` game root, matching PrismLauncher's `MinecraftInstance::gameRoot()`.
    public var gameRoot: URL {
        let dotMC = directory.appendingPathComponent(".minecraft", isDirectory: true)
        let plainMC = directory.appendingPathComponent("minecraft", isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: dotMC.path) && !fm.fileExists(atPath: plainMC.path) {
            return dotMC
        }
        return plainMC
    }

    public var modsDir: URL { gameRoot.appendingPathComponent("mods", isDirectory: true) }
    public var resourcePacksDir: URL { gameRoot.appendingPathComponent("resourcepacks", isDirectory: true) }
    public var shaderPacksDir: URL { gameRoot.appendingPathComponent("shaderpacks", isDirectory: true) }
    public var dataPacksDir: URL { gameRoot.appendingPathComponent("datapacks", isDirectory: true) }
    public var savesDir: URL { gameRoot.appendingPathComponent("saves", isDirectory: true) }
    public var screenshotsDir: URL { gameRoot.appendingPathComponent("screenshots", isDirectory: true) }
    public var logsDir: URL { gameRoot.appendingPathComponent("logs", isDirectory: true) }
    public var serversDatURL: URL { gameRoot.appendingPathComponent("servers.dat") }

    public var name: String {
        get {
            let raw = config.string("name")
            return raw.isEmpty ? id : raw
        }
        set { config.set("name", newValue) }
    }

    public var iconKey: String {
        get { config.string("iconKey", default: "default") }
        set { config.set("iconKey", newValue) }
    }

    public var notes: String {
        get { config.string("notes") }
        set { config.set("notes", newValue) }
    }

    public var lastLaunchTime: Date? {
        get {
            let ms = config.int64("lastLaunchTime", default: 0)
            return ms > 0 ? Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0) : nil
        }
        set {
            if let date = newValue {
                config.set("lastLaunchTime", Int64(date.timeIntervalSince1970 * 1000.0))
            } else {
                config.remove("lastLaunchTime")
            }
        }
    }

    public var totalTimePlayed: TimeInterval {
        get { TimeInterval(config.int64("totalTimePlayed", default: 0)) }
        set { config.set("totalTimePlayed", Int64(newValue)) }
    }

    public var lastTimePlayed: TimeInterval {
        get { TimeInterval(config.int64("lastTimePlayed", default: 0)) }
        set { config.set("lastTimePlayed", Int64(newValue)) }
    }

    public var minecraftVersion: String {
        let fromPack = packProfile.minecraftVersion
        if !fromPack.isEmpty { return fromPack }
        return config.string("IntendedVersion")
    }

    public var modLoader: ModLoaderType {
        packProfile.primaryModLoader
    }

    public var managedPackType: String {
        get { config.string("ManagedPackType") }
        set { config.set("ManagedPackType", newValue) }
    }

    public var managedPackID: String {
        get { config.string("ManagedPackID") }
        set { config.set("ManagedPackID", newValue) }
    }

    public var managedPackName: String {
        get { config.string("ManagedPackName") }
        set { config.set("ManagedPackName", newValue) }
    }

    public var managedPackVersionID: String {
        get { config.string("ManagedPackVersionID") }
        set { config.set("ManagedPackVersionID", newValue) }
    }

    public var managedPackVersionName: String {
        get { config.string("ManagedPackVersionName") }
        set { config.set("ManagedPackVersionName", newValue) }
    }

    public var isManagedPack: Bool {
        config.bool("ManagedPack", default: false) || !managedPackType.isEmpty
    }

    // Per-instance override accessors
    public var overrideJavaLocation: Bool {
        get { config.bool("OverrideJavaLocation", default: false) }
        set { config.set("OverrideJavaLocation", newValue) }
    }

    public var javaPath: String {
        get { config.string("JavaPath") }
        set { config.set("JavaPath", newValue) }
    }

    public var overrideMemory: Bool {
        get { config.bool("OverrideMemory", default: false) }
        set { config.set("OverrideMemory", newValue) }
    }

    public var minMemAlloc: Int {
        get { config.int("MinMemAlloc", default: 512) }
        set { config.set("MinMemAlloc", newValue) }
    }

    public var maxMemAlloc: Int {
        get { config.int("MaxMemAlloc", default: 4096) }
        set { config.set("MaxMemAlloc", newValue) }
    }

    public var overrideJavaArgs: Bool {
        get { config.bool("OverrideJavaArgs", default: false) }
        set { config.set("OverrideJavaArgs", newValue) }
    }

    public var jvmArgs: String {
        get { config.string("JvmArgs") }
        set { config.set("JvmArgs", newValue) }
    }

    public var overrideWindow: Bool {
        get { config.bool("OverrideWindow", default: false) }
        set { config.set("OverrideWindow", newValue) }
    }

    public var windowWidth: Int {
        get { config.int("MinecraftWinWidth", default: 854) }
        set { config.set("MinecraftWinWidth", newValue) }
    }

    public var windowHeight: Int {
        get { config.int("MinecraftWinHeight", default: 480) }
        set { config.set("MinecraftWinHeight", newValue) }
    }

    public var launchMaximized: Bool {
        get { config.bool("LaunchMaximized", default: false) }
        set { config.set("LaunchMaximized", newValue) }
    }

    public var overrideCommands: Bool {
        get { config.bool("OverrideCommands", default: false) }
        set { config.set("OverrideCommands", newValue) }
    }

    public var preLaunchCommand: String {
        get { config.string("PreLaunchCommand") }
        set { config.set("PreLaunchCommand", newValue) }
    }

    public var wrapperCommand: String {
        get { config.string("WrapperCommand") }
        set { config.set("WrapperCommand", newValue) }
    }

    public var postExitCommand: String {
        get { config.string("PostExitCommand") }
        set { config.set("PostExitCommand", newValue) }
    }

    public var overrideEnv: Bool {
        get { config.bool("OverrideEnv", default: false) }
        set { config.set("OverrideEnv", newValue) }
    }

    public var envJSON: String {
        get { config.string("Env") }
        set { config.set("Env", newValue) }
    }

    public var customEnvironmentVariables: [String: String] {
        guard !envJSON.isEmpty,
              let data = envJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var out: [String: String] = [:]
        for (k, v) in dict {
            out[k] = String(describing: v)
        }
        return out
    }

    public func save() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try config.save(to: configFileURL)
        try packProfile.save(to: packProfileURL)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

public struct TrashedInstanceRecord: Sendable {
    public let id: String
    public let originalURL: URL
    public let trashedURL: URL
    public let group: String?
}

@MainActor
@Observable
public final class InstanceStore {
    public let paths: PrismPaths
    public private(set) var instances: [MinecraftInstance] = []
    public private(set) var groupsFile: InstanceGroupsFile = InstanceGroupsFile()
    public private(set) var trashHistory: [TrashedInstanceRecord] = []

    public init(paths: PrismPaths) {
        self.paths = paths
        reload()
    }

    public var allGroupNames: [String] {
        groupsFile.groups.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    public var canUndoTrash: Bool { !trashHistory.isEmpty }

    public func reload() {
        let fm = FileManager.default
        if fm.fileExists(atPath: paths.instGroupsFile.path),
           let loaded = try? InstanceGroupsFile.load(from: paths.instGroupsFile) {
            groupsFile = loaded
        } else if fm.fileExists(atPath: paths.legacyInstGroupsFile.path),
                  let loaded = try? InstanceGroupsFile.load(from: paths.legacyInstGroupsFile) {
            groupsFile = loaded
        } else {
            groupsFile = InstanceGroupsFile()
        }

        guard let entries = try? fm.contentsOfDirectory(
            at: paths.instancesDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            instances = []
            return
        }

        var loaded: [MinecraftInstance] = []
        for entry in entries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let cfgURL = entry.appendingPathComponent("instance.cfg")
            guard fm.fileExists(atPath: cfgURL.path) else { continue }
            guard let config = try? INIFile.load(from: cfgURL) else { continue }

            let instType = config.string("InstanceType")
            if !instType.isEmpty && instType != "OneSix" {
                continue
            }

            let packURL = entry.appendingPathComponent("mmc-pack.json")
            let profile = (try? PackProfile.load(from: packURL)) ?? PackProfile()
            let id = entry.lastPathComponent
            let group = groupsFile.groupName(for: id)
            loaded.append(MinecraftInstance(id: id, directory: entry, config: config, packProfile: profile, group: group))
        }

        instances = loaded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func instance(id: String) -> MinecraftInstance? {
        instances.first { $0.id == id }
    }

    @discardableResult
    public func createInstance(
        name: String,
        minecraftVersion: String,
        modLoader: ModLoaderType = .vanilla,
        modLoaderVersion: String? = nil,
        iconKey: String = "default",
        group: String? = nil
    ) throws -> MinecraftInstance {
        try paths.ensureDirectoriesExist()
        let folderID = uniqueFolderID(for: name)
        let dir = paths.instancesDir.appendingPathComponent(folderID, isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("minecraft", isDirectory: true), withIntermediateDirectories: true)

        var cfg = INIFile(entries: [
            "ConfigVersion": "1.3",
            "InstanceType": "OneSix",
            "name": name,
            "iconKey": iconKey
        ])
        cfg.set("notes", "")

        var components: [PackComponent] = [
            PackComponent(
                uid: "net.minecraft",
                version: minecraftVersion,
                important: true,
                cachedName: "Minecraft",
                cachedVersion: minecraftVersion
            )
        ]

        if let loaderUID = modLoader.metaUID, let loaderVer = modLoaderVersion, !loaderVer.isEmpty {
            if modLoader == .fabric {
                components.append(PackComponent(
                    uid: "net.fabricmc.intermediary",
                    version: minecraftVersion,
                    dependencyOnly: true,
                    cachedName: "Intermediary Mappings",
                    cachedVersion: minecraftVersion
                ))
            }
            components.append(PackComponent(
                uid: loaderUID,
                version: loaderVer,
                cachedName: modLoader.displayName,
                cachedVersion: loaderVer
            ))
        }

        let profile = PackProfile(formatVersion: 1, components: components)
        let instance = MinecraftInstance(id: folderID, directory: dir, config: cfg, packProfile: profile, group: group)
        try instance.save()

        if let group, !group.isEmpty {
            groupsFile.setGroup(group, for: folderID)
            try saveGroups()
        }

        reload()
        return self.instance(id: folderID) ?? instance
    }

    public func updateInstance(_ updated: MinecraftInstance) throws {
        try updated.save()
        if let idx = instances.firstIndex(where: { $0.id == updated.id }) {
            instances[idx] = updated
        } else {
            reload()
        }
    }

    public func renameInstance(id: String, to newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var inst = instance(id: id) else { return }
        inst.name = trimmed
        try updateInstance(inst)
    }

    public func setGroup(_ group: String?, for instanceID: String) throws {
        groupsFile.setGroup(group, for: instanceID)
        try saveGroups()
        if let idx = instances.firstIndex(where: { $0.id == instanceID }) {
            instances[idx].group = group?.isEmpty == true ? nil : group
        }
    }

    public func renameGroup(from oldName: String, to newName: String) throws {
        groupsFile.renameGroup(from: oldName, to: newName)
        try saveGroups()
        reload()
    }

    public func deleteGroup(_ name: String) throws {
        groupsFile.deleteGroup(name)
        try saveGroups()
        reload()
    }

    public func trashInstance(id: String) throws {
        guard let inst = instance(id: id) else { return }
        var trashedNSURL: NSURL?
        try FileManager.default.trashItem(at: inst.directory, resultingItemURL: &trashedNSURL)
        if let trashedURL = trashedNSURL as URL? {
            trashHistory.append(TrashedInstanceRecord(
                id: inst.id,
                originalURL: inst.directory,
                trashedURL: trashedURL,
                group: inst.group
            ))
        }
        groupsFile.setGroup(nil, for: id)
        try? saveGroups()
        reload()
    }

    @discardableResult
    public func undoLastTrash() throws -> Bool {
        guard let record = trashHistory.popLast() else { return false }
        try FileManager.default.moveItem(at: record.trashedURL, to: record.originalURL)
        if let group = record.group {
            groupsFile.setGroup(group, for: record.id)
            try? saveGroups()
        }
        reload()
        return true
    }

    public func copyInstance(
        id: String,
        newName: String,
        newGroup: String? = nil,
        includeSaves: Bool = true,
        includeScreenshots: Bool = true,
        includeLogs: Bool = false
    ) throws -> MinecraftInstance {
        guard let source = instance(id: id) else {
            throw NSError(domain: "PrismCore.InstanceStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "Source instance not found"])
        }
        let newID = uniqueFolderID(for: newName)
        let destDir = paths.instancesDir.appendingPathComponent(newID, isDirectory: true)
        let fm = FileManager.default
        try fm.copyItem(at: source.directory, to: destDir)

        let gameFolderName = fm.fileExists(atPath: destDir.appendingPathComponent(".minecraft").path) ? ".minecraft" : "minecraft"
        let destGame = destDir.appendingPathComponent(gameFolderName, isDirectory: true)
        if !includeSaves {
            try? fm.removeItem(at: destGame.appendingPathComponent("saves"))
        }
        if !includeScreenshots {
            try? fm.removeItem(at: destGame.appendingPathComponent("screenshots"))
        }
        if !includeLogs {
            try? fm.removeItem(at: destGame.appendingPathComponent("logs"))
            try? fm.removeItem(at: destGame.appendingPathComponent("crash-reports"))
        }
        try? fm.removeItem(at: destDir.appendingPathComponent("natives"))

        var newInst = source
        newInst = MinecraftInstance(
            id: newID,
            directory: destDir,
            config: source.config,
            packProfile: source.packProfile,
            group: newGroup ?? source.group
        )
        newInst.name = newName
        newInst.lastLaunchTime = nil
        newInst.totalTimePlayed = 0
        newInst.lastTimePlayed = 0
        try newInst.save()

        if let grp = newGroup ?? source.group, !grp.isEmpty {
            groupsFile.setGroup(grp, for: newID)
            try saveGroups()
        }
        reload()
        return instance(id: newID) ?? newInst
    }

    public func recordPlaySession(id: String, startedAt: Date, duration: TimeInterval) {
        guard var inst = instance(id: id) else { return }
        inst.lastLaunchTime = startedAt
        inst.lastTimePlayed = duration
        inst.totalTimePlayed += max(0, duration)
        try? updateInstance(inst)
    }

    private func saveGroups() throws {
        try groupsFile.save(to: paths.instGroupsFile)
    }

    private func uniqueFolderID(for name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._-"))
        let sanitized = name.unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "_" }
            .reduce(into: "") { $0.append($1) }
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        let base = sanitized.isEmpty ? "Instance" : sanitized
        let fm = FileManager.default
        var candidate = base
        var counter = 1
        while fm.fileExists(atPath: paths.instancesDir.appendingPathComponent(candidate).path) {
            candidate = "\(base) (\(counter))"
            counter += 1
        }
        return candidate
    }
}
