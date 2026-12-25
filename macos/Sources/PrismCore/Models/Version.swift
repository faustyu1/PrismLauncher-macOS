import Foundation

/// Version parser and comparator compatible with Prism Launcher's `Version` (handles Minecraft, Forge, Fabric, SemVer).
public struct PrismVersion: Sendable, Hashable, Comparable, CustomStringConvertible, Codable {
    public let rawValue: String

    private enum Token: Hashable, Comparable, Sendable {
        case number(Int)
        case text(String)

        static func < (lhs: Token, rhs: Token) -> Bool {
            switch (lhs, rhs) {
            case let (.number(a), .number(b)): return a < b
            case let (.text(a), .text(b)): return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
            case (.text, .number): return true
            case (.number, .text): return false
            }
        }
    }

    private let tokens: [Token]

    public init(_ rawValue: String) {
        self.rawValue = rawValue
        self.tokens = Self.tokenize(rawValue)
    }

    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(try container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func < (lhs: PrismVersion, rhs: PrismVersion) -> Bool {
        let count = max(lhs.tokens.count, rhs.tokens.count)
        for i in 0..<count {
            let l = i < lhs.tokens.count ? lhs.tokens[i] : .number(0)
            let r = i < rhs.tokens.count ? rhs.tokens[i] : .number(0)
            if l != r {
                return l < r
            }
        }
        return false
    }

    private static func tokenize(_ raw: String) -> [Token] {
        var result: [Token] = []
        var buffer = ""
        var inDigits: Bool?

        func flush() {
            guard !buffer.isEmpty else { return }
            if inDigits == true, let num = Int(buffer) {
                result.append(.number(num))
            } else {
                result.append(.text(buffer))
            }
            buffer = ""
        }

        for ch in raw {
            if ch == "." || ch == "-" || ch == "_" || ch == "+" || ch == " " {
                flush()
                inDigits = nil
                continue
            }
            let isDigit = ch.isASCII && ch.isNumber
            if let current = inDigits, current != isDigit {
                flush()
            }
            inDigits = isDigit
            buffer.append(ch)
        }
        flush()
        return result
    }
}
