import Foundation

/// Bit-exact Swift port of `libraries/murmur2/src/MurmurHash2.cpp` used by CurseForge fingerprints.
public enum Murmur2 {
    private static let m: UInt32 = 0x5bd1e995
    private static let r: UInt32 = 24

    public static func curseForgeFingerprint(of data: Data) -> UInt32 {
        hash(data, seed: 1) { byte in
            byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x20
        }
    }

    public static func curseForgeFingerprint(ofFileAt url: URL) throws -> UInt32 {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return curseForgeFingerprint(of: data)
    }

    public static func hash(_ data: Data, seed: UInt32 = 1, filterOut: (UInt8) -> Bool = { _ in false }) -> UInt32 {
        var filtered: [UInt8] = []
        filtered.reserveCapacity(data.count)
        for byte in data where !filterOut(byte) {
            filtered.append(byte)
        }

        let length = UInt32(filtered.count)
        var h: UInt32 = seed ^ length
        var idx = 0
        var remaining = filtered.count

        while remaining >= 4 {
            var k = UInt32(filtered[idx])
                | (UInt32(filtered[idx + 1]) << 8)
                | (UInt32(filtered[idx + 2]) << 16)
                | (UInt32(filtered[idx + 3]) << 24)
            k = k &* m
            k ^= k >> r
            k = k &* m

            h = h &* m
            h ^= k

            idx += 4
            remaining -= 4
        }

        switch remaining {
        case 3:
            h ^= UInt32(filtered[idx + 2]) << 16
            h ^= UInt32(filtered[idx + 1]) << 8
            h ^= UInt32(filtered[idx])
            h = h &* m
        case 2:
            h ^= UInt32(filtered[idx + 1]) << 8
            h ^= UInt32(filtered[idx])
            h = h &* m
        case 1:
            h ^= UInt32(filtered[idx])
            h = h &* m
        default:
            break
        }

        h ^= h >> 13
        h = h &* m
        h ^= h >> 15
        return h
    }
}
