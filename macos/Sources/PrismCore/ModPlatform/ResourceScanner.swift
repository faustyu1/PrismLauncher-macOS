import Foundation

/// Scans instance resource folders (mods, resourcepacks, shaderpacks, datapacks), parses JAR/ZIP metadata,
/// toggles `.disabled` state, and imports/exports `.mrpack`, CurseForge `.zip`, and Prism `.zip` archives.
public enum ResourceScanner {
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

            let parsedMeta = (!isDir && (ext == "jar" || ext == "zip"))
                ? parseArchiveMetadata(at: url, kind: kind)
                : nil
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
                fileSize: Int64(values?.fileSize ?? 0),
                modifiedDate: values?.contentModificationDate,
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
            if let data = extractEntry(named: "fabric.mod.json", fromZip: url),
               let parsed = parseFabricModJSON(data) {
                return parsed
            }
            if let data = extractEntry(named: "quilt.mod.json", fromZip: url),
               let parsed = parseQuiltModJSON(data) {
                return parsed
            }
            if let data = extractEntry(named: "META-INF/neoforge.mods.toml", fromZip: url)
                ?? extractEntry(named: "META-INF/mods.toml", fromZip: url),
               let parsed = parseForgeModsTOML(String(decoding: data, as: UTF8.self)) {
                return parsed
            }
            if let data = extractEntry(named: "mcmod.info", fromZip: url),
               let parsed = parseMcModInfo(data) {
                return parsed
            }
        } else {
            if let data = extractEntry(named: "pack.mcmeta", fromZip: url),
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

    public static func extractEntry(named entryPath: String, fromZip archiveURL: URL) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-p", archiveURL.path, entryPath]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return proc.terminationStatus == 0 && !data.isEmpty ? data : nil
        } catch {
            return nil
        }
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
