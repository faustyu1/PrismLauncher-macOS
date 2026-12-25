import Foundation

/// Parser and serializer compatible with Prism Launcher's `INIFile` (`QSettings::IniFormat`, ConfigVersion 1.3).
public struct INIFile: Sendable, Equatable {
    public private(set) var entries: [String: String] = [:]

    public init(entries: [String: String] = [:]) {
        self.entries = entries
    }

    public static func load(from url: URL) throws -> INIFile {
        let data = try Data(contentsOf: url)
        let content = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return parse(content)
    }

    public static func parse(_ text: String) -> INIFile {
        var result: [String: String] = [:]
        var currentSection = "General"

        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for rawLineSub in lines {
            let trimmed = rawLineSub.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") {
                continue
            }
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                let section = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                currentSection = section.isEmpty ? "General" : unescapeSection(section)
                continue
            }

            // Strip unescaped inline comments only if legacy format without ConfigVersion
            guard let eqIndex = findUnescapedEquals(in: trimmed) else {
                continue
            }

            let rawKey = trimmed[..<eqIndex].trimmingCharacters(in: .whitespaces)
            let rawValue = trimmed[trimmed.index(after: eqIndex)...].trimmingCharacters(in: .whitespaces)

            let unescapedKey = unescapeKey(rawKey)
            let fullKey: String
            if currentSection == "General" || unescapedKey.contains("/") {
                fullKey = unescapedKey
            } else {
                fullKey = "\(currentSection)/\(unescapedKey)"
            }

            result[fullKey] = parseValue(rawValue)
        }

        if result["ConfigVersion"] == nil {
            result["ConfigVersion"] = "1.3"
        }
        return INIFile(entries: result)
    }

    public func serialize() -> String {
        var copy = entries
        if copy["ConfigVersion"] == nil {
            copy["ConfigVersion"] = "1.3"
        }

        var generalKeys: [(String, String)] = []
        var sectioned: [String: [(String, String)]] = [:]

        for (key, value) in copy {
            if let slashIdx = key.firstIndex(of: "/") {
                let section = String(key[..<slashIdx])
                let subKey = String(key[key.index(after: slashIdx)...])
                sectioned[section, default: []].append((subKey, value))
            } else {
                generalKeys.append((key, value))
            }
        }

        generalKeys.sort { $0.0 < $1.0 }
        var lines: [String] = []
        if !generalKeys.isEmpty {
            lines.append("[General]")
            for (k, v) in generalKeys {
                lines.append("\(Self.escapeKey(k))=\(Self.formatValue(v))")
            }
        }

        for section in sectioned.keys.sorted() {
            if !lines.isEmpty {
                lines.append("")
            }
            lines.append("[\(Self.escapeSection(section))]")
            let pairs = (sectioned[section] ?? []).sorted { $0.0 < $1.0 }
            for (k, v) in pairs {
                lines.append("\(Self.escapeKey(k))=\(Self.formatValue(v))")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    public func save(to url: URL, createBackup: Bool = false) throws {
        if createBackup {
            PrismPaths.ensureBackupIfNeeded(for: url)
        }
        let dir = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let data = Data(serialize().utf8)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Subscript & Typed Accessors

    public subscript(key: String) -> String? {
        get { entries[key] }
        set { entries[key] = newValue }
    }

    public func string(_ key: String, default defaultValue: String = "") -> String {
        entries[key] ?? defaultValue
    }

    public func bool(_ key: String, default defaultValue: Bool = false) -> Bool {
        guard let raw = entries[key]?.lowercased() else { return defaultValue }
        switch raw {
        case "true", "1", "yes", "on": return true
        case "false", "0", "no", "off": return false
        default: return defaultValue
        }
    }

    public func int(_ key: String, default defaultValue: Int = 0) -> Int {
        guard let raw = entries[key], let value = Int(raw) else { return defaultValue }
        return value
    }

    public func int64(_ key: String, default defaultValue: Int64 = 0) -> Int64 {
        guard let raw = entries[key], let value = Int64(raw) else { return defaultValue }
        return value
    }

    public mutating func set(_ key: String, _ value: String) {
        entries[key] = value
    }

    public mutating func set(_ key: String, _ value: Bool) {
        entries[key] = value ? "true" : "false"
    }

    public mutating func set(_ key: String, _ value: Int) {
        entries[key] = String(value)
    }

    public mutating func set(_ key: String, _ value: Int64) {
        entries[key] = String(value)
    }

    public mutating func remove(_ key: String) {
        entries.removeValue(forKey: key)
    }

    // MARK: - Escaping Helpers (Qt QSettings::IniFormat compatible)

    private static func findUnescapedEquals(in line: String) -> String.Index? {
        var idx = line.startIndex
        var escaped = false
        while idx < line.endIndex {
            let ch = line[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "=" {
                return idx
            }
            idx = line.index(after: idx)
        }
        return nil
    }

    private static func parseValue(_ raw: String) -> String {
        var value = raw
        if value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"") {
            value = String(value.dropFirst().dropLast())
            return unescapeQuoted(value)
        }
        return unescapePlain(value)
    }

    private static func unescapeQuoted(_ s: String) -> String {
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch == "\\" {
                let next = s.index(after: i)
                if next < s.endIndex {
                    let esc = s[next]
                    switch esc {
                    case "n": out.append("\n"); i = s.index(after: next)
                    case "r": out.append("\r"); i = s.index(after: next)
                    case "t": out.append("\t"); i = s.index(after: next)
                    case "\"": out.append("\""); i = s.index(after: next)
                    case "\\": out.append("\\"); i = s.index(after: next)
                    case "x":
                        // Qt hex escape \xXXXX or \xXX
                        let hexStart = s.index(after: next)
                        var hexEnd = hexStart
                        var count = 0
                        while hexEnd < s.endIndex && count < 4 && s[hexEnd].isHexDigit {
                            hexEnd = s.index(after: hexEnd)
                            count += 1
                        }
                        if count > 0, let scalarVal = UInt32(s[hexStart..<hexEnd], radix: 16), let scalar = UnicodeScalar(scalarVal) {
                            out.append(Character(scalar))
                            i = hexEnd
                        } else {
                            out.append("x")
                            i = hexStart
                        }
                    default:
                        out.append(esc)
                        i = s.index(after: next)
                    }
                    continue
                }
            }
            out.append(ch)
            i = s.index(after: i)
        }
        return out
    }

    private static func unescapePlain(_ s: String) -> String {
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch == "\\" {
                let next = s.index(after: i)
                if next < s.endIndex {
                    let esc = s[next]
                    switch esc {
                    case "n": out.append("\n")
                    case "r": out.append("\r")
                    case "t": out.append("\t")
                    case "#": out.append("#")
                    case "\\": out.append("\\")
                    default: out.append(esc)
                    }
                    i = s.index(after: next)
                    continue
                }
            }
            out.append(ch)
            i = s.index(after: i)
        }
        return out
    }

    private static func unescapeKey(_ key: String) -> String {
        key.replacingOccurrences(of: "%2F", with: "/")
            .replacingOccurrences(of: "%20", with: " ")
            .replacingOccurrences(of: "%3D", with: "=")
            .replacingOccurrences(of: "%25", with: "%")
    }

    private static func escapeKey(_ key: String) -> String {
        var out = ""
        for ch in key {
            switch ch {
            case "=": out.append("%3D")
            case "%": out.append("%25")
            default: out.append(ch)
            }
        }
        return out
    }

    private static func unescapeSection(_ section: String) -> String {
        section.replacingOccurrences(of: "%5B", with: "[")
            .replacingOccurrences(of: "%5D", with: "]")
            .replacingOccurrences(of: "%25", with: "%")
    }

    private static func escapeSection(_ section: String) -> String {
        section.replacingOccurrences(of: "%", with: "%25")
            .replacingOccurrences(of: "[", with: "%5B")
            .replacingOccurrences(of: "]", with: "%5D")
    }

    private static func formatValue(_ value: String) -> String {
        let needsQuoting = value.contains(";")
            || value.contains("=")
            || value.contains(",")
            || value.contains("#")
            || value.contains("\n")
            || value.contains("\r")
            || value.contains("\t")
            || value.contains("\"")
            || value.contains("\\")
            || value.hasPrefix(" ")
            || value.hasSuffix(" ")

        guard needsQuoting else { return value }

        var escaped = "\""
        for ch in value {
            switch ch {
            case "\\": escaped.append("\\\\")
            case "\"": escaped.append("\\\"")
            case "\n": escaped.append("\\n")
            case "\r": escaped.append("\\r")
            case "\t": escaped.append("\\t")
            default: escaped.append(ch)
            }
        }
        escaped.append("\"")
        return escaped
    }
}
