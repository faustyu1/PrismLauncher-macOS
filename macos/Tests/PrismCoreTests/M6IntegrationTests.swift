import Foundation
import Testing
@testable import PrismCore

@Suite("M6 Integration: Appcast, DeepLinkRouter & SecurityBookmarks Tests")
struct M6IntegrationTests {
    @Test("AppcastUpdater parses Sparkle 2 XML feed accurately")
    func appcastXMLParsing() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <title>Prism Launcher</title>
            <item>
              <title>Version 12.1.0</title>
              <pubDate>Fri, 25 Dec 2026 12:00:00 +0000</pubDate>
              <enclosure url="https://github.com/PrismLauncher/PrismLauncher/releases/download/12.1.0/PrismLauncher.zip" sparkle:shortVersionString="12.1.0" length="12345" type="application/octet-stream"/>
            </item>
          </channel>
        </rss>
        """
        let releases = AppcastUpdater.parseAppcastXML(Data(xml.utf8))
        #expect(releases.count == 1)
        #expect(releases[0].version == "12.1.0")
        #expect(releases[0].downloadURL?.absoluteString.contains("12.1.0") == true)
        #expect(PrismVersion(releases[0].version) > PrismVersion(PrismBuildInfo.version))
    }

    @Test("DeepLinkRouter handles prismlauncher://, modrinth://, curseforge://, and .mrpack file URLs")
    func deepLinkRouting() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/pack.mrpack")
        #expect(DeepLinkRouter.parse(fileURL) == .importLocalArchive(fileURL))

        let launchURL = try #require(URL(string: "prismlauncher://launch?instance=fabric-1-21"))
        #expect(DeepLinkRouter.parse(launchURL) == .launchInstance(id: "fabric-1-21"))

        let mrURL = try #require(URL(string: "modrinth://mod/sodium"))
        #expect(DeepLinkRouter.parse(mrURL) == .openModrinthProject(slugOrID: "sodium"))

        let cfURL = try #require(URL(string: "curseforge://install?addonId=238222&fileId=999"))
        #expect(DeepLinkRouter.parse(cfURL) == .openCurseForgeProject(addonID: "238222", fileID: "999"))
    }
}
