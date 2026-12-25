import Foundation
import Observation

public enum AccountType: String, Codable, Sendable {
    case msa = "MSA"
    case offline = "Offline"
}

public enum AccountState: String, Sendable {
    case unchecked
    case offline
    case working
    case online
    case expired
    case errored
}

public enum LaunchMode: String, Sendable {
    case normal
    case offline
    case demo
}

public struct MinecraftTarget: Sendable, Equatable {
    public var address: String?
    public var port: UInt16
    public var world: String?

    public init(address: String? = nil, port: UInt16 = 25565, world: String? = nil) {
        self.address = address
        self.port = port
        self.world = world
    }
}

public struct AuthSession: Sendable, Equatable {
    public var username: String
    public var playerName: String
    public var uuid: String
    public var accessToken: String
    public var session: String
    public var userType: String
    public var launchMode: LaunchMode
    public var wantsOnline: Bool

    public init(
        username: String,
        playerName: String,
        uuid: String,
        accessToken: String,
        session: String? = nil,
        userType: String = "msa",
        launchMode: LaunchMode = .normal,
        wantsOnline: Bool = true
    ) {
        self.username = username
        self.playerName = playerName
        self.uuid = uuid
        self.accessToken = accessToken
        self.session = session ?? (accessToken == "0" ? "-" : "token:\(accessToken):\(uuid)")
        self.userType = userType
        self.launchMode = launchMode
        self.wantsOnline = wantsOnline
    }
}

public struct AccountToken: Codable, Sendable, Equatable {
    public var iat: Int64?
    public var exp: Int64?
    public var token: String?
    public var refreshToken: String?
    public var extra: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case iat, exp, token, extra
        case refreshToken = "refresh_token"
    }

    public init(
        iat: Int64? = nil,
        exp: Int64? = nil,
        token: String? = nil,
        refreshToken: String? = nil,
        extra: [String: JSONValue]? = nil
    ) {
        self.iat = iat
        self.exp = exp
        self.token = token
        self.refreshToken = refreshToken
        self.extra = extra
    }

    public var isExpired: Bool {
        guard let exp else { return false }
        return Date().timeIntervalSince1970 >= Double(exp - 60)
    }

    public var isEmpty: Bool {
        (token?.isEmpty ?? true) && (refreshToken?.isEmpty ?? true) && (extra?.isEmpty ?? true)
    }
}

/// Arbitrary JSON value for preserving `token.extra` fields in `accounts.json` v3 without data loss.
public enum JSONValue: Codable, Sendable, Equatable {
    case string(String)
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

public struct AccountSkin: Codable, Sendable, Equatable {
    public var id: String
    public var url: String
    public var variant: String
    public var data: String? // Base64 PNG

    public init(id: String = "", url: String = "", variant: String = "CLASSIC", data: String? = nil) {
        self.id = id
        self.url = url.replacingOccurrences(of: "http://textures.minecraft.net", with: "https://textures.minecraft.net")
        self.variant = variant
        self.data = data
    }

    public var pngData: Data? {
        guard let data, !data.isEmpty else { return nil }
        return Data(base64Encoded: data)
    }
}

public struct AccountCape: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var url: String
    public var alias: String
    public var data: String? // Base64 PNG

    public init(id: String, url: String, alias: String, data: String? = nil) {
        self.id = id
        self.url = url.replacingOccurrences(of: "http://textures.minecraft.net", with: "https://textures.minecraft.net")
        self.alias = alias
        self.data = data
    }

    public var pngData: Data? {
        guard let data, !data.isEmpty else { return nil }
        return Data(base64Encoded: data)
    }
}

public struct MinecraftProfile: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var cape: String?
    public var skin: AccountSkin
    public var capes: [AccountCape]

    public init(
        id: String = "",
        name: String = "",
        cape: String? = nil,
        skin: AccountSkin = AccountSkin(),
        capes: [AccountCape] = []
    ) {
        self.id = id
        self.name = name
        self.cape = cape
        self.skin = skin
        self.capes = capes
    }

    enum CodingKeys: String, CodingKey {
        case id, name, cape, skin, capes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? ""
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.cape = try? c.decodeIfPresent(String.self, forKey: .cape)
        self.skin = (try? c.decode(AccountSkin.self, forKey: .skin)) ?? AccountSkin()
        self.capes = (try? c.decode([AccountCape].self, forKey: .capes)) ?? []
    }
}

public struct MinecraftEntitlement: Codable, Sendable, Equatable {
    public var ownsMinecraft: Bool
    public var canPlayMinecraft: Bool

    public init(ownsMinecraft: Bool = false, canPlayMinecraft: Bool = false) {
        self.ownsMinecraft = ownsMinecraft
        self.canPlayMinecraft = canPlayMinecraft
    }
}

public struct MinecraftAccount: Codable, Sendable, Equatable, Identifiable {
    public var active: Bool?
    public var type: AccountType
    public var msaClientID: String?
    public var msa: AccountToken?
    public var utoken: AccountToken?
    public var xrpMC: AccountToken?
    public var ygg: AccountToken?
    public var profile: MinecraftProfile?
    public var entitlement: MinecraftEntitlement?

    enum CodingKeys: String, CodingKey {
        case active, type, msa, utoken, ygg, profile, entitlement
        case msaClientID = "msa-client-id"
        case xrpMC = "xrp-mc"
    }

    public var id: String {
        if let pid = profile?.id, !pid.isEmpty { return "\(type.rawValue):\(pid)" }
        if let name = profile?.name, !name.isEmpty { return "\(type.rawValue):\(name)" }
        return "\(type.rawValue):\(ygg?.token ?? "unknown")"
    }

    public var profileName: String {
        let name = profile?.name ?? ""
        return name.isEmpty ? "No Minecraft Profile" : name
    }

    public var profileUUID: String {
        profile?.id ?? ""
    }

    public var accessToken: String {
        ygg?.token ?? "0"
    }

    public var isDefault: Bool {
        active == true
    }

    public var ownsMinecraft: Bool {
        if type == .offline { return false }
        return entitlement?.ownsMinecraft ?? !(profile?.id.isEmpty ?? true)
    }

    public func makeAuthSession(launchMode: LaunchMode, offlineNameOverride: String? = nil) -> AuthSession {
        if type == .offline || launchMode == .offline {
            let name = (offlineNameOverride?.isEmpty == false ? offlineNameOverride! : profileName)
            let uuid = profileUUID.isEmpty ? Self.offlineUUID(for: name) : profileUUID
            return AuthSession(
                username: name,
                playerName: name,
                uuid: uuid,
                accessToken: "0",
                session: "-",
                userType: "msa",
                launchMode: .offline,
                wantsOnline: false
            )
        }
        return AuthSession(
            username: profileName,
            playerName: profileName,
            uuid: profileUUID,
            accessToken: accessToken,
            userType: "msa",
            launchMode: launchMode,
            wantsOnline: true
        )
    }

    public static func makeOffline(username: String) -> MinecraftAccount {
        let uuid = offlineUUID(for: username)
        return MinecraftAccount(
            active: nil,
            type: .offline,
            ygg: AccountToken(iat: Int64(Date().timeIntervalSince1970), token: "0"),
            profile: MinecraftProfile(id: uuid, name: username, skin: AccountSkin(), capes: []),
            entitlement: MinecraftEntitlement(ownsMinecraft: false, canPlayMinecraft: true)
        )
    }

    /// Standard Minecraft offline UUID (v3-style deterministic hex from `OfflinePlayer:<name>`).
    public static func offlineUUID(for name: String) -> String {
        let input = Data("OfflinePlayer:\(name)".utf8)
        var bytes = Array(insecureMD5(input))
        bytes[6] = (bytes[6] & 0x0F) | 0x30
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func insecureMD5(_ data: Data) -> [UInt8] {
        // Pure Swift RFC 1321 MD5 (avoids CommonCrypto/CryptoKit deprecation warnings while matching Minecraft offline UUIDs)
        var message = [UInt8](data)
        let originalBitLength = UInt64(message.count) * 8
        message.append(0x80)
        while (message.count % 64) != 56 { message.append(0) }
        for i in 0..<8 {
            message.append(UInt8((originalBitLength >> (i * 8)) & 0xFF))
        }

        let s: [UInt32] = [
            7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
            5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20,
            4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
            6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
        ]
        let k: [UInt32] = [
            0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
            0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
            0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
            0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
            0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
            0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
            0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
            0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391
        ]

        var a0: UInt32 = 0x67452301
        var b0: UInt32 = 0xefcdab89
        var c0: UInt32 = 0x98badcfe
        var d0: UInt32 = 0x10325476

        for chunkStart in stride(from: 0, to: message.count, by: 64) {
            var m = [UInt32](repeating: 0, count: 16)
            for j in 0..<16 {
                let idx = chunkStart + j * 4
                m[j] = UInt32(message[idx])
                    | (UInt32(message[idx + 1]) << 8)
                    | (UInt32(message[idx + 2]) << 16)
                    | (UInt32(message[idx + 3]) << 24)
            }
            var a = a0, b = b0, c = c0, d = d0
            for i in 0..<64 {
                let f: UInt32
                let g: Int
                switch i {
                case 0..<16:
                    f = (b & c) | ((~b) & d); g = i
                case 16..<32:
                    f = (d & b) | ((~d) & c); g = (5 * i + 1) % 16
                case 32..<48:
                    f = b ^ c ^ d; g = (3 * i + 5) % 16
                default:
                    f = c ^ (b | (~d)); g = (7 * i) % 16
                }
                let temp = d
                d = c
                c = b
                let sum = a &+ f &+ k[i] &+ m[g]
                let shift = s[i]
                b = b &+ ((sum << shift) | (sum >> (32 - shift)))
                a = temp
            }
            a0 = a0 &+ a; b0 = b0 &+ b; c0 = c0 &+ c; d0 = d0 &+ d
        }

        var digest = [UInt8]()
        digest.reserveCapacity(16)
        for val in [a0, b0, c0, d0] {
            digest.append(UInt8(val & 0xFF))
            digest.append(UInt8((val >> 8) & 0xFF))
            digest.append(UInt8((val >> 16) & 0xFF))
            digest.append(UInt8((val >> 24) & 0xFF))
        }
        return digest
    }
}

public struct AccountsFileV3: Codable, Sendable, Equatable {
    public var formatVersion: Int
    public var accounts: [MinecraftAccount]

    public init(formatVersion: Int = 3, accounts: [MinecraftAccount] = []) {
        self.formatVersion = formatVersion
        self.accounts = accounts
    }

    public static func load(from url: URL) throws -> AccountsFileV3 {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(AccountsFileV3.self, from: data)
    }

    public func save(to url: URL, createBackup: Bool = true) throws {
        if createBackup {
            PrismPaths.ensureBackupIfNeeded(for: url)
        }
        let dir = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
        // Enforce 0600 permissions for account token security
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

@MainActor
@Observable
public final class AccountStore {
    public let paths: PrismPaths
    public private(set) var accounts: [MinecraftAccount] = []
    public var states: [String: AccountState] = [:]

    public init(paths: PrismPaths) {
        self.paths = paths
        reload()
    }

    public var defaultAccount: MinecraftAccount? {
        accounts.first(where: { $0.isDefault }) ?? accounts.first
    }

    public var hasValidMSAccount: Bool {
        accounts.contains { $0.type == .msa && $0.ownsMinecraft }
    }

    public func reload() {
        guard FileManager.default.fileExists(atPath: paths.accountsFile.path),
              let file = try? AccountsFileV3.load(from: paths.accountsFile) else {
            accounts = []
            return
        }
        accounts = file.accounts
        for acc in accounts {
            states[acc.id] = acc.type == .offline ? .offline : (acc.ygg?.isExpired == true ? .expired : .online)
        }
    }

    public func save() throws {
        let file = AccountsFileV3(formatVersion: 3, accounts: accounts)
        try file.save(to: paths.accountsFile, createBackup: true)
    }

    public func upsertAccount(_ account: MinecraftAccount, makeDefaultIfEmpty: Bool = true) throws {
        var acc = account
        if let idx = accounts.firstIndex(where: { $0.id == acc.id }) {
            let wasDefault = accounts[idx].isDefault
            acc.active = wasDefault ? true : acc.active
            accounts[idx] = acc
        } else {
            if makeDefaultIfEmpty && defaultAccount == nil {
                acc.active = true
            }
            accounts.append(acc)
        }
        states[acc.id] = acc.type == .offline ? .offline : .online
        try save()
    }

    public func addOfflineAccount(username: String) throws -> MinecraftAccount {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let acc = MinecraftAccount.makeOffline(username: trimmed)
        try upsertAccount(acc)
        return acc
    }

    public func setDefaultAccount(id: String) throws {
        for idx in accounts.indices {
            accounts[idx].active = (accounts[idx].id == id) ? true : nil
        }
        try save()
    }

    public func removeAccount(id: String) throws {
        let wasDefault = accounts.first(where: { $0.id == id })?.isDefault == true
        accounts.removeAll { $0.id == id }
        states.removeValue(forKey: id)
        if wasDefault, !accounts.isEmpty {
            accounts[0].active = true
        }
        try save()
    }
}
