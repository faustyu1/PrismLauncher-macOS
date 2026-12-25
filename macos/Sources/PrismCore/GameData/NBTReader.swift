import Foundation
import zlib

public indirect enum NBTTag: Sendable, Equatable {
    case byte(Int8)
    case short(Int16)
    case int(Int32)
    case long(Int64)
    case float(Float)
    case double(Double)
    case byteArray([Int8])
    case string(String)
    case list([NBTTag])
    case compound([String: NBTTag])
    case intArray([Int32])
    case longArray([Int64])

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }
    public var intValue: Int32? {
        if case .int(let i) = self { return i }
        return nil
    }
    public var longValue: Int64? {
        if case .long(let l) = self { return l }
        return nil
    }
    public var byteValue: Int8? {
        if case .byte(let b) = self { return b }
        return nil
    }
    public var compoundValue: [String: NBTTag]? {
        if case .compound(let dict) = self { return dict }
        return nil
    }
    public var listValue: [NBTTag]? {
        if case .list(let arr) = self { return arr }
        return nil
    }

    public subscript(key: String) -> NBTTag? {
        compoundValue?[key]
    }
}

public enum NBTError: Error, LocalizedError, Sendable {
    case unexpectedEOF
    case invalidRootTag(UInt8)
    case unknownTagType(UInt8)
    case decompressionFailed

    public var errorDescription: String? {
        switch self {
        case .unexpectedEOF: return "Unexpected end of NBT stream."
        case .invalidRootTag(let id): return "Expected root Compound tag (10), found \(id)."
        case .unknownTagType(let id): return "Unknown NBT tag type \(id)."
        case .decompressionFailed: return "Failed to decompress GZip NBT data."
        }
    }
}

public enum GZipCodec {
    public static func isGZip(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
    }

    public static func decompress(_ data: Data) throws -> Data {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        let status = inflateInit2_(&stream, 16 + MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw NBTError.decompressionFailed }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let rc: Int32 = data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var ret: Int32 = Z_OK
            repeat {
                let produced: Int = buffer.withUnsafeMutableBytes { outBuf in
                    stream.next_out = outBuf.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    ret = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
            } while ret == Z_OK
            return ret
        }

        guard rc == Z_STREAM_END || rc == Z_OK else {
            throw NBTError.decompressionFailed
        }
        return output
    }

    public static func compress(_ data: Data) throws -> Data {
        var stream = z_stream()
        let status = deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 16 + MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw NBTError.decompressionFailed }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let rc: Int32 = data.withUnsafeBytes { rawInput in
            let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var ret: Int32 = Z_OK
            repeat {
                let produced: Int = buffer.withUnsafeMutableBytes { outBuf in
                    stream.next_out = outBuf.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    ret = deflate(&stream, Z_FINISH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
            } while ret == Z_OK
            return ret
        }

        guard rc == Z_STREAM_END else {
            throw NBTError.decompressionFailed
        }
        return output
    }
}

public enum NBTCodec {
    public static func decode(data: Data) throws -> NBTTag {
        let raw = GZipCodec.isGZip(data) ? try GZipCodec.decompress(data) : data
        var cursor = BinaryReader(bytes: [UInt8](raw))
        let rootType = try cursor.readUInt8()
        guard rootType == 10 else { throw NBTError.invalidRootTag(rootType) }
        _ = try cursor.readString() // root name
        return try readPayload(type: 10, reader: &cursor)
    }

    public static func encode(root: NBTTag, rootName: String = "", gzip: Bool = false) throws -> Data {
        var out = Data()
        out.append(10)
        writeString(rootName, to: &out)
        writePayload(root, to: &out)
        return gzip ? try GZipCodec.compress(out) : out
    }

    private static func readPayload(type: UInt8, reader: inout BinaryReader) throws -> NBTTag {
        switch type {
        case 1: return .byte(Int8(bitPattern: try reader.readUInt8()))
        case 2: return .short(Int16(bitPattern: try reader.readUInt16BE()))
        case 3: return .int(Int32(bitPattern: try reader.readUInt32BE()))
        case 4: return .long(Int64(bitPattern: try reader.readUInt64BE()))
        case 5: return .float(Float(bitPattern: try reader.readUInt32BE()))
        case 6: return .double(Double(bitPattern: try reader.readUInt64BE()))
        case 7:
            let len = Int(Int32(bitPattern: try reader.readUInt32BE()))
            let bytes = try reader.readBytes(count: max(0, len)).map { Int8(bitPattern: $0) }
            return .byteArray(bytes)
        case 8: return .string(try reader.readString())
        case 9:
            let elemType = try reader.readUInt8()
            let len = Int(Int32(bitPattern: try reader.readUInt32BE()))
            var items: [NBTTag] = []
            if len > 0 {
                items.reserveCapacity(len)
                for _ in 0..<len {
                    items.append(try readPayload(type: elemType, reader: &reader))
                }
            }
            return .list(items)
        case 10:
            var dict: [String: NBTTag] = [:]
            while true {
                let tagType = try reader.readUInt8()
                if tagType == 0 { break }
                let name = try reader.readString()
                dict[name] = try readPayload(type: tagType, reader: &reader)
            }
            return .compound(dict)
        case 11:
            let len = Int(Int32(bitPattern: try reader.readUInt32BE()))
            var arr: [Int32] = []
            if len > 0 {
                arr.reserveCapacity(len)
                for _ in 0..<len { arr.append(Int32(bitPattern: try reader.readUInt32BE())) }
            }
            return .intArray(arr)
        case 12:
            let len = Int(Int32(bitPattern: try reader.readUInt32BE()))
            var arr: [Int64] = []
            if len > 0 {
                arr.reserveCapacity(len)
                for _ in 0..<len { arr.append(Int64(bitPattern: try reader.readUInt64BE())) }
            }
            return .longArray(arr)
        default:
            throw NBTError.unknownTagType(type)
        }
    }

    private static func tagTypeID(_ tag: NBTTag) -> UInt8 {
        switch tag {
        case .byte: return 1
        case .short: return 2
        case .int: return 3
        case .long: return 4
        case .float: return 5
        case .double: return 6
        case .byteArray: return 7
        case .string: return 8
        case .list: return 9
        case .compound: return 10
        case .intArray: return 11
        case .longArray: return 12
        }
    }

    private static func writePayload(_ tag: NBTTag, to out: inout Data) {
        switch tag {
        case .byte(let v): out.append(UInt8(bitPattern: v))
        case .short(let v): writeBE(UInt16(bitPattern: v), to: &out)
        case .int(let v): writeBE(UInt32(bitPattern: v), to: &out)
        case .long(let v): writeBE(UInt64(bitPattern: v), to: &out)
        case .float(let v): writeBE(v.bitPattern, to: &out)
        case .double(let v): writeBE(v.bitPattern, to: &out)
        case .byteArray(let arr):
            writeBE(UInt32(bitPattern: Int32(arr.count)), to: &out)
            for b in arr { out.append(UInt8(bitPattern: b)) }
        case .string(let s):
            writeString(s, to: &out)
        case .list(let items):
            let elemID = items.first.map(tagTypeID) ?? 0
            out.append(elemID)
            writeBE(UInt32(bitPattern: Int32(items.count)), to: &out)
            for item in items { writePayload(item, to: &out) }
        case .compound(let dict):
            for key in dict.keys.sorted() {
                if let value = dict[key] {
                    out.append(tagTypeID(value))
                    writeString(key, to: &out)
                    writePayload(value, to: &out)
                }
            }
            out.append(0)
        case .intArray(let arr):
            writeBE(UInt32(bitPattern: Int32(arr.count)), to: &out)
            for v in arr { writeBE(UInt32(bitPattern: v), to: &out) }
        case .longArray(let arr):
            writeBE(UInt32(bitPattern: Int32(arr.count)), to: &out)
            for v in arr { writeBE(UInt64(bitPattern: v), to: &out) }
        }
    }

    private static func writeString(_ s: String, to out: inout Data) {
        let bytes = Data(s.utf8)
        writeBE(UInt16(bytes.count), to: &out)
        out.append(bytes)
    }

    private static func writeBE<T: FixedWidthInteger>(_ value: T, to out: inout Data) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
    }

    private struct BinaryReader {
        let bytes: [UInt8]
        var offset: Int = 0

        mutating func readUInt8() throws -> UInt8 {
            guard offset < bytes.count else { throw NBTError.unexpectedEOF }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func readBytes(count: Int) throws -> [UInt8] {
            guard count >= 0, offset + count <= bytes.count else { throw NBTError.unexpectedEOF }
            let slice = Array(bytes[offset..<(offset + count)])
            offset += count
            return slice
        }

        mutating func readUInt16BE() throws -> UInt16 {
            let b = try readBytes(count: 2)
            return (UInt16(b[0]) << 8) | UInt16(b[1])
        }

        mutating func readUInt32BE() throws -> UInt32 {
            let b = try readBytes(count: 4)
            return (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
        }

        mutating func readUInt64BE() throws -> UInt64 {
            let b = try readBytes(count: 8)
            var v: UInt64 = 0
            for byte in b { v = (v << 8) | UInt64(byte) }
            return v
        }

        mutating func readString() throws -> String {
            let len = Int(try readUInt16BE())
            let data = try readBytes(count: len)
            return String(decoding: data, as: UTF8.self)
        }
    }
}

public struct MinecraftWorldInfo: Identifiable, Sendable, Equatable {
    public var id: String { folderName }
    public let folderName: String
    public let folderURL: URL
    public let name: String
    public let gameMode: String
    public let versionName: String
    public let seed: Int64?
    public let lastPlayed: Date?
    public let iconURL: URL?

    public static func scanWorlds(in instance: MinecraftInstance) -> [MinecraftWorldInfo] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(
            at: instance.savesDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var worlds: [MinecraftWorldInfo] = []
        for dir in dirs {
            let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let levelDat = dir.appendingPathComponent("level.dat")
            guard fm.fileExists(atPath: levelDat.path),
                  let data = try? Data(contentsOf: levelDat),
                  let root = try? NBTCodec.decode(data: data),
                  let levelData = root["Data"] else {
                continue
            }

            let folderName = dir.lastPathComponent
            let name = levelData["LevelName"]?.stringValue ?? folderName
            let gameType = levelData["GameType"]?.intValue ?? 0
            let modeName: String
            switch gameType {
            case 0: modeName = "Survival"
            case 1: modeName = "Creative"
            case 2: modeName = "Adventure"
            case 3: modeName = "Spectator"
            default: modeName = "Unknown"
            }
            let versionName = levelData["Version"]?["Name"]?.stringValue ?? ""
            let seed = levelData["WorldGenSettings"]?["seed"]?.longValue ?? levelData["RandomSeed"]?.longValue
            let lastPlayedMs = levelData["LastPlayed"]?.longValue ?? 0
            let lastPlayed = lastPlayedMs > 0 ? Date(timeIntervalSince1970: Double(lastPlayedMs) / 1000.0) : nil
            let icon = dir.appendingPathComponent("icon.png")
            let iconURL = fm.fileExists(atPath: icon.path) ? icon : nil

            worlds.append(MinecraftWorldInfo(
                folderName: folderName,
                folderURL: dir,
                name: name,
                gameMode: modeName,
                versionName: versionName,
                seed: seed,
                lastPlayed: lastPlayed,
                iconURL: iconURL
            ))
        }
        return worlds.sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
    }

    public static func backupWorld(_ world: MinecraftWorldInfo, to zipURL: URL) throws {
        if FileManager.default.fileExists(atPath: zipURL.path) {
            try FileManager.default.removeItem(at: zipURL)
        }
        let proc = Process()
        proc.currentDirectoryURL = world.folderURL.deletingLastPathComponent()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        proc.arguments = ["-r", "-q", zipURL.path, world.folderName]
        try proc.run()
        proc.waitUntilExit()
    }
}

public struct SavedServerEntry: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var ip: String
    public var iconBase64: String?

    public init(id: UUID = UUID(), name: String, ip: String, iconBase64: String? = nil) {
        self.id = id
        self.name = name
        self.ip = ip
        self.iconBase64 = iconBase64
    }

    public var hostAndPort: (host: String, port: UInt16) {
        let parts = ip.split(separator: ":", maxSplits: 1)
        let host = String(parts.first ?? "")
        let port = parts.count == 2 ? (UInt16(parts[1]) ?? 25565) : 25565
        return (host, port)
    }

    public static func loadServers(from url: URL) -> [SavedServerEntry] {
        guard let data = try? Data(contentsOf: url),
              let root = try? NBTCodec.decode(data: data),
              let list = root["servers"]?.listValue else {
            return []
        }
        return list.compactMap { item in
            guard let name = item["name"]?.stringValue,
                  let ip = item["ip"]?.stringValue else { return nil }
            return SavedServerEntry(name: name, ip: ip, iconBase64: item["icon"]?.stringValue)
        }
    }

    public static func saveServers(_ servers: [SavedServerEntry], to url: URL) throws {
        let tags: [NBTTag] = servers.map { s in
            var dict: [String: NBTTag] = [
                "name": .string(s.name),
                "ip": .string(s.ip)
            ]
            if let icon = s.iconBase64, !icon.isEmpty {
                dict["icon"] = .string(icon)
            }
            return .compound(dict)
        }
        let root: NBTTag = .compound(["servers": .list(tags)])
        let data = try NBTCodec.encode(root: root, rootName: "", gzip: false)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
