import Foundation

/// Converts Modrinth Markdown (with embedded raw HTML like `<center>`, `<img>`, `<h1>`, `<details>`)
/// and CurseForge HTML into clean, macOS Light/Dark styled HTML for `WKWebView`.
public enum MarkdownHTMLConverter {
    public static func renderDocument(body: String, isHTML: Bool = false) -> String {
        let htmlBody = isHTML ? sanitizeComments(body) : markdownToHTML(body)
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="color-scheme" content="light dark">
        <style>
            :root {
                color-scheme: light dark;
                --text: rgba(0, 0, 0, 0.88);
                --muted: rgba(0, 0, 0, 0.56);
                --border: rgba(0, 0, 0, 0.12);
                --code-bg: rgba(0, 0, 0, 0.06);
                --accent: #007AFF;
            }
            @media (prefers-color-scheme: dark) {
                :root {
                    --text: rgba(255, 255, 255, 0.90);
                    --muted: rgba(255, 255, 255, 0.58);
                    --border: rgba(255, 255, 255, 0.14);
                    --code-bg: rgba(255, 255, 255, 0.08);
                    --accent: #0A84FF;
                }
            }
            * { box-sizing: border-box; }
            html, body {
                margin: 0;
                padding: 0;
                background: transparent;
                color: var(--text);
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
                font-size: 13.5px;
                line-height: 1.58;
                -webkit-font-smoothing: antialiased;
                word-wrap: break-word;
            }
            body { padding: 4px 2px 24px 2px; }
            h1, h2, h3, h4 {
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif;
                margin: 18px 0 8px 0;
                line-height: 1.25;
                font-weight: 650;
            }
            h1 { font-size: 19px; padding-bottom: 6px; border-bottom: 1px solid var(--border); }
            h2 { font-size: 16.5px; padding-bottom: 4px; border-bottom: 1px solid var(--border); }
            h3 { font-size: 14.5px; }
            p { margin: 0 0 11px 0; }
            a { color: var(--accent); text-decoration: none; }
            a:hover { text-decoration: underline; }
            img {
                max-width: 100%;
                height: auto;
                border-radius: 8px;
                vertical-align: middle;
                margin: 4px 2px;
            }
            code {
                font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
                font-size: 12px;
                background: var(--code-bg);
                padding: 1.5px 5px;
                border-radius: 5px;
            }
            pre {
                background: var(--code-bg);
                padding: 12px;
                border-radius: 10px;
                overflow-x: auto;
                margin: 12px 0;
            }
            pre code { background: transparent; padding: 0; }
            blockquote {
                margin: 10px 0;
                padding: 6px 14px;
                border-left: 3px solid var(--accent);
                color: var(--muted);
                background: var(--code-bg);
                border-radius: 0 8px 8px 0;
            }
            ul, ol { margin: 8px 0 12px 0; padding-left: 22px; }
            li { margin: 4px 0; }
            hr { border: none; border-top: 1px solid var(--border); margin: 16px 0; }
            table { border-collapse: collapse; width: 100%; margin: 12px 0; font-size: 12.5px; }
            th, td { border: 1px solid var(--border); padding: 7px 10px; text-align: left; }
            th { background: var(--code-bg); font-weight: 600; }
            details {
                border: 1px solid var(--border);
                border-radius: 10px;
                padding: 8px 12px;
                margin: 10px 0;
            }
            summary { cursor: pointer; font-weight: 600; }
        </style>
        </head>
        <body>\(htmlBody)</body>
        </html>
        """
    }

    public static func sanitizeComments(_ input: String) -> String {
        input.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
    }

    public static func markdownToHTML(_ raw: String) -> String {
        let cleaned = sanitizeComments(raw).replacingOccurrences(of: "\r\n", with: "\n")
        let lines = cleaned.components(separatedBy: "\n")

        var out: [String] = []
        var inCodeBlock = false
        var codeBuffer: [String] = []
        var inList: String? = nil
        var paragraphBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "<br>")
            out.append("<p>\(renderInline(joined))</p>")
            paragraphBuffer.removeAll()
        }

        func flushList() {
            if let tag = inList {
                out.append("</\(tag)>")
                inList = nil
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                flushList()
                if inCodeBlock {
                    let escaped = escapeHTML(codeBuffer.joined(separator: "\n"))
                    out.append("<pre><code>\(escaped)</code></pre>")
                    codeBuffer.removeAll()
                    inCodeBlock = false
                } else {
                    inCodeBlock = true
                }
                continue
            }

            if inCodeBlock {
                codeBuffer.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                flushList()
                continue
            }

            // Preserve raw HTML block lines directly (common on Modrinth: <center>, <img>, <h1>, <p>, <details>, <div>, <a>)
            if isRawHTMLBlock(trimmed) {
                flushParagraph()
                flushList()
                out.append(trimmed)
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                flushList()
                out.append("<hr>")
                continue
            }

            // ATX Headings
            if let (level, text) = parseHeading(trimmed) {
                flushParagraph()
                flushList()
                out.append("<h\(level)>\(renderInline(text))</h\(level)>")
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                flushList()
                let quoteText = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                out.append("<blockquote>\(renderInline(quoteText))</blockquote>")
                continue
            }

            // Unordered list
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flushParagraph()
                if inList != "ul" {
                    flushList()
                    out.append("<ul>")
                    inList = "ul"
                }
                let item = String(trimmed.dropFirst(2))
                out.append("<li>\(renderInline(item))</li>")
                continue
            }

            // Ordered list
            if let dotRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                flushParagraph()
                if inList != "ol" {
                    flushList()
                    out.append("<ol>")
                    inList = "ol"
                }
                let item = String(trimmed[dotRange.upperBound...])
                out.append("<li>\(renderInline(item))</li>")
                continue
            }

            flushList()
            paragraphBuffer.append(trimmed)
        }

        flushParagraph()
        flushList()
        if inCodeBlock {
            out.append("<pre><code>\(escapeHTML(codeBuffer.joined(separator: "\n")))</code></pre>")
        }
        return out.joined(separator: "\n")
    }

    private static func isRawHTMLBlock(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix("<") else { return false }
        let prefixes = [
            "<center", "</center", "<div", "</div", "<p>", "<p ", "</p>",
            "<h1", "</h1", "<h2", "</h2", "<h3", "</h3", "<h4", "</h4",
            "<img", "<picture", "</picture", "<source", "<table", "</table",
            "<tr", "</tr", "<td", "</td", "<th", "</th", "<thead", "</thead",
            "<tbody", "</tbody", "<details", "</details", "<summary", "</summary",
            "<ul", "</ul", "<ol", "</ol", "<li", "</li", "<br", "<hr", "<iframe", "<a "
        ]
        let lower = trimmed.lowercased()
        return prefixes.contains { lower.hasPrefix($0) }
    }

    private static func parseHeading(_ line: String) -> (Int, String)? {
        var hashes = 0
        for ch in line {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        return (hashes, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func renderInline(_ text: String) -> String {
        var s = text
        // Linked images: [![alt](imgUrl)](linkUrl)
        s = replaceRegex(
            in: s,
            pattern: #"\[!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)\]\(([^)\s]+)\)"#,
            template: #"<a href="$3"><img src="$2" alt="$1"></a>"#
        )
        // Images: ![alt](url)
        s = replaceRegex(
            in: s,
            pattern: #"!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)"#,
            template: #"<img src="$2" alt="$1">"#
        )
        // Links: [label](url)
        s = replaceRegex(
            in: s,
            pattern: #"\[([^\]]+)\]\(([^)\s]+)(?:\s+"[^"]*")?\)"#,
            template: #"<a href="$2">$1</a>"#
        )
        // Inline code: `code`
        s = replaceRegex(in: s, pattern: #"`([^`]+)`"#, template: #"<code>$1</code>"#)
        // Bold: **text** or __text__
        s = replaceRegex(in: s, pattern: #"\*\*([^*]+)\*\*"#, template: #"<strong>$1</strong>"#)
        s = replaceRegex(in: s, pattern: #"__([^_]+)__"#, template: #"<strong>$1</strong>"#)
        // Italic: *text*
        s = replaceRegex(in: s, pattern: #"(?<!\*)\*([^*]+)\*(?!\*)"#, template: #"<em>$1</em>"#)
        // Strikethrough: ~~text~~
        s = replaceRegex(in: s, pattern: #"~~([^~]+)~~"#, template: #"<del>$1</del>"#)
        return s
    }

    private static func replaceRegex(in string: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return string }
        let range = NSRange(string.startIndex..., in: string)
        return regex.stringByReplacingMatches(in: string, range: range, withTemplate: template)
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
