import Foundation
import AppKit

/// Seeds an isolated temporary PrismLauncher data directory with realistic instances,
/// mods, worlds, servers, logs, and demo accounts (with generated skin & cape PNGs)
/// for visual inspection and `--demo` runs. Never touches `~/Library/Application Support/PrismLauncher`.
public enum DemoStorageSeeder {
    public static let defaultDemoDirectory: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("prism-swift-demo", isDirectory: true)

    @MainActor
    @discardableResult
    public static func seed(into model: PrismAppModel) throws -> MinecraftInstance {
        model.settings.setupWizardDone = true
        model.settings.showNews = false

        // 1. Accounts with crisp pixel-art skin + cape PNGs
        let skinB64 = makeDemoSkinPNG().base64EncodedString()
        let capeB64 = makeDemoCapePNG().base64EncodedString()

        let demoCape = AccountCape(
            id: "demo-cape-1",
            url: "https://textures.minecraft.net/texture/demo-cape",
            alias: "Migrator",
            data: capeB64
        )
        let primaryAccount = MinecraftAccount(
            active: true,
            type: .msa,
            ygg: AccountToken(iat: Int64(Date().timeIntervalSince1970), exp: Int64(Date().addingTimeInterval(86_400).timeIntervalSince1970), token: "demo-token"),
            profile: MinecraftProfile(
                id: "8667ba71b85a4004af54457a9734eed7",
                name: "Steve",
                cape: demoCape.id,
                skin: AccountSkin(id: "demo-skin-1", url: "https://textures.minecraft.net/texture/demo-skin", variant: "CLASSIC", data: skinB64),
                capes: [demoCape]
            ),
            entitlement: MinecraftEntitlement(ownsMinecraft: true, canPlayMinecraft: true)
        )
        try model.accountStore.upsertAccount(primaryAccount, makeDefaultIfEmpty: true)
        _ = try model.accountStore.addOfflineAccount(username: "Alex")

        // 2. Realistic instances across loaders, icons, and groups
        let samples: [(name: String, mc: String, loader: ModLoaderType, loaderVer: String?, icon: String, group: String?, playtime: TimeInterval, notes: String)] = [
            ("1.21.4 Fabric", "1.21.4", .fabric, "0.16.10", "fabricmc", "Survival", 51_420, "Main survival profile with Sodium, Lithium, and Iris."),
            ("Vanilla 1.21.4", "1.21.4", .vanilla, nil, "grass", "Survival", 18_300, "Clean unmodded profile for snapshots and testing."),
            ("All the Mods 10", "1.21.1", .neoforge, "21.1.90", "neoforged", "Modpacks", 142_800, "Kitchen-sink NeoForge pack. Allocate 8 GiB RAM."),
            ("Create: Above & Beyond", "1.20.1", .forge, "47.3.0", "gear", "Modpacks", 64_200, "Automation & factory world."),
            ("Quilt Shaders", "1.21.1", .quilt, "0.27.0", "quiltmc", "Survival", 9_600, ""),
            ("PvP 1.8.9", "1.8.9", .vanilla, nil, "diamond", "PvP", 32_100, "Low-latency BedWars & duels setup."),
            ("Redstone Lab", "1.21.4", .fabric, "0.16.10", "tnt", nil, 7_500, "Carpet mod testing contraptions."),
            ("SMP Season 5", "1.21.4", .fabric, "0.16.10", "creeper", "Survival", 27_400, ""),
            ("Skyblock", "1.21.1", .neoforge, "21.1.90", "netherstar", "Modpacks", 0, ""),
            ("Beta 1.7.3", "b1.7.3", .vanilla, nil, "prismlauncher", nil, 4_200, "Classic nostalgia world.")
        ]

        var primaryInstance: MinecraftInstance?
        for (idx, item) in samples.enumerated() {
            var inst = try model.instanceStore.createInstance(
                name: item.name,
                minecraftVersion: item.mc,
                modLoader: item.loader,
                modLoaderVersion: item.loaderVer,
                iconKey: item.icon,
                group: item.group
            )
            inst.totalTimePlayed = item.playtime
            inst.notes = item.notes
            if item.playtime > 0 {
                inst.lastLaunchTime = Date().addingTimeInterval(Double(-idx * 7_200))
            }
            try model.instanceStore.updateInstance(inst)
            if primaryInstance == nil {
                primaryInstance = inst
            }
        }

        guard let primary = primaryInstance else {
            throw NSError(domain: "DemoStorageSeeder", code: 1, userInfo: [NSLocalizedDescriptionKey: "No demo instance created"])
        }

        // 3. Seed realistic Mods, Resource Packs, Shaders, Worlds, Servers, and Logs in the primary instance
        try seedResources(in: primary)
        try seedWorlds(in: primary)
        try seedServers(in: primary)
        try seedLogs(in: primary, model: model)

        // 4. Seed detected Java runtimes if none scanned yet
        if model.detectedJavas.isEmpty {
            model.detectedJavas = [
                JavaInstall(
                    path: "/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home/bin/java",
                    version: JavaVersion("21.0.6"),
                    arch: "aarch64",
                    vendor: "Homebrew"
                ),
                JavaInstall(
                    path: "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home/bin/java",
                    version: JavaVersion("17.0.14"),
                    arch: "aarch64",
                    vendor: "Homebrew"
                )
            ]
            model.settings.javaPath = model.detectedJavas[0].path
        }

        return primary
    }

    private static func seedResources(in instance: MinecraftInstance) throws {
        let fm = FileManager.default
        let modsDir = instance.modsDir
        try fm.createDirectory(at: modsDir, withIntermediateDirectories: true)

        let demoMods: [(file: String, name: String, version: String, projectID: String, provider: ModPlatformProvider, sizeBytes: Int, enabled: Bool)] = [
            ("sodium-fabric-0.6.10+mc1.21.4.jar", "Sodium", "0.6.10", "AANobbMI", .modrinth, 1_248_000, true),
            ("fabric-api-0.119.2+1.21.4.jar", "Fabric API", "0.119.2", "P7dR8mSH", .modrinth, 2_310_000, true),
            ("lithium-fabric-0.15.0+mc1.21.4.jar", "Lithium", "0.15.0", "gvQqBUqZ", .modrinth, 642_000, true),
            ("iris-fabric-1.8.8+mc1.21.4.jar", "Iris Shaders", "1.8.8", "YL57xq9U", .modrinth, 2_890_000, true),
            ("modmenu-13.0.3.jar", "Mod Menu", "13.0.3", "mOgUt4GM", .modrinth, 318_000, false),
            ("ferritecore-7.1.1-fabric.jar", "FerriteCore", "7.1.1", "uXXizFIs", .curseForge, 146_000, true)
        ]

        for mod in demoMods {
            let fileName = mod.enabled ? mod.file : "\(mod.file).disabled"
            let url = modsDir.appendingPathComponent(fileName)
            let payload = Data(repeating: 0x50, count: min(mod.sizeBytes, 8192))
            try payload.write(to: url)
            ResourceScanner.writePackwizMetadata(
                in: modsDir,
                fileName: mod.file,
                displayName: mod.name,
                provider: mod.provider,
                projectID: mod.projectID,
                versionID: mod.version,
                sha512: nil
            )
        }

        // Resource Packs
        let rpDir = instance.resourcePacksDir
        try fm.createDirectory(at: rpDir, withIntermediateDirectories: true)
        try Data("demo-rp".utf8).write(to: rpDir.appendingPathComponent("FreshAnimations_v1.9.2.zip"))
        try Data("demo-rp".utf8).write(to: rpDir.appendingPathComponent("Faithful_32x_1.21.4.zip"))

        // Shader Packs
        let spDir = instance.shaderPacksDir
        try fm.createDirectory(at: spDir, withIntermediateDirectories: true)
        try Data("demo-shader".utf8).write(to: spDir.appendingPathComponent("ComplementaryReimagined_r5.4.zip"))
        try Data("demo-shader".utf8).write(to: spDir.appendingPathComponent("BSL_v8.4.zip"))
    }

    private static func seedWorlds(in instance: MinecraftInstance) throws {
        let fm = FileManager.default
        let worlds: [(folder: String, name: String, mode: Int32, version: String, hoursAgo: Double)] = [
            ("SurvivalSMP", "Survival World", 0, "1.21.4", 3),
            ("RedstoneTests", "Redstone Contraptions", 1, "1.21.4", 48)
        ]

        for w in worlds {
            let dir = instance.savesDir.appendingPathComponent(w.folder, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let lastMs = Int64(Date().addingTimeInterval(-w.hoursAgo * 3600).timeIntervalSince1970 * 1000)
            let root: NBTTag = .compound([
                "Data": .compound([
                    "LevelName": .string(w.name),
                    "GameType": .int(w.mode),
                    "LastPlayed": .long(lastMs),
                    "Version": .compound(["Name": .string(w.version)])
                ])
            ])
            let encoded = try NBTCodec.encode(root: root, rootName: "", gzip: true)
            try encoded.write(to: dir.appendingPathComponent("level.dat"))
        }
    }

    private static func seedServers(in instance: MinecraftInstance) throws {
        let servers = [
            SavedServerEntry(name: "Hypixel Network", ip: "mc.hypixel.net"),
            SavedServerEntry(name: "MCC Island", ip: "play.mccisland.net"),
            SavedServerEntry(name: "Local Survival SMP", ip: "127.0.0.1:25565")
        ]
        try SavedServerEntry.saveServers(servers, to: instance.serversDatURL)
    }

    @MainActor
    private static func seedLogs(in instance: MinecraftInstance, model: PrismAppModel) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: instance.logsDir, withIntermediateDirectories: true)
        let rawLog = """
        [14:22:01] [main/INFO]: Loading Minecraft 1.21.4 with Fabric Loader 0.16.10
        [14:22:02] [main/INFO]: Loading 6 mods: fabric-api 0.119.2, iris 1.8.8, lithium 0.15.0, sodium 0.6.10
        [14:22:03] [Render thread/INFO]: Environment: Environment[sessionHost=https://sessionserver.mojang.com]
        [14:22:04] [Render thread/INFO]: Setting user: Steve
        [14:22:05] [Render thread/WARN]: Configuration file iris.properties not found, using defaults
        [14:22:06] [Render thread/INFO]: Backend library: LWJGL version 3.3.3+5 (Apple M-series Metal)
        [14:22:08] [Render thread/INFO]: Loaded 1428 advancements
        [14:22:09] [Render thread/INFO]: Created: 2048x1024x4 minecraft:textures/atlas/blocks.png-atlas
        """
        try Data(rawLog.utf8).write(to: instance.logsDir.appendingPathComponent("latest.log"))

        let session = model.launchCoordinator.session(for: instance.id)
        session.appendLog(LogEntry(level: .launcher, message: "Launching \(instance.name) with Java 21.0.6 (aarch64)"))
        var parser = LogParser()
        for line in rawLog.split(separator: "\n") {
            session.appendLogs(parser.parseLine(String(line)))
        }
    }

    /// Generates a crisp 64×64 Minecraft Steve-like skin PNG with eyes, hair, shirt, and trousers.
    public static func makeDemoSkinPNG() -> Data {
        let w = 64, h = 64
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: w,
            pixelsHigh: h,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return Data() }

        func fillRect(x: Int, y: Int, rw: Int, rh: Int, color: NSColor) {
            for py in y..<(y + rh) where py >= 0 && py < h {
                for px in x..<(x + rw) where px >= 0 && px < w {
                    rep.setColor(color, atX: px, y: py)
                }
            }
        }

        let clear = NSColor(calibratedRed: 0, green: 0, blue: 0, alpha: 0)
        fillRect(x: 0, y: 0, rw: w, rh: h, color: clear)

        let skin = NSColor(calibratedRed: 0.80, green: 0.61, blue: 0.48, alpha: 1)
        let hair = NSColor(calibratedRed: 0.25, green: 0.16, blue: 0.10, alpha: 1)
        let shirt = NSColor(calibratedRed: 0.16, green: 0.62, blue: 0.68, alpha: 1)
        let pants = NSColor(calibratedRed: 0.22, green: 0.24, blue: 0.54, alpha: 1)
        let shoes = NSColor(calibratedRed: 0.28, green: 0.28, blue: 0.30, alpha: 1)
        let eyeWhite = NSColor.white
        let eyeBlue = NSColor(calibratedRed: 0.24, green: 0.28, blue: 0.72, alpha: 1)
        let mouth = NSColor(calibratedRed: 0.52, green: 0.33, blue: 0.25, alpha: 1)

        // Head base (0..32, 0..16)
        fillRect(x: 0, y: 0, rw: 32, rh: 16, color: skin)
        // Top & back hair
        fillRect(x: 8, y: 0, rw: 8, rh: 8, color: hair)
        fillRect(x: 24, y: 8, rw: 8, rh: 8, color: hair)
        fillRect(x: 8, y: 8, rw: 8, rh: 2, color: hair)
        fillRect(x: 0, y: 8, rw: 8, rh: 3, color: hair)
        fillRect(x: 16, y: 8, rw: 8, rh: 3, color: hair)
        // Face eyes & mouth at (8..16, 8..16)
        fillRect(x: 9, y: 12, rw: 1, rh: 1, color: eyeWhite)
        fillRect(x: 10, y: 12, rw: 1, rh: 1, color: eyeBlue)
        fillRect(x: 13, y: 12, rw: 1, rh: 1, color: eyeBlue)
        fillRect(x: 14, y: 12, rw: 1, rh: 1, color: eyeWhite)
        fillRect(x: 11, y: 14, rw: 2, rh: 1, color: mouth)

        // Torso (16..40, 16..32)
        fillRect(x: 16, y: 16, rw: 24, rh: 16, color: shirt)
        // Arms (right: 40..56, 16..32; left: 32..48, 48..64)
        fillRect(x: 40, y: 16, rw: 16, rh: 16, color: skin)
        fillRect(x: 40, y: 16, rw: 16, rh: 8, color: shirt)
        fillRect(x: 32, y: 48, rw: 16, rh: 16, color: skin)
        fillRect(x: 32, y: 48, rw: 16, rh: 8, color: shirt)
        // Legs (right: 0..16, 16..32; left: 16..32, 48..64)
        fillRect(x: 0, y: 16, rw: 16, rh: 16, color: pants)
        fillRect(x: 0, y: 29, rw: 16, rh: 3, color: shoes)
        fillRect(x: 16, y: 48, rw: 16, rh: 16, color: pants)
        fillRect(x: 16, y: 61, rw: 16, rh: 3, color: shoes)

        return rep.representation(using: .png, properties: [:]) ?? Data()
    }

    /// Generates a crisp 64×32 Minecraft cape PNG (crimson outer face with gold diamond emblem, dark charcoal inner lining).
    public static func makeDemoCapePNG() -> Data {
        let w = 64, h = 32
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: w,
            pixelsHigh: h,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return Data() }

        func fillRect(x: Int, y: Int, rw: Int, rh: Int, color: NSColor) {
            for py in y..<(y + rh) where py >= 0 && py < h {
                for px in x..<(x + rw) where px >= 0 && px < w {
                    rep.setColor(color, atX: px, y: py)
                }
            }
        }

        let crimson = NSColor(calibratedRed: 0.72, green: 0.14, blue: 0.18, alpha: 1)
        let gold = NSColor(calibratedRed: 0.96, green: 0.78, blue: 0.22, alpha: 1)
        let lining = NSColor(calibratedRed: 0.18, green: 0.18, blue: 0.22, alpha: 1)

        fillRect(x: 0, y: 0, rw: w, rh: h, color: crimson)
        // Outer emblem on (1..11, 1..17)
        fillRect(x: 1, y: 1, rw: 10, rh: 16, color: crimson)
        fillRect(x: 1, y: 1, rw: 10, rh: 1, color: gold)
        fillRect(x: 1, y: 16, rw: 10, rh: 1, color: gold)
        fillRect(x: 4, y: 6, rw: 4, rh: 6, color: gold)
        fillRect(x: 5, y: 5, rw: 2, rh: 8, color: gold)
        // Inner lining on (12..22, 1..17)
        fillRect(x: 12, y: 1, rw: 10, rh: 16, color: lining)

        return rep.representation(using: .png, properties: [:]) ?? Data()
    }
}
