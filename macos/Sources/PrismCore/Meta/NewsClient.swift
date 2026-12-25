import Foundation

public struct NewsItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let link: URL?
    public let published: String
}

public enum NewsClient {
    public static func fetchLatest(limit: Int = 5) async -> [NewsItem] {
        var req = URLRequest(url: PrismBuildInfo.newsRSSURL)
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return []
        }
        let parser = RSSParserDelegate(limit: limit)
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()
        return parser.items
    }

    private final class RSSParserDelegate: NSObject, XMLParserDelegate {
        let limit: Int
        var items: [NewsItem] = []
        private var inEntry = false
        private var currentElement = ""
        private var title = ""
        private var link = ""
        private var published = ""

        init(limit: Int) {
            self.limit = limit
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            currentElement = elementName.lowercased()
            if currentElement == "entry" || currentElement == "item" {
                inEntry = true
                title = ""
                link = ""
                published = ""
            } else if inEntry && currentElement == "link", let href = attributeDict["href"], !href.isEmpty {
                link = href
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard inEntry else { return }
            switch currentElement {
            case "title": title += string
            case "link": if link.isEmpty { link += string }
            case "published", "pubdate", "updated": published += string
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let lowered = elementName.lowercased()
            if (lowered == "entry" || lowered == "item") && inEntry {
                inEntry = false
                let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanLink = link.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanTitle.isEmpty && items.count < limit {
                    items.append(NewsItem(
                        id: cleanLink.isEmpty ? cleanTitle : cleanLink,
                        title: cleanTitle,
                        link: URL(string: cleanLink),
                        published: published.trimmingCharacters(in: .whitespacesAndNewlines)
                    ))
                }
            }
        }
    }
}
