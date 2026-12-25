import Foundation

public struct AppcastRelease: Sendable, Equatable, Identifiable {
    public var id: String { version }
    public let title: String
    public let version: String
    public let downloadURL: URL?
    public let pubDate: String
    public let releaseNotesURL: URL?
}

public enum AppcastUpdater {
    public static func checkForUpdates(
        currentVersion: String = PrismBuildInfo.version,
        feedURL: URL = PrismBuildInfo.appcastURL
    ) async throws -> AppcastRelease? {
        var req = URLRequest(url: feedURL)
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MetaClientError.httpError(http.statusCode, feedURL)
        }
        let releases = parseAppcastXML(data)
        let latest = releases.max { PrismVersion($0.version) < PrismVersion($1.version) }
        if let latest, PrismVersion(latest.version) > PrismVersion(currentVersion) {
            return latest
        }
        return nil
    }

    public static func parseAppcastXML(_ data: Data) -> [AppcastRelease] {
        let delegate = AppcastParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.releases
    }

    private final class AppcastParserDelegate: NSObject, XMLParserDelegate {
        var releases: [AppcastRelease] = []
        private var inItem = false
        private var element = ""
        private var title = ""
        private var version = ""
        private var pubDate = ""
        private var downloadURL: URL?
        private var releaseNotesURL: URL?

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            element = elementName.lowercased()
            if element == "item" {
                inItem = true
                title = ""
                version = ""
                pubDate = ""
                downloadURL = nil
                releaseNotesURL = nil
            } else if inItem && element == "enclosure" {
                if let urlStr = attributeDict["url"] {
                    downloadURL = URL(string: urlStr)
                }
                if let shortVer = attributeDict["sparkle:shortVersionString"] ?? attributeDict["sparkle:version"], !shortVer.isEmpty {
                    version = shortVer
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard inItem else { return }
            switch element {
            case "title": title += string
            case "pubdate": pubDate += string
            case "sparkle:shortversionstring", "sparkle:version":
                if version.isEmpty { version += string }
            case "sparkle:releasenoteslink":
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { releaseNotesURL = URL(string: trimmed) }
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if elementName.lowercased() == "item" && inItem {
                inItem = false
                let cleanVer = version.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanVer.isEmpty {
                    releases.append(AppcastRelease(
                        title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                        version: cleanVer,
                        downloadURL: downloadURL,
                        pubDate: pubDate.trimmingCharacters(in: .whitespacesAndNewlines),
                        releaseNotesURL: releaseNotesURL
                    ))
                }
            }
        }
    }
}
