import Foundation
import Testing
@testable import PrismCore

@Suite("M4 ModPlatform, Murmur2 & Resource Tests")
struct M4ModPlatformTests {
    private func makeTempDir(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-swift-m4-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Murmur2 CurseForge fingerprint strips whitespace (0x09, 0x0A, 0x0D, 0x20) and matches reference algorithm")
    func murmur2CurseForgeVectors() {
        let clean = Data("HelloCurseForgeMod!".utf8)
        let withWhitespace = Data("  Hello\tCurse\r\nForge Mod! \n".utf8)
        let fpClean = Murmur2.curseForgeFingerprint(of: clean)
        let fpWS = Murmur2.curseForgeFingerprint(of: withWhitespace)
        #expect(fpClean == fpWS)

        // Known Murmur2 (seed=1) vector for empty buffer:
        // h = 1 ^ 0 = 1; h ^= h >> 13 (=1); h *= 0x5bd1e995; h ^= h >> 15
        let emptyHash = Murmur2.hash(Data(), seed: 1)
        let expectedEmpty: UInt32 = {
            var h: UInt32 = 1
            h ^= h >> 13
            h = h &* 0x5bd1e995
            h ^= h >> 15
            return h
        }()
        #expect(emptyHash == expectedEmpty)
    }

    @Test("ResourceScanner parses fabric.mod.json, mods.toml, and pack.mcmeta")
    func modMetadataParsers() {
        let fabricJSON = """
        {
          "schemaVersion": 1,
          "id": "sodium",
          "version": "0.6.5+mc1.21.4",
          "name": "Sodium",
          "description": "Modern rendering engine",
          "authors": ["jellysquid3", {"name": "IMS212"}]
        }
        """
        let fab = ResourceScanner.parseFabricModJSON(Data(fabricJSON.utf8))
        #expect(fab?.modID == "sodium")
        #expect(fab?.name == "Sodium")
        #expect(fab?.version == "0.6.5+mc1.21.4")
        #expect(fab?.authors == "jellysquid3, IMS212")

        let toml = """
        modLoader="javafml"
        [[mods]]
        modId="jei"
        version="19.21.0"
        displayName="Just Enough Items"
        authors="mezz"
        description="Item and Recipe Viewing Mod"
        """
        let forge = ResourceScanner.parseForgeModsTOML(toml)
        #expect(forge?.modID == "jei")
        #expect(forge?.name == "Just Enough Items")
        #expect(forge?.version == "19.21.0")
        #expect(forge?.authors == "mezz")

        let packMeta = """
        { "pack": { "pack_format": 46, "description": "Faithful 32x" } }
        """
        let rp = ResourceScanner.parsePackMcMeta(Data(packMeta.utf8))
        #expect(rp?.version == "Format 46")
        #expect(rp?.description == "Faithful 32x")
    }

    @Test("ModrinthClient and CurseForgeClient parse search and version payloads accurately")
    func platformResponseParsers() throws {
        let mrSearch = """
        {
          "hits": [
            {
              "project_id": "AANobbMI",
              "slug": "sodium",
              "title": "Sodium",
              "description": "Fast rendering",
              "project_type": "mod",
              "author": "jellysquid3",
              "downloads": 50000000,
              "categories": ["optimization"]
            }
          ]
        }
        """
        let mrProjects = try ModrinthClient.parseSearchResponse(Data(mrSearch.utf8), defaultKind: .mod)
        #expect(mrProjects.count == 1)
        #expect(mrProjects[0].id == "AANobbMI")
        #expect(mrProjects[0].title == "Sodium")

        let cfSearch = """
        {
          "data": [
            {
              "id": 238222,
              "slug": "jei",
              "name": "Just Enough Items (JEI)",
              "summary": "View items and recipes",
              "downloadCount": 300000000,
              "authors": [{"name": "mezz"}]
            }
          ]
        }
        """
        let cfProjects = try CurseForgeClient.parseSearchResponse(Data(cfSearch.utf8), defaultKind: .mod)
        #expect(cfProjects.count == 1)
        #expect(cfProjects[0].id == "238222")
        #expect(cfProjects[0].author == "mezz")
    }

    @Test("ArchiveImportService imports .mrpack, resolves loaders, and exports Prism .zip")
    @MainActor
    func archiveImportExportRoundTrip() async throws {
        let tempDir = try makeTempDir(name: "mrpack")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Build a valid local .mrpack archive with overrides and zero remote downloads
        let stageDir = tempDir.appendingPathComponent("stage", isDirectory: true)
        try FileManager.default.createDirectory(at: stageDir.appendingPathComponent("overrides/config", isDirectory: true), withIntermediateDirectories: true)
        let indexJSON = """
        {
          "formatVersion": 1,
          "game": "minecraft",
          "versionId": "1.0.0",
          "name": "Fabulously Native",
          "summary": "Test pack",
          "files": [],
          "dependencies": {
            "minecraft": "1.21.4",
            "fabric-loader": "0.16.10"
          }
        }
        """
        try Data(indexJSON.utf8).write(to: stageDir.appendingPathComponent("modrinth.index.json"))
        try Data("key=value\n".utf8).write(to: stageDir.appendingPathComponent("overrides/config/sample.cfg"))

        let mrpackURL = tempDir.appendingPathComponent("test.mrpack")
        let zipProc = Process()
        zipProc.currentDirectoryURL = stageDir
        zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zipProc.arguments = ["-r", "-q", mrpackURL.path, "."]
        try zipProc.run()
        zipProc.waitUntilExit()
        #expect(zipProc.terminationStatus == 0)

        let dataDir = tempDir.appendingPathComponent("prismdata", isDirectory: true)
        let store = InstanceStore(paths: PrismPaths(dataRoot: dataDir))
        let result = try await ArchiveImportService.importArchive(
            at: mrpackURL,
            group: "Modpacks",
            instanceStore: store,
            downloadManager: DownloadManager(),
            curseForgeClient: CurseForgeClient(),
            curseForgeAPIKey: ""
        )

        #expect(result.instance.name == "Fabulously Native")
        #expect(result.instance.minecraftVersion == "1.21.4")
        #expect(result.instance.modLoader == .fabric)
        #expect(result.instance.isManagedPack)
        #expect(FileManager.default.fileExists(atPath: result.instance.gameRoot.appendingPathComponent("config/sample.cfg").path))

        // Export to Prism .zip and verify export succeeds
        let exportedZip = tempDir.appendingPathComponent("exported.zip")
        try ArchiveImportService.exportPrismInstanceZip(instance: result.instance, to: exportedZip)
        #expect(FileManager.default.fileExists(atPath: exportedZip.path))

        // Test enable/disable toggle on a local mod file
        try FileManager.default.createDirectory(at: result.instance.modsDir, withIntermediateDirectories: true)
        let dummyMod = result.instance.modsDir.appendingPathComponent("example-mod.jar")
        try Data("not-a-zip".utf8).write(to: dummyMod)
        let scanned = ResourceScanner.scan(kind: .mod, in: result.instance)
        #expect(scanned.count == 1)
        #expect(scanned[0].isEnabled)
        _ = try ResourceScanner.setEnabled(false, for: scanned[0])
        let rescanned = ResourceScanner.scan(kind: .mod, in: result.instance)
        #expect(rescanned.count == 1)
        #expect(!rescanned[0].isEnabled)
    }

    @Test("MarkdownHTMLConverter renders Modrinth Markdown + embedded HTML and strips HTML comments")
    func markdownHTMLConversion() {
        let sodiumSample = """
        # Sodium

        **Fast** rendering with [Modrinth](https://modrinth.com/mod/sodium).

        <center>
        <img src="https://cdn.modrinth.com/data/AANobbMI/images/test.png" alt="Comparison">
        <p><!-- load bearing comment --></p>
        </center>

        - Item 1
        - Item 2
        """
        let html = MarkdownHTMLConverter.renderDocument(body: sodiumSample, isHTML: false)
        #expect(html.contains("<h1>Sodium</h1>"))
        #expect(html.contains("<strong>Fast</strong>"))
        #expect(html.contains(#"<a href="https://modrinth.com/mod/sodium">Modrinth</a>"#))
        #expect(html.contains(#"<img src="https://cdn.modrinth.com/data/AANobbMI/images/test.png" alt="Comparison">"#))
        #expect(!html.contains("load bearing comment"))
        #expect(html.contains("<ul>") && html.contains("<li>Item 1</li>"))
    }
}
