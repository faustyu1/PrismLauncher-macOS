import Foundation

public enum LogLevel: String, CaseIterable, Codable, Sendable, Identifiable {
    case launcher = "Launcher"
    case trace = "Trace"
    case debug = "Debug"
    case info = "Info"
    case message = "Message"
    case warning = "Warning"
    case error = "Error"
    case fatal = "Fatal"

    public var id: String { rawValue }

    public static func from(name: String) -> LogLevel {
        switch name.uppercased() {
        case "TRACE": return .trace
        case "DEBUG": return .debug
        case "INFO": return .info
        case "WARN", "WARNING": return .warning
        case "ERROR", "SEVERE": return .error
        case "FATAL": return .fatal
        default: return .info
        }
    }
}

public struct LogEntry: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let level: LogLevel
    public let thread: String?
    public let logger: String?
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: LogLevel,
        thread: String? = nil,
        logger: String? = nil,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.thread = thread
        self.logger = logger
        self.message = message
    }

    public var formattedLine: String {
        if let thread, !thread.isEmpty {
            return "[\(thread)/\(level.rawValue.uppercased())]: \(message)"
        }
        return message
    }
}

/// Parses both Minecraft Log4j XML events (`<log4j:Event ...>`) and standard plain-text log lines.
public struct LogParser: Sendable {
    private var xmlBuffer: String = ""
    private var insideLog4jEvent: Bool = false

    public init() {}

    public mutating func parseLine(_ rawLine: String, defaultLevel: LogLevel = .info) -> [LogEntry] {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)

        if insideLog4jEvent || trimmed.lowercased().hasPrefix("<log4j:event") {
            insideLog4jEvent = true
            if !xmlBuffer.isEmpty { xmlBuffer.append("\n") }
            xmlBuffer.append(rawLine)

            if trimmed.lowercased().contains("</log4j:event>") {
                let complete = xmlBuffer
                xmlBuffer = ""
                insideLog4jEvent = false
                if let entry = Self.parseLog4jEvent(complete) {
                    return [entry]
                }
                return [LogEntry(level: defaultLevel, message: complete)]
            }
            return []
        }

        let level = Self.detectPlainTextLevel(rawLine, fallback: defaultLevel)
        return [LogEntry(level: level, message: rawLine)]
    }

    public mutating func flush() -> [LogEntry] {
        guard !xmlBuffer.isEmpty else { return [] }
        let leftover = xmlBuffer
        xmlBuffer = ""
        insideLog4jEvent = false
        return [LogEntry(level: .info, message: leftover)]
    }

    private static func parseLog4jEvent(_ xml: String) -> LogEntry? {
        func extractAttr(_ name: String) -> String? {
            let pattern = "\(name)=\"([^\"]*)\""
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
                  let range = Range(match.range(at: 1), in: xml) else {
                return nil
            }
            return String(xml[range])
        }

        let logger = extractAttr("logger")
        let thread = extractAttr("thread")
        let levelStr = extractAttr("level") ?? "INFO"
        let tsMs = extractAttr("timestamp").flatMap(Int64.init)
        let timestamp = tsMs.map { Date(timeIntervalSince1970: Double($0) / 1000.0) } ?? Date()

        var message = ""
        if let msgStart = xml.range(of: "<log4j:Message>", options: .caseInsensitive),
           let msgEnd = xml.range(of: "</log4j:Message>", options: .caseInsensitive) {
            var inner = String(xml[msgStart.upperBound..<msgEnd.lowerBound])
            if inner.hasPrefix("<![CDATA[") && inner.hasSuffix("]]>") {
                inner = String(inner.dropFirst(9).dropLast(3))
            }
            message = inner
        }
        if let thrStart = xml.range(of: "<log4j:Throwable>", options: .caseInsensitive),
           let thrEnd = xml.range(of: "</log4j:Throwable>", options: .caseInsensitive) {
            var inner = String(xml[thrStart.upperBound..<thrEnd.lowerBound])
            if inner.hasPrefix("<![CDATA[") && inner.hasSuffix("]]>") {
                inner = String(inner.dropFirst(9).dropLast(3))
            }
            if !inner.isEmpty {
                message += (message.isEmpty ? "" : "\n") + inner
            }
        }

        return LogEntry(
            timestamp: timestamp,
            level: LogLevel.from(name: levelStr),
            thread: thread,
            logger: logger,
            message: message
        )
    }

    public static func detectPlainTextLevel(_ line: String, fallback: LogLevel = .info) -> LogLevel {
        if line.contains("/FATAL]") || line.contains("[FATAL]") || line.contains("FATAL:") {
            return .fatal
        }
        if line.contains("/ERROR]") || line.contains("[ERROR]") || line.contains("/SEVERE]") || line.contains("Exception in thread") {
            return .error
        }
        if line.contains("/WARN]") || line.contains("[WARN]") || line.contains("/WARNING]") {
            return .warning
        }
        if line.contains("/DEBUG]") || line.contains("[DEBUG]") {
            return .debug
        }
        if line.contains("/TRACE]") || line.contains("[TRACE]") {
            return .trace
        }
        if line.contains("/INFO]") || line.contains("[INFO]") {
            return .info
        }
        return fallback
    }
}

public struct LogCensor: Sendable {
    private let replacements: [(secret: String, placeholder: String)]

    public init(session: AuthSession? = nil, includeUserPaths: Bool = false) {
        var pairs: [(String, String)] = []
        if let session {
            if session.session != "-" && !session.session.isEmpty {
                pairs.append((session.session, "<SESSION ID>"))
            }
            if session.accessToken != "0" && !session.accessToken.isEmpty {
                pairs.append((session.accessToken, "<ACCESS TOKEN>"))
            }
            if !session.uuid.isEmpty {
                pairs.append((session.uuid, "<PROFILE ID>"))
            }
        }
        if includeUserPaths {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            if !home.isEmpty {
                pairs.append((home, "<HOME>"))
            }
            let user = NSUserName()
            if !user.isEmpty {
                pairs.append(("/Users/\(user)", "/Users/<USER>"))
            }
        }
        // Sort longest first to avoid partial overlapping replacement
        self.replacements = pairs.sorted { $0.0.count > $1.0.count }
    }

    public func censor(_ text: String) -> String {
        var out = text
        for (secret, placeholder) in replacements where !secret.isEmpty {
            out = out.replacingOccurrences(of: secret, with: placeholder)
        }
        return out
    }
}

public enum PasteUploader {
    public enum PasteError: Error, LocalizedError, Sendable {
        case failed(String)
        public var errorDescription: String? {
            if case .failed(let msg) = self { return msg }
            return nil
        }
    }

    /// Uploads anonymized logs to `https://api.mclo.gs/1/log` (Prism Launcher's default paste service).
    public static func uploadToMcLogs(content: String, session: AuthSession? = nil) async throws -> URL {
        let censor = LogCensor(session: session, includeUserPaths: true)
        let cleaned = censor.censor(content)

        var req = URLRequest(url: URL(string: "https://api.mclo.gs/1/log")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")

        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "content", value: cleaned)]
        req.httpBody = Data((comps.percentEncodedQuery ?? "").utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw PasteError.failed("mclo.gs returned HTTP \(http.statusCode)")
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["success"] as? Bool) == true,
              let urlStr = obj["url"] as? String,
              let url = URL(string: urlStr) else {
            let errMsg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? "Upload failed"
            throw PasteError.failed(errMsg)
        }
        return url
    }
}
