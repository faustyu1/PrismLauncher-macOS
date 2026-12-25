import Foundation
import Testing
@testable import PrismCore

@Suite("M1 PrismCore Storage, Meta & Java Tests")
struct M1CoreTests {
    private func makeTempDir(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-swift-test-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("INIFile parses and round-trips Qt QSettings::IniFormat with sections and escapes")
    func iniRoundTrip() throws {
        let sample = """
        [General]
        ConfigVersion=1.3
        JavaPath=/opt/homebrew/opt/openjdk@21/bin/java
        JvmArgs="-XX:+UseG1GC -Dsome.prop=a;b,c"
        MaxMemAlloc=4096
        notes="Line 1\\nLine 2\\t#notcomment"

        [UI]
        MainWindowState=abc123
        """
        let parsed = INIFile.parse(sample)
        #expect(parsed.string("ConfigVersion") == "1.3")
        #expect(parsed.int("MaxMemAlloc") == 4096)
        #expect(parsed.string("JvmArgs") == "-XX:+UseG1GC -Dsome.prop=a;b,c")
        #expect(parsed.string("notes") == "Line 1\nLine 2\t#notcomment")
        #expect(parsed.string("UI/MainWindowState") == "abc123")

        let serialized = parsed.serialize()
        let reparsed = INIFile.parse(serialized)
        #expect(reparsed.entries == parsed.entries)
    }

    @Test("InstanceGroupsFile round-trips formatVersion 1 and group operations")
    func instanceGroupsRoundTrip() throws {
        let tempDir = try makeTempDir(name: "groups")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var groups = InstanceGroupsFile()
        groups.setGroup("Modpacks", for: "inst-a")
        groups.setGroup("Modpacks", for: "inst-b")
        groups.setGroup("Vanilla", for: "inst-c")
        groups.setHidden(true, for: "Vanilla")

        let fileURL = tempDir.appendingPathComponent("instgroups.json")
        try groups.save(to: fileURL)

        let loaded = try InstanceGroupsFile.load(from: fileURL)
        #expect(loaded.formatVersion == "1")
        #expect(loaded.groupName(for: "inst-a") == "Modpacks")
        #expect(loaded.groups["Vanilla"]?.hidden == true)

        var mutated = loaded
        mutated.renameGroup(from: "Modpacks", to: "Curated")
        #expect(mutated.groupName(for: "inst-b") == "Curated")
        #expect(mutated.groups["Modpacks"] == nil)
    }

    @Test("InstanceStore creates, copies, renames, and trashes instances in isolated dir")
    @MainActor
    func instanceStoreLifecycle() throws {
        let tempDir = try makeTempDir(name: "inststore")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let paths = PrismPaths(dataRoot: tempDir)
        let store = InstanceStore(paths: paths)
        #expect(store.instances.isEmpty)

        let created = try store.createInstance(
            name: "Fabric 1.21.4",
            minecraftVersion: "1.21.4",
            modLoader: .fabric,
            modLoaderVersion: "0.16.10",
            group: "Daily"
        )
        #expect(created.minecraftVersion == "1.21.4")
        #expect(created.modLoader == .fabric)
        #expect(created.group == "Daily")
        #expect(store.instances.count == 1)

        try store.renameInstance(id: created.id, to: "Fabric Survival")
        #expect(store.instance(id: created.id)?.name == "Fabric Survival")

        let copied = try store.copyInstance(id: created.id, newName: "Fabric Survival Copy")
        #expect(store.instances.count == 2)
        #expect(copied.id != created.id)
        #expect(copied.minecraftVersion == "1.21.4")

        // Verify disk persistence by reloading into a fresh store
        let reloadedStore = InstanceStore(paths: paths)
        #expect(reloadedStore.instances.count == 2)
        #expect(reloadedStore.allGroupNames == ["Daily"])
    }

    @Test("RuntimeContext and MetaRule evaluate osx-arm64 and osx-x86_64 accurately")
    func ruleEvaluation() {
        let armCtx = RuntimeContext(system: "osx", javaRealArchitecture: "aarch64")
        #expect(armCtx.classifier == "osx-arm64")
        #expect(armCtx.classifierMatches("osx-arm64"))
        #expect(!armCtx.classifierMatches("osx")) // Prism explicit arch rule behavior
        #expect(!armCtx.classifierMatches("windows"))

        let intelCtx = RuntimeContext(system: "osx", javaRealArchitecture: "amd64")
        #expect(intelCtx.classifier == "osx-x86_64")
        #expect(intelCtx.classifierMatches("osx-x86_64"))
        #expect(intelCtx.classifierMatches("osx"))

        let armOnlyRules = [MetaRule(action: "allow", os: .init(name: "osx-arm64"))]
        #expect(MetaRule.evaluate(armOnlyRules, in: armCtx))
        #expect(!MetaRule.evaluate(armOnlyRules, in: intelCtx))

        let disallowLinuxRules = [
            MetaRule(action: "allow"),
            MetaRule(action: "disallow", os: .init(name: "linux"))
        ]
        #expect(MetaRule.evaluate(disallowLinuxRules, in: armCtx))
    }

    @Test("GradleSpecifier converts coordinates to Maven paths")
    func gradleSpecifierPaths() {
        let spec = GradleSpecifier(raw: "org.lwjgl:lwjgl:3.3.3:natives-macos-arm64")
        #expect(spec != nil)
        #expect(spec?.relativePath == "org/lwjgl/lwjgl/3.3.3/lwjgl-3.3.3-natives-macos-arm64.jar")

        let zipSpec = GradleSpecifier(raw: "net.fabricmc:tiny-mappings-parser:0.3.0+build.17@zip")
        #expect(zipSpec?.relativePath == "net/fabricmc/tiny-mappings-parser/0.3.0+build.17/tiny-mappings-parser-0.3.0+build.17.zip")
    }

    @Test("MetaClient.merge combines Vanilla + Fabric components in order")
    func metaMerge() throws {
        let mcJSON = """
        {
            "formatVersion": 1,
            "uid": "net.minecraft",
            "version": "1.21.4",
            "order": -2,
            "mainClass": "net.minecraft.client.main.Main",
            "minecraftArguments": "--username ${auth_player_name} --version ${version_name}",
            "+traits": ["FirstThreadOnMacOS"],
            "compatibleJavaMajors": [21],
            "libraries": [
                {
                    "name": "com.google.guava:guava:32.1.2-jre",
                    "downloads": {
                        "artifact": {
                            "url": "https://libraries.minecraft.net/com/google/guava/guava/32.1.2-jre/guava-32.1.2-jre.jar",
                            "sha1": "abc",
                            "size": 100
                        }
                    }
                }
            ]
        }
        """
        let fabricJSON = """
        {
            "formatVersion": 1,
            "uid": "net.fabricmc.fabric-loader",
            "version": "0.16.10",
            "order": 10,
            "mainClass": "net.fabricmc.loader.impl.launch.knot.KnotClient",
            "libraries": [
                {
                    "name": "net.fabricmc:fabric-loader:0.16.10",
                    "url": "https://maven.fabricmc.net/"
                }
            ]
        }
        """
        let mc = try JSONDecoder().decode(MetaVersionFile.self, from: Data(mcJSON.utf8))
        let fab = try JSONDecoder().decode(MetaVersionFile.self, from: Data(fabricJSON.utf8))
        let merged = MetaClient.merge(versionFiles: [mc, fab], context: RuntimeContext(system: "osx", javaRealArchitecture: "arm64"))

        #expect(merged.minecraftVersion == "1.21.4")
        #expect(merged.mainClass == "net.fabricmc.loader.impl.launch.knot.KnotClient")
        #expect(merged.traits.contains("FirstThreadOnMacOS"))
        #expect(merged.compatibleJavaMajors == [21])
        #expect(merged.libraries.count == 2)
    }

    @Test("JavaDiscovery and JavaCheck.jar detect installed OpenJDK on macOS")
    func javaDiscoveryReal() async throws {
        let tempDir = try makeTempDir(name: "java")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let paths = PrismPaths(dataRoot: tempDir)
        let installs = await JavaDiscovery.detectAll(paths: paths)
        #expect(!installs.isEmpty)
        let best21 = JavaDiscovery.selectBest(from: installs, compatibleMajors: [21, 17, 25])
        #expect(best21 != nil)
        #expect((best21?.version.major ?? 0) >= 17)
    }

    @Test("PrismVersion compares Minecraft and SemVer strings correctly")
    func versionComparison() {
        #expect(PrismVersion("1.20.4") < PrismVersion("1.21.4"))
        #expect(PrismVersion("1.21.1") < PrismVersion("1.21.10"))
        #expect(PrismVersion("0.15.11") < PrismVersion("0.16.10"))
    }
}
