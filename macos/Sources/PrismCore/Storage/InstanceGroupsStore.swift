import Foundation

public struct InstanceGroupEntry: Codable, Sendable, Equatable {
    public var hidden: Bool
    public var icon: String
    public var instances: [String]

    public init(hidden: Bool = false, icon: String = "", instances: [String] = []) {
        self.hidden = hidden
        self.icon = icon
        self.instances = instances
    }

    enum CodingKeys: String, CodingKey {
        case hidden
        case icon
        case instances
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.hidden = (try? container.decode(Bool.self, forKey: .hidden)) ?? false
        self.icon = (try? container.decode(String.self, forKey: .icon)) ?? ""
        self.instances = (try? container.decode([String].self, forKey: .instances)) ?? []
    }
}

public struct InstanceGroupsFile: Codable, Sendable, Equatable {
    public var formatVersion: String
    public var groups: [String: InstanceGroupEntry]

    public init(formatVersion: String = "1", groups: [String: InstanceGroupEntry] = [:]) {
        self.formatVersion = formatVersion
        self.groups = groups
    }

    public static func load(from url: URL) throws -> InstanceGroupsFile {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(InstanceGroupsFile.self, from: data)
    }

    public func save(to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }

    public func groupName(for instanceID: String) -> String? {
        for (name, entry) in groups {
            if entry.instances.contains(instanceID) {
                return name
            }
        }
        return nil
    }

    public mutating func setGroup(_ groupName: String?, for instanceID: String) {
        // Remove from existing groups first
        for key in Array(groups.keys) {
            groups[key]?.instances.removeAll { $0 == instanceID }
            if groups[key]?.instances.isEmpty == true {
                groups.removeValue(forKey: key)
            }
        }
        guard let groupName, !groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        var entry = groups[groupName] ?? InstanceGroupEntry()
        if !entry.instances.contains(instanceID) {
            entry.instances.append(instanceID)
            entry.instances.sort()
        }
        groups[groupName] = entry
    }

    public mutating func renameGroup(from oldName: String, to newName: String) {
        guard oldName != newName, !newName.isEmpty, let entry = groups.removeValue(forKey: oldName) else {
            return
        }
        if var existing = groups[newName] {
            let merged = Array(Set(existing.instances + entry.instances)).sorted()
            existing.instances = merged
            groups[newName] = existing
        } else {
            groups[newName] = entry
        }
    }

    public mutating func deleteGroup(_ name: String) {
        groups.removeValue(forKey: name)
    }

    public mutating func setHidden(_ hidden: Bool, for groupName: String) {
        groups[groupName]?.hidden = hidden
    }
}
