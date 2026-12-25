import Foundation
import Testing
@testable import PrismCore

@Suite("M2 Auth & Launch Pipeline Tests")
struct M2AuthLaunchTests {
    private func makeTempDir(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-swift-m2-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("AccountsFileV3 round-trips Prism accounts.json v3 with 0600 permissions")
    func accountsV3RoundTrip() throws {
        let tempDir = try makeTempDir(name: "accounts")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let msaAccount = MinecraftAccount(
            active: true,
            type: .msa,
            msaClientID: PrismBuildInfo.msaClientID,
            msa: AccountToken(iat: 1700000000, exp: 1700003600, token: "msa_tok", refreshToken: "ref_tok"),
            utoken: AccountToken(iat: 1700000000, exp: 1700086400, token: "xbl_tok", extra: ["uhs": .string("123456")]),
            xrpMC: AccountToken(iat: 1700000000, exp: 1700086400, token: "xsts_tok", extra: ["uhs": .string("123456")]),
            ygg: AccountToken(iat: 1700000000, exp: 1700086400, token: "mc_jwt_secret"),
            profile: MinecraftProfile(
                id: "069a79f444e94726a5befca90e38aaf5",
                name: "Notch",
                cape: "cape1",
                skin: AccountSkin(id: "skin1", url: "https://textures.minecraft.net/texture/abc", variant: "CLASSIC"),
                capes: [AccountCape(id: "cape1", url: "https://textures.minecraft.net/texture/def", alias: "Migrator")]
            ),
            entitlement: MinecraftEntitlement(ownsMinecraft: true, canPlayMinecraft: true)
        )
        let offline = MinecraftAccount.makeOffline(username: "Steve")

        let file = AccountsFileV3(formatVersion: 3, accounts: [msaAccount, offline])
        let url = tempDir.appendingPathComponent("accounts.json")
        try file.save(to: url, createBackup: false)

        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let perms = attrs[.posixPermissions] as? Int
        #expect(perms == 0o600)

        let reloaded = try AccountsFileV3.load(from: url)
        #expect(reloaded.formatVersion == 3)
        #expect(reloaded.accounts.count == 2)
        #expect(reloaded.accounts[0].isDefault)
        #expect(reloaded.accounts[0].profileName == "Notch")
        #expect(reloaded.accounts[0].utoken?.extra?["uhs"]?.stringValue == "123456")
        #expect(reloaded.accounts[1].type == .offline)
        #expect(reloaded.accounts[1].profileName == "Steve")
        #expect(reloaded.accounts[1].profileUUID.count == 32)
    }

    @Test("LaunchScriptBuilder produces macOS FirstThread flag and EntryPoint script")
    func launchScriptGeneration() throws {
        let tempDir = try makeTempDir(name: "launchscript")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let paths = PrismPaths(dataRoot: tempDir)
        let inst = MinecraftInstance(
            id: "fabric-test",
            directory: paths.instancesDir.appendingPathComponent("fabric-test", isDirectory: true),
            config: INIFile(entries: ["name": "Fabric 1.21.4", "iconKey": "fabric"]),
            packProfile: PackProfile(components: [PackComponent(uid: "net.minecraft", version: "1.21.4")])
        )

        var profile = ResolvedLaunchProfile()
        profile.minecraftVersion = "1.21.4"
        profile.mainClass = "net.fabricmc.loader.impl.launch.knot.KnotClient"
        profile.minecraftArguments = "--username ${auth_player_name} --version ${version_name} --gameDir ${game_directory} --uuid ${auth_uuid} --accessToken ${auth_access_token}"
        profile.traits = ["FirstThreadOnMacOS", "feature:is_quick_play_multiplayer"]

        let session = AuthSession(
            username: "Alex",
            playerName: "Alex",
            uuid: "11112222333344445555666677778888",
            accessToken: "super-secret-jwt"
        )
        let config = LaunchConfiguration(
            javaPath: "/opt/homebrew/opt/openjdk@21/bin/java",
            javaVersion: JavaVersion("21.0.5"),
            minMemMiB: 1024,
            maxMemMiB: 4096
        )

        let jarURL = URL(fileURLWithPath: "/tmp/NewLaunch.jar")
        let jvmArgs = LaunchScriptBuilder.buildJVMArguments(
            instance: inst,
            profile: profile,
            config: config,
            paths: paths,
            newLaunchJar: jarURL,
            legacyJar: nil
        )
        #expect(jvmArgs.contains("-XstartOnFirstThread"))
        #expect(jvmArgs.contains("-Xms1024m"))
        #expect(jvmArgs.contains("-Xmx4096m"))
        #expect(jvmArgs.last == "org.prismlauncher.EntryPoint")

        let script = LaunchScriptBuilder.buildLaunchScript(
            instance: inst,
            profile: profile,
            config: config,
            session: session,
            paths: paths,
            target: MinecraftTarget(address: "play.example.com", port: 25565)
        )
        #expect(script.contains("mainClass net.fabricmc.loader.impl.launch.knot.KnotClient"))
        #expect(script.contains("serverAddress play.example.com"))
        #expect(script.contains("serverPort 25565"))
        #expect(script.contains("param --username\nparam Alex"))
        #expect(script.contains("launcher standard"))
    }

    @Test("LogParser handles Log4j XML and plain-text lines, and LogCensor redacts secrets")
    func logParsingAndCensoring() {
        var parser = LogParser()
        let xmlLine1 = #"<log4j:Event logger="net.minecraft.client.Minecraft" timestamp="1700000000000" level="WARN" thread="Render thread">"#
        let xmlLine2 = #"<log4j:Message><![CDATA[Low memory warning!]]></log4j:Message></log4j:Event>"#

        let first = parser.parseLine(xmlLine1)
        #expect(first.isEmpty)
        let second = parser.parseLine(xmlLine2)
        #expect(second.count == 1)
        #expect(second[0].level == .warning)
        #expect(second[0].thread == "Render thread")
        #expect(second[0].message == "Low memory warning!")

        let plainErr = parser.parseLine("[12:00:01] [main/ERROR]: Failed to load shader")
        #expect(plainErr.count == 1)
        #expect(plainErr[0].level == .error)

        let session = AuthSession(
            username: "Player",
            playerName: "Player",
            uuid: "abcdef0123456789abcdef0123456789",
            accessToken: "eyJ-secret-token-value"
        )
        let censor = LogCensor(session: session)
        let redacted = censor.censor("Logging in with token:eyJ-secret-token-value:abcdef0123456789abcdef0123456789")
        #expect(!redacted.contains("eyJ-secret-token-value"))
        #expect(!redacted.contains("abcdef0123456789abcdef0123456789"))
        #expect(redacted.contains("<SESSION ID>"))
    }

    @Test("NewLaunch.jar real stdin protocol handshake accepts launch script and aborts cleanly")
    func newLaunchJarHandshake() async throws {
        let tempDir = try makeTempDir(name: "newlaunch")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let paths = PrismPaths(dataRoot: tempDir)
        let jarURL = try #require(paths.jarURL(named: "NewLaunch.jar"))
        let installs = await JavaDiscovery.detectAll(paths: paths)
        let java = try #require(installs.first)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: java.path)
        proc.arguments = ["-cp", jarURL.path, "org.prismlauncher.EntryPoint"]

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        try proc.run()

        let script = """
        mainClass net.minecraft.client.main.Main
        param --version
        param 1.21.4
        windowTitle Prism Launcher: Test
        windowParams 854x480
        launcherBrand PrismLauncher
        launcherVersion 12.0.0
        userName Steve
        sessionId -
        launcher standard
        abort
        """
        stdinPipe.fileHandleForWriting.write(Data((script + "\n").utf8))
        try? stdinPipe.fileHandleForWriting.close()
        proc.waitUntilExit()

        let out = String(decoding: stdoutPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let err = String(decoding: stderrPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let combined = out + "\n" + err

        // EntryPoint logs "Launch aborted by the launcher" and exits cleanly with ABORT code (2) without ParseException
        #expect(combined.contains("Launch aborted by the launcher"))
        #expect(!combined.contains("ParseException"))
        #expect(!combined.contains("IllegalArgumentException"))
    }

    @Test("QRCodeGenerator renders valid NSImage for Microsoft Device Code URL")
    func qrCodeGeneration() {
        let img = QRCodeGenerator.generateImage(from: "https://microsoft.com/link")
        #expect(img != nil)
        #expect((img?.size.width ?? 0) > 100)
    }
}
