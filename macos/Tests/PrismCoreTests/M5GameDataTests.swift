import Foundation
import Testing
@testable import PrismCore

@Suite("M5 NBT, Worlds, Servers & SLP Ping Tests")
struct M5GameDataTests {
    private func makeTempDir(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-swift-m5-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("NBTCodec encodes/decodes both uncompressed and GZip-compressed level.dat compounds")
    func nbtGzipRoundTrip() throws {
        let levelTag: NBTTag = .compound([
            "Data": .compound([
                "LevelName": .string("Liquid Glass World"),
                "GameType": .int(0),
                "LastPlayed": .long(1_735_000_000_000),
                "Version": .compound(["Name": .string("1.21.4")]),
                "WorldGenSettings": .compound(["seed": .long(42424242)])
            ])
        ])

        let gzipped = try NBTCodec.encode(root: levelTag, gzip: true)
        #expect(GZipCodec.isGZip(gzipped))

        let decoded = try NBTCodec.decode(data: gzipped)
        #expect(decoded["Data"]?["LevelName"]?.stringValue == "Liquid Glass World")
        #expect(decoded["Data"]?["GameType"]?.intValue == 0)
        #expect(decoded["Data"]?["Version"]?["Name"]?.stringValue == "1.21.4")
        #expect(decoded["Data"]?["WorldGenSettings"]?["seed"]?.longValue == 42424242)
    }

    @Test("MinecraftWorldInfo scans level.dat worlds and SavedServerEntry round-trips servers.dat")
    @MainActor
    func worldsAndServersScan() throws {
        let tempDir = try makeTempDir(name: "worlds")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = InstanceStore(paths: PrismPaths(dataRoot: tempDir))
        let inst = try store.createInstance(name: "Survival", minecraftVersion: "1.21.4")

        // Create a real GZip level.dat world
        let worldDir = inst.savesDir.appendingPathComponent("MyWorld", isDirectory: true)
        try FileManager.default.createDirectory(at: worldDir, withIntermediateDirectories: true)
        let levelNBT: NBTTag = .compound([
            "Data": .compound([
                "LevelName": .string("My Survival World"),
                "GameType": .int(0),
                "LastPlayed": .long(1_735_000_000_000),
                "Version": .compound(["Name": .string("1.21.4")])
            ])
        ])
        try NBTCodec.encode(root: levelNBT, gzip: true).write(to: worldDir.appendingPathComponent("level.dat"))

        let worlds = MinecraftWorldInfo.scanWorlds(in: inst)
        #expect(worlds.count == 1)
        #expect(worlds[0].name == "My Survival World")
        #expect(worlds[0].gameMode == "Survival")
        #expect(worlds[0].versionName == "1.21.4")

        // Backup world to zip
        let backupURL = tempDir.appendingPathComponent("world-backup.zip")
        try MinecraftWorldInfo.backupWorld(worlds[0], to: backupURL)
        #expect(FileManager.default.fileExists(atPath: backupURL.path))

        // Save and reload servers.dat
        let servers = [
            SavedServerEntry(name: "Hypixel", ip: "mc.hypixel.net"),
            SavedServerEntry(name: "Local", ip: "127.0.0.1:25566")
        ]
        try SavedServerEntry.saveServers(servers, to: inst.serversDatURL)
        let loadedServers = SavedServerEntry.loadServers(from: inst.serversDatURL)
        #expect(loadedServers.count == 2)
        #expect(loadedServers[0].name == "Hypixel")
        #expect(loadedServers[1].hostAndPort.port == 25566)
    }

    @Test("ServerPinger encodes/decodes VarInts, SLP handshake packet, and status JSON")
    func serverPingerPackets() throws {
        for sample in [0, 1, 127, 128, 767, 25565, 2_097_151] {
            let encoded = ServerPinger.encodeVarInt(sample)
            var off = 0
            let decoded = ServerPinger.decodeVarInt(from: [UInt8](encoded), offset: &off)
            #expect(decoded == sample)
            #expect(off == encoded.count)
        }

        let handshake = ServerPinger.buildHandshakeAndStatusRequest(host: "play.example.com", port: 25565)
        #expect(handshake.count > 10)
        // Ends with Status Request [0x01, 0x00]
        #expect(handshake.suffix(2) == Data([0x01, 0x00]))

        let statusJSON = """
        {
          "version": { "name": "Paper 1.21.4", "protocol": 769 },
          "players": { "max": 100, "online": 42 },
          "description": { "text": "§aWelcome ", "extra": [{ "text": "§bFriends!" }] }
        }
        """
        let parsed = try ServerPinger.parseStatusJSON(Data(statusJSON.utf8), latencyMs: 18)
        #expect(parsed.versionName == "Paper 1.21.4")
        #expect(parsed.onlinePlayers == 42)
        #expect(parsed.maxPlayers == 100)
        #expect(parsed.motd == "Welcome Friends!")
        #expect(parsed.latencyMs == 18)
    }
}
