import Foundation
import zlib

/// Scans instance resource folders (mods, resourcepacks, shaderpacks, datapacks), parses JAR/ZIP metadata,
/// toggles `.disabled` state, and imports/exports `.mrpack`, CurseForge `.zip`, and Prism `.zip` archives.
public enum ResourceScanner {
    private final class MetadataBox: NSObject {
        let meta: ParsedModMetadata?
        init(_ meta: ParsedModMetadata?) { self.meta = meta }
    }

    private nonisolated(unsafe) static let metadataCache: NSCache<NSString, MetadataBox> = {
        let c = NSCache<NSString, MetadataBox>()
        c.countLimit = 4096
        return c
    }()

    /// Fast O(index) lookup of installed Modrinth/CurseForge project IDs from `.index/*.pw.toml`
    /// without scanning or opening any `.jar`/`.zip` files.
    public static func installedProjectIDs(kind: ResourceKind, in instance: MinecraftInstance) -> Set<String> {
        let dir = kind.targetDirectory(in: instance)
        let pw = loadPackwizMetadata(in: dir)
        return Set(pw.values.compactMap(\.projectID))
    }

    public static func scanAsync(kind: ResourceKind, in instance: MinecraftInstance) async -> [LocalResourceItem] {
        await Task.detached(priority: .userInitiated) {
            scan(kind: kind, in: instance)
        }.value
    }

    public static func scan(kind: ResourceKind, in instance: MinecraftInstance) -> [LocalResourceItem] {
        let dir = kind.targetDirectory(in: instance)
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let pwMetadata = loadPackwizMetadata(in: dir)

        var items: [LocalResourceItem] = []
        items.reserveCapacity(entries.count)
        for url in entries {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey])
            let isDir = values?.isDirectory ?? false
            let name = url.lastPathComponent
            if name == ".index" { continue }

            let isDisabled = name.hasSuffix(".disabled")
            let baseName = isDisabled ? String(name.dropLast(".disabled".count)) : name
            let ext = (baseName as NSString).pathExtension.lowercased()

            let validExtensions: Set<String>
            switch kind {
            case .mod: validExtensions = ["jar", "zip", "litemod", "nilmod"]
            case .resourcePack, .shaderPack, .dataPack: validExtensions = ["zip"]
            case .modpack: validExtensions = ["mrpack", "zip"]
            }
            if !isDir && !validExtensions.contains(ext) { continue }

            let fileSize = Int64(values?.fileSize ?? 0)
            let modDate = values?.contentModificationDate
            let parsedMeta: ParsedModMetadata?
            if !isDir && (ext == "jar" || ext == "zip") {
                let cacheKey = "\(url.path)|\(fileSize)|\(modDate?.timeIntervalSince1970 ?? 0)|\(kind.rawValue)" as NSString
                if let cached = metadataCache.object(forKey: cacheKey) {
                    parsedMeta = cached.meta
                } else {
                    let parsed = parseArchiveMetadata(at: url, kind: kind)
                    metadataCache.setObject(MetadataBox(parsed), forKey: cacheKey)
                    parsedMeta = parsed
                }
            } else {
                parsedMeta = nil
            }
            let pw = pwMetadata[baseName]

            let displayName = parsedMeta?.name.isEmpty == false
                ? parsedMeta!.name
                : (pw?.name.isEmpty == false ? pw!.name : (baseName as NSString).deletingPathExtension)

            items.append(LocalResourceItem(
                fileURL: url,
                fileName: name,
                displayName: displayName,
                version: parsedMeta?.version ?? "",
                authors: parsedMeta?.authors ?? "",
                description: parsedMeta?.description ?? "",
                modID: parsedMeta?.modID,
                kind: kind,
                isEnabled: !isDisabled,
                fileSize: fileSize,
                modifiedDate: modDate,
                provider: pw?.provider,
                remoteProjectID: pw?.projectID,
                remoteVersionID: pw?.versionID
            ))
        }

        return items.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    @discardableResult
    public static func setEnabled(_ enabled: Bool, for item: LocalResourceItem) throws -> URL {
        let currentURL = item.fileURL
        let fileName = currentURL.lastPathComponent
        let targetName: String
        if enabled {
            targetName = fileName.hasSuffix(".disabled") ? String(fileName.dropLast(".disabled".count)) : fileName
        } else {
            targetName = fileName.hasSuffix(".disabled") ? fileName : "\(fileName).disabled"
        }
        guard targetName != fileName else { return currentURL }
        let dest = currentURL.deletingLastPathComponent().appendingPathComponent(targetName)
        try FileManager.default.moveItem(at: currentURL, to: dest)
        return dest
    }

    public static func deleteResource(_ item: LocalResourceItem) throws {
        try FileManager.default.trashItem(at: item.fileURL, resultingItemURL: nil)
    }

    public static func writePackwizMetadata(
        in directory: URL,
        fileName: String,
        displayName: String,
        provider: ModPlatformProvider,
        projectID: String,
        versionID: String,
        sha512: String?
    ) {
        let indexDir = directory.appendingPathComponent(".index", isDirectory: true)
        try? FileManager.default.createDirectory(at: indexDir, withIntermediateDirectories: true)
        let slug = ((fileName as NSString).deletingPathExtension)
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
        let pwURL = indexDir.appendingPathComponent("\(slug).pw.toml")

        var toml = """
        filename = '\(fileName)'
        name = '\(displayName.replacingOccurrences(of: "'", with: ""))'
        side = 'both'

        """
        if let sha512, !sha512.isEmpty {
            toml += """
            [download]
            hash = '\(sha512)'
            hash-format = 'sha512'

            """
        }
        switch provider {
        case .modrinth:
            toml += """
            [update.modrinth]
            mod-id = '\(projectID)'
            version = '\(versionID)'
            """
        case .curseForge:
            toml += """
            [update.curseforge]
            file-id = \(versionID)
            project-id = \(projectID)
            """
        }
        try? Data(toml.utf8).write(to: pwURL, options: .atomic)
    }

    // MARK: - Archive Metadata Parsing (fabric.mod.json, quilt.mod.json, mods.toml, pack.mcmeta)

    public struct ParsedModMetadata: Sendable, Equatable {
        public var modID: String?
        public var name: String
        public var version: String
        public var authors: String
        public var description: String
    }

    public static func parseArchiveMetadata(at url: URL, kind: ResourceKind) -> ParsedModMetadata? {
        if kind == .mod {
            let candidates = [
                "fabric.mod.json",
                "quilt.mod.json",
                "META-INF/neoforge.mods.toml",
                "META-INF/mods.toml",
                "mcmod.info"
            ]
            guard let (matchedName, data) = extractFirstEntry(matching: candidates, fromZip: url) else {
                return nil
            }
            switch matchedName {
            case "fabric.mod.json":
                return parseFabricModJSON(data)
            case "quilt.mod.json":
                return parseQuiltModJSON(data)
            case "META-INF/neoforge.mods.toml", "META-INF/mods.toml":
                return parseForgeModsTOML(String(decoding: data, as: UTF8.self))
            case "mcmod.info":
                return parseMcModInfo(data)
            default:
                return nil
            }
        } else {
            if let (_, data) = extractFirstEntry(matching: ["pack.mcmeta"], fromZip: url),
               let parsed = parsePackMcMeta(data) {
                return parsed
            }
        }
        return nil
    }

    public static func parseFabricModJSON(_ data: Data) -> ParsedModMetadata? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let name = (obj["name"] as? String) ?? (obj["id"] as? String) ?? ""
        let version = (obj["version"] as? String) ?? ""
        let desc = (obj["description"] as? String) ?? ""
        var authorNames: [String] = []
        if let authors = obj["authors"] as? [Any] {
            for a in authors {
                if let s = a as? String {
                    authorNames.append(s)
                } else if let d = a as? [String: Any], let n = d["name"] as? String {
                    authorNames.append(n)
                }
            }
        }
        return ParsedModMetadata(
            modID: obj["id"] as? String,
            name: name,
            version: version,
            authors: authorNames.joined(separator: ", "),
            description: desc
        )
    }

    public static func parseQuiltModJSON(_ data: Data) -> ParsedModMetadata? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let loader = obj["quilt_loader"] as? [String: Any] else { return nil }
        let meta = loader["metadata"] as? [String: Any]
        let name = (meta?["name"] as? String) ?? (loader["id"] as? String) ?? ""
        let version = (loader["version"] as? String) ?? ""
        let desc = (meta?["description"] as? String) ?? ""
        let contributors = (meta?["contributors"] as? [String: Any])?.keys.sorted().joined(separator: ", ") ?? ""
        return ParsedModMetadata(
            modID: loader["id"] as? String,
            name: name,
            version: version,
            authors: contributors,
            description: desc
        )
    }

    public static func parseForgeModsTOML(_ toml: String) -> ParsedModMetadata? {
        var inModsSection = false
        var modID: String?
        var displayName = ""
        var version = ""
        var authors = ""
        var description = ""

        for rawLine in toml.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[[mods]]") {
                if inModsSection && !displayName.isEmpty { break }
                inModsSection = true
                continue
            }
            if line.hasPrefix("[") && !line.hasPrefix("[[mods]]") {
                if inModsSection { break }
                continue
            }
            guard inModsSection, let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            var val = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if let hashIdx = val.firstIndex(of: "#"), !val.hasPrefix("\"") {
                val = val[..<hashIdx].trimmingCharacters(in: .whitespaces)
            }
            val = val.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            switch key {
            case "modId": modID = val
            case "displayName": displayName = val
            case "version": version = val
            case "authors": authors = val
            case "description": description = val
            default: break
            }
        }
        guard !displayName.isEmpty || modID != nil else { return nil }
        return ParsedModMetadata(
            modID: modID,
            name: displayName.isEmpty ? (modID ?? "") : displayName,
            version: version,
            authors: authors,
            description: description
        )
    }

    public static func parseMcModInfo(_ data: Data) -> ParsedModMetadata? {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = arr.first else { return nil }
        let authors = (first["authorList"] as? [String])?.joined(separator: ", ") ?? ""
        return ParsedModMetadata(
            modID: first["modid"] as? String,
            name: (first["name"] as? String) ?? "",
            version: (first["version"] as? String) ?? "",
            authors: authors,
            description: (first["description"] as? String) ?? ""
        )
    }

    public static func parsePackMcMeta(_ data: Data) -> ParsedModMetadata? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pack = obj["pack"] as? [String: Any] else { return nil }
        let desc: String
        if let s = pack["description"] as? String {
            desc = s
        } else if let d = pack["description"] as? [String: Any], let t = d["text"] as? String {
            desc = t
        } else {
            desc = ""
        }
        let format = (pack["pack_format"] as? Int).map { "Format \($0)" } ?? ""
        return ParsedModMetadata(modID: nil, name: "", version: format, authors: "", description: desc)
    }

    // MARK: - Packwiz .index/*.pw.toml Reader

    private struct PWInfo {
        var name: String = ""
        var filename: String = ""
        var provider: ModPlatformProvider?
        var projectID: String?
        var versionID: String?
    }

    private static func loadPackwizMetadata(in directory: URL) -> [String: PWInfo] {
        let indexDir = directory.appendingPathComponent(".index", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: indexDir, includingPropertiesForKeys: nil) else {
            return [:]
        }
        var map: [String: PWInfo] = [:]
        for file in files where file.pathExtension == "toml" {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var info = PWInfo()
            var section = ""
            for rawLine in text.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("[") && line.hasSuffix("]") {
                    section = String(line.dropFirst().dropLast())
                    continue
                }
                guard let eq = line.firstIndex(of: "=") else { continue }
                let key = line[..<eq].trimmingCharacters(in: .whitespaces)
                let val = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if section.isEmpty {
                    if key == "filename" { info.filename = val }
                    else if key == "name" { info.name = val }
                } else if section == "update.modrinth" {
                    info.provider = .modrinth
                    if key == "mod-id" { info.projectID = val }
                    else if key == "version" { info.versionID = val }
                } else if section == "update.curseforge" {
                    info.provider = .curseForge
                    if key == "project-id" { info.projectID = val }
                    else if key == "file-id" { info.versionID = val }
                }
            }
            if !info.filename.isEmpty {
                map[info.filename] = info
            }
        }
        return map
    }

    /// Fast in-process ZIP entry extraction using the ZIP Central Directory and zlib (zero subprocesses).
    public static func extractEntry(named entryPath: String, fromZip archiveURL: URL) -> Data? {
        extractFirstEntry(matching: [entryPath], fromZip: archiveURL)?.data
    }

    /// Reads the ZIP Central Directory once and extracts the highest-priority matching entry in-process.
    public static func extractFirstEntry(matching candidates: [String], fromZip archiveURL: URL) -> (name: String, data: Data)? {
        guard !candidates.isEmpty,
              let handle = try? FileHandle(forReadingFrom: archiveURL) else {
            return nil
        }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd(), fileSize >= 22 else { return nil }

        // 1. Locate End of Central Directory (EOCD) in the last <= 65,557 bytes
        let tailLen = min(fileSize, 65_557)
        let tailStart = fileSize - tailLen
        guard (try? handle.seek(toOffset: tailStart)) != nil,
              let tailData = try? handle.read(upToCount: Int(tailLen)),
              tailData.count >= 22 else {
            return nil
        }

        let tailBytes = [UInt8](tailData)
        var eocdPos: Int? = nil
        var i = tailBytes.count - 22
        while i >= 0 {
            if tailBytes[i] == 0x50 && tailBytes[i + 1] == 0x4B && tailBytes[i + 2] == 0x05 && tailBytes[i + 3] == 0x06 {
                let commentLen = Int(readUInt16LE(tailBytes, i + 20))
                if i + 22 + commentLen == tailBytes.count {
                    eocdPos = i
                    break
                }
            }
            i -= 1
        }
        guard let eocd = eocdPos else { return nil }

        let cdSize = UInt64(readUInt32LE(tailBytes, eocd + 12))
        let cdOffset = UInt64(readUInt32LE(tailBytes, eocd + 16))
        guard cdSize > 0, cdSize <= 32 * 1024 * 1024, cdOffset + cdSize <= fileSize else { return nil }

        // 2. Read Central Directory in one I/O call
        guard (try? handle.seek(toOffset: cdOffset)) != nil,
              let cdData = try? handle.read(upToCount: Int(cdSize)) else {
            return nil
        }
        let cd = [UInt8](cdData)
        let candidatePriority: [String: Int] = Dictionary(uniqueKeysWithValues: candidates.enumerated().map { ($1, $0) })

        struct MatchedEntry {
            let priority: Int
            let name: String
            let method: UInt16
            let compressedSize: Int
            let uncompressedSize: Int
            let localHeaderOffset: UInt64
        }

        var best: MatchedEntry? = nil
        var pos = 0
        while pos + 46 <= cd.count {
            guard cd[pos] == 0x50 && cd[pos + 1] == 0x4B && cd[pos + 2] == 0x01 && cd[pos + 3] == 0x02 else { break }
            let method = readUInt16LE(cd, pos + 10)
            let compSize = Int(readUInt32LE(cd, pos + 20))
            let uncompSize = Int(readUInt32LE(cd, pos + 24))
            let nameLen = Int(readUInt16LE(cd, pos + 28))
            let extraLen = Int(readUInt16LE(cd, pos + 30))
            let commentLen = Int(readUInt16LE(cd, pos + 32))
            let localOffset = UInt64(readUInt32LE(cd, pos + 42))

            let nameStart = pos + 46
            let nextPos = nameStart + nameLen + extraLen + commentLen
            guard nextPos <= cd.count else { break }

            if nameLen > 0 && nameLen <= 128, compSize >= 0 && compSize <= 8 * 1024 * 1024 {
                let entryName = String(decoding: cd[nameStart..<(nameStart + nameLen)], as: UTF8.self)
                if let prio = candidatePriority[entryName] {
                    if best == nil || prio < best!.priority {
                        best = MatchedEntry(
                            priority: prio,
                            name: entryName,
                            method: method,
                            compressedSize: compSize,
                            uncompressedSize: uncompSize,
                            localHeaderOffset: localOffset
                        )
                        if prio == 0 { break }
                    }
                }
            }
            pos = nextPos
        }

        guard let match = best else { return nil }

        // 3. Read Local File Header and payload
        guard match.localHeaderOffset + 30 <= fileSize,
              (try? handle.seek(toOffset: match.localHeaderOffset)) != nil,
              let lfhData = try? handle.read(upToCount: 30),
              lfhData.count == 30 else {
            return nil
        }
        let lfh = [UInt8](lfhData)
        guard lfh[0] == 0x50 && lfh[1] == 0x4B && lfh[2] == 0x03 && lfh[3] == 0x04 else { return nil }
        let lfhNameLen = UInt64(readUInt16LE(lfh, 26))
        let lfhExtraLen = UInt64(readUInt16LE(lfh, 28))
        let dataOffset = match.localHeaderOffset + 30 + lfhNameLen + lfhExtraLen
        guard dataOffset + UInt64(match.compressedSize) <= fileSize,
              (try? handle.seek(toOffset: dataOffset)) != nil,
              let payload = try? handle.read(upToCount: match.compressedSize) else {
            return nil
        }

        if match.method == 0 {
            return payload.isEmpty ? nil : (match.name, payload)
        } else if match.method == 8 {
            guard let inflated = inflateRawDeflate(payload, expectedSize: match.uncompressedSize), !inflated.isEmpty else {
                return nil
            }
            return (match.name, inflated)
        }
        return nil
    }

    private static func readUInt16LE(_ b: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(b[offset]) | (UInt16(b[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ b: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(b[offset])
            | (UInt32(b[offset + 1]) << 8)
            | (UInt32(b[offset + 2]) << 16)
            | (UInt32(b[offset + 3]) << 24)
    }

    private static func inflateRawDeflate(_ data: Data, expectedSize: Int) -> Data? {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        let status = inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        if expectedSize > 0 && expectedSize <= 16 * 1024 * 1024 {
            output.reserveCapacity(expectedSize)
        }
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let rc: Int32 = data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var ret: Int32 = Z_OK
            repeat {
                let produced: Int = buffer.withUnsafeMutableBytes { outBuf in
                    stream.next_out = outBuf.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    ret = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
            } while ret == Z_OK
            return ret
        }
        return (rc == Z_STREAM_END || rc == Z_OK) ? output : nil
    }
}

/// Imports and exports `.mrpack` (Modrinth), CurseForge `.zip`, and Prism/MultiMC `.zip` instance archives.
public enum ArchiveImportService {
    public struct MRPackIndex: Codable, Sendable {
        public struct FileEntry: Codable, Sendable {
            public let path: String
            public let hashes: [String: String]?
            public let env: [String: String]?
            public let downloads: [String]
            public let fileSize: Int64?
        }
        public let formatVersion: Int
        public let game: String
        public let versionId: String
        public let name: String
        public let summary: String?
        public let files: [FileEntry]
        public let dependencies: [String: String]
    }

    public struct CurseForgeManifest: Codable, Sendable {
        public struct MCInfo: Codable, Sendable {
            public struct Loader: Codable, Sendable {
                public let id: String
                public let primary: Bool?
            }
            public let version: String
            public let modLoaders: [Loader]
        }
        public struct FileRef: Codable, Sendable {
            public let projectID: Int
            public let fileID: Int
            public let required: Bool?
        }
        public let minecraft: MCInfo
        public let manifestType: String
        public let manifestVersion: Int
        public let name: String
        public let version: String?
        public let author: String?
        public let files: [FileRef]
        public let overrides: String?
    }

    public struct ImportResult: Sendable {
        public let instance: MinecraftInstance
        public let blockedMods: [BlockedModItem]
    }

    @MainActor
    public static func importArchive(
        at archiveURL: URL,
        nameOverride: String? = nil,
        group: String? = nil,
        instanceStore: InstanceStore,
        downloadManager: DownloadManager,
        curseForgeClient: CurseForgeClient,
        curseForgeAPIKey: String,
        onProgress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> ImportResult {
        let tempExtract = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempExtract, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempExtract) }

        onProgress?(0.05, "Extracting archive…")
        try unzipArchive(archiveURL, to: tempExtract)

        let fm = FileManager.default
        let mrpackIndexURL = tempExtract.appendingPathComponent("modrinth.index.json")
        let cfManifestURL = tempExtract.appendingPathComponent("manifest.json")

        if fm.fileExists(atPath: mrpackIndexURL.path) {
            return try await importMRPack(
                extractedDir: tempExtract,
                indexURL: mrpackIndexURL,
                nameOverride: nameOverride,
                group: group,
                instanceStore: instanceStore,
                downloadManager: downloadManager,
                onProgress: onProgress
            )
        }

        if fm.fileExists(atPath: cfManifestURL.path) {
            return try await importCurseForgePack(
                extractedDir: tempExtract,
                manifestURL: cfManifestURL,
                nameOverride: nameOverride,
                group: group,
                instanceStore: instanceStore,
                downloadManager: downloadManager,
                curseForgeClient: curseForgeClient,
                apiKey: curseForgeAPIKey,
                onProgress: onProgress
            )
        }

        // Check Prism / MultiMC zip (instance.cfg at root or inside a single top-level directory)
        let prismRoot = findPrismInstanceRoot(in: tempExtract)
        if let prismRoot {
            let cfg = try INIFile.load(from: prismRoot.appendingPathComponent("instance.cfg"))
            let pack = (try? PackProfile.load(from: prismRoot.appendingPathComponent("mmc-pack.json"))) ?? PackProfile()
            let finalName = (nameOverride?.isEmpty == false ? nameOverride! : cfg.string("name", default: archiveURL.deletingPathExtension().lastPathComponent))
            let created = try instanceStore.createInstance(
                name: finalName,
                minecraftVersion: pack.minecraftVersion,
                modLoader: .vanilla,
                group: group
            )
            // Copy extracted files over the new instance directory
            try copyDirectoryContents(from: prismRoot, to: created.directory)
            var updated = created
            updated.config = cfg
            updated.name = finalName
            updated.packProfile = pack
            try instanceStore.updateInstance(updated)
            onProgress?(1.0, "Imported \(finalName)")
            return ImportResult(instance: updated, blockedMods: [])
        }

        throw ModPlatformError.invalidArchive("Unrecognized archive format (expected modrinth.index.json, manifest.json, or instance.cfg).")
    }

    @MainActor
    private static func importMRPack(
        extractedDir: URL,
        indexURL: URL,
        nameOverride: String?,
        group: String?,
        instanceStore: InstanceStore,
        downloadManager: DownloadManager,
        onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws -> ImportResult {
        let data = try Data(contentsOf: indexURL)
        let index = try JSONDecoder().decode(MRPackIndex.self, from: data)
        let mcVer = index.dependencies["minecraft"] ?? ""
        let (loader, loaderVer) = resolveMRPackLoader(from: index.dependencies)
        let finalName = (nameOverride?.isEmpty == false ? nameOverride! : index.name)

        var inst = try instanceStore.createInstance(
            name: finalName,
            minecraftVersion: mcVer,
            modLoader: loader,
            modLoaderVersion: loaderVer,
            iconKey: loader == .vanilla ? "default" : loader.rawValue,
            group: group
        )
        inst.managedPackType = "modrinth"
        inst.managedPackName = index.name
        inst.managedPackVersionName = index.versionId
        inst.config.set("ManagedPack", true)
        try instanceStore.updateInstance(inst)

        // Copy overrides and client-overrides
        for overrideFolder in ["overrides", "client-overrides"] {
            let src = extractedDir.appendingPathComponent(overrideFolder, isDirectory: true)
            if FileManager.default.fileExists(atPath: src.path) {
                try copyDirectoryContents(from: src, to: inst.gameRoot)
            }
        }

        // Download modpack files
        var downloadItems: [DownloadTaskItem] = []
        for file in index.files {
            if file.env?["client"] == "unsupported" { continue }
            guard let urlStr = file.downloads.first, let url = URL(string: urlStr) else { continue }
            // Security check against path traversal
            let normalizedRel = file.path.replacingOccurrences(of: "\\", with: "/")
            guard !normalizedRel.contains(".."), !normalizedRel.hasPrefix("/") else { continue }
            let dest = inst.gameRoot.appendingPathComponent(normalizedRel)
            downloadItems.append(DownloadTaskItem(
                url: url,
                destination: dest,
                sha1: file.hashes?["sha1"],
                sha512: file.hashes?["sha512"],
                expectedSize: file.fileSize
            ))
        }

        onProgress?(0.2, "Downloading \(downloadItems.count) modpack files…")
        try await downloadManager.downloadAll(downloadItems, maxConcurrent: 6) { done, total, filename in
            let p = 0.2 + 0.78 * (Double(done) / Double(max(1, total)))
            onProgress?(p, "(\(done)/\(total)) \(filename)")
        }

        onProgress?(1.0, "Imported \(finalName)")
        return ImportResult(instance: inst, blockedMods: [])
    }

    @MainActor
    private static func importCurseForgePack(
        extractedDir: URL,
        manifestURL: URL,
        nameOverride: String?,
        group: String?,
        instanceStore: InstanceStore,
        downloadManager: DownloadManager,
        curseForgeClient: CurseForgeClient,
        apiKey: String,
        onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws -> ImportResult {
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(CurseForgeManifest.self, from: data)
        let (loader, loaderVer) = resolveCurseForgeLoader(from: manifest.minecraft.modLoaders)
        let finalName = (nameOverride?.isEmpty == false ? nameOverride! : manifest.name)

        var inst = try instanceStore.createInstance(
            name: finalName,
            minecraftVersion: manifest.minecraft.version,
            modLoader: loader,
            modLoaderVersion: loaderVer,
            iconKey: loader == .vanilla ? "default" : loader.rawValue,
            group: group
        )
        inst.managedPackType = "flame"
        inst.managedPackName = manifest.name
        inst.managedPackVersionName = manifest.version ?? ""
        inst.config.set("ManagedPack", true)
        try instanceStore.updateInstance(inst)

        let overridesDir = extractedDir.appendingPathComponent(manifest.overrides ?? "overrides", isDirectory: true)
        if FileManager.default.fileExists(atPath: overridesDir.path) {
            try copyDirectoryContents(from: overridesDir, to: inst.gameRoot)
        }

        var downloadItems: [DownloadTaskItem] = []
        var blocked: [BlockedModItem] = []

        onProgress?(0.2, "Resolving \(manifest.files.count) CurseForge files…")
        for (idx, ref) in manifest.files.enumerated() {
            if let fileInfo = try? await curseForgeClient.fetchFile(modID: ref.projectID, fileID: ref.fileID, apiKey: apiKey) {
                if let url = fileInfo.downloadURL {
                    downloadItems.append(DownloadTaskItem(
                        url: url,
                        destination: inst.modsDir.appendingPathComponent(fileInfo.fileName),
                        sha1: fileInfo.sha1,
                        expectedSize: fileInfo.fileSize
                    ))
                } else if let webURL = fileInfo.websiteFallbackURL {
                    blocked.append(BlockedModItem(
                        id: "\(ref.projectID)-\(ref.fileID)",
                        name: fileInfo.name,
                        fileName: fileInfo.fileName,
                        websiteURL: webURL,
                        destinationDir: inst.modsDir
                    ))
                }
            }
            let p = 0.2 + 0.35 * (Double(idx + 1) / Double(max(1, manifest.files.count)))
            onProgress?(p, "Resolving file \(idx + 1)/\(manifest.files.count)…")
        }

        try await downloadManager.downloadAll(downloadItems, maxConcurrent: 6) { done, total, filename in
            let p = 0.55 + 0.43 * (Double(done) / Double(max(1, total)))
            onProgress?(p, "(\(done)/\(total)) \(filename)")
        }

        onProgress?(1.0, "Imported \(finalName)")
        return ImportResult(instance: inst, blockedMods: blocked)
    }

    public static func exportPrismInstanceZip(instance: MinecraftInstance, to destinationURL: URL) throws {
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        let proc = Process()
        proc.currentDirectoryURL = instance.directory
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        proc.arguments = ["-r", "-q", destinationURL.path, ".", "-x", "natives/*", "minecraft/logs/*", "minecraft/crash-reports/*"]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw ModPlatformError.invalidArchive("zip export failed with code \(proc.terminationStatus)")
        }
    }

    public static func resolveMRPackLoader(from dependencies: [String: String]) -> (ModLoaderType, String?) {
        if let v = dependencies["fabric-loader"] { return (.fabric, v) }
        if let v = dependencies["quilt-loader"] { return (.quilt, v) }
        if let v = dependencies["neoforge"] { return (.neoforge, v) }
        if let v = dependencies["forge"] { return (.forge, v) }
        return (.vanilla, nil)
    }

    public static func resolveCurseForgeLoader(from loaders: [CurseForgeManifest.MCInfo.Loader]) -> (ModLoaderType, String?) {
        guard let primary = loaders.first(where: { $0.primary == true }) ?? loaders.first else {
            return (.vanilla, nil)
        }
        let id = primary.id
        if id.hasPrefix("fabric-") { return (.fabric, String(id.dropFirst("fabric-".count))) }
        if id.hasPrefix("quilt-") { return (.quilt, String(id.dropFirst("quilt-".count))) }
        if id.hasPrefix("neoforge-") { return (.neoforge, String(id.dropFirst("neoforge-".count))) }
        if id.hasPrefix("forge-") { return (.forge, String(id.dropFirst("forge-".count))) }
        return (.vanilla, nil)
    }

    private static func unzipArchive(_ zipURL: URL, to destDir: URL) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-o", "-q", zipURL.path, "-d", destDir.path]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw ModPlatformError.invalidArchive("unzip exited with status \(proc.terminationStatus)")
        }
    }

    private static func findPrismInstanceRoot(in dir: URL) -> URL? {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.appendingPathComponent("instance.cfg").path) {
            return dir
        }
        if let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children {
                if fm.fileExists(atPath: child.appendingPathComponent("instance.cfg").path) {
                    return child
                }
            }
        }
        return nil
    }

    private static func copyDirectoryContents(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        let resolvedSrc = src.resolvingSymlinksInPath()
        let srcPrefix = resolvedSrc.path.hasSuffix("/") ? resolvedSrc.path : resolvedSrc.path + "/"
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        guard let enumerator = fm.enumerator(at: resolvedSrc, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for case let itemURL as URL in enumerator {
            let resolvedItem = itemURL.resolvingSymlinksInPath()
            guard resolvedItem.path.hasPrefix(srcPrefix) else { continue }
            let relPath = String(resolvedItem.path.dropFirst(srcPrefix.count))
            guard !relPath.isEmpty else { continue }
            let targetURL = dst.appendingPathComponent(relPath)
            let isDir = (try? resolvedItem.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: targetURL.path) {
                    try fm.removeItem(at: targetURL)
                }
                try fm.copyItem(at: resolvedItem, to: targetURL)
            }
        }
    }
}
