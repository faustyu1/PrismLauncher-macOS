import Foundation
import Network

public struct ServerPingResult: Sendable, Equatable {
    public let motd: String
    public let versionName: String
    public let onlinePlayers: Int
    public let maxPlayers: Int
    public let latencyMs: Int
    public let faviconBase64: String?

    public init(
        motd: String,
        versionName: String,
        onlinePlayers: Int,
        maxPlayers: Int,
        latencyMs: Int,
        faviconBase64: String? = nil
    ) {
        self.motd = motd
        self.versionName = versionName
        self.onlinePlayers = onlinePlayers
        self.maxPlayers = maxPlayers
        self.latencyMs = latencyMs
        self.faviconBase64 = faviconBase64
    }
}

public enum ServerPingError: Error, LocalizedError, Sendable {
    case invalidAddress
    case timeout
    case malformedPacket
    case connectionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return "Invalid server address."
        case .timeout: return "Server did not respond in time."
        case .malformedPacket: return "Received malformed status packet."
        case .connectionFailed(let msg): return msg
        }
    }
}

/// Native async Minecraft Server List Ping (SLP) over Apple's `Network.framework`.
public enum ServerPinger {
    public static func encodeVarInt(_ value: Int) -> Data {
        var v = UInt32(bitPattern: Int32(value))
        var out = Data()
        while true {
            if (v & ~0x7F) == 0 {
                out.append(UInt8(v))
                return out
            }
            out.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
    }

    public static func decodeVarInt(from bytes: [UInt8], offset: inout Int) -> Int? {
        var numRead = 0
        var result: UInt32 = 0
        while true {
            guard offset < bytes.count, numRead < 5 else { return nil }
            let read = bytes[offset]
            offset += 1
            result |= UInt32(read & 0x7F) << (7 * numRead)
            numRead += 1
            if (read & 0x80) == 0 {
                return Int(Int32(bitPattern: result))
            }
        }
    }

    public static func buildHandshakeAndStatusRequest(host: String, port: UInt16, protocolVersion: Int = 767) -> Data {
        var payload = Data()
        payload.append(encodeVarInt(0x00)) // Handshake packet ID
        payload.append(encodeVarInt(protocolVersion))
        let hostData = Data(host.utf8)
        payload.append(encodeVarInt(hostData.count))
        payload.append(hostData)
        var bePort = port.bigEndian
        withUnsafeBytes(of: &bePort) { payload.append(contentsOf: $0) }
        payload.append(encodeVarInt(1)) // Next state: Status

        var framed = encodeVarInt(payload.count)
        framed.append(payload)

        // Status Request packet (length=1, id=0x00)
        framed.append(contentsOf: [0x01, 0x00])
        return framed
    }

    public static func parseStatusJSON(_ jsonData: Data, latencyMs: Int) throws -> ServerPingResult {
        guard let obj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw ServerPingError.malformedPacket
        }
        let versionObj = obj["version"] as? [String: Any]
        let playersObj = obj["players"] as? [String: Any]

        let motd = extractPlainText(from: obj["description"])
            .replacingOccurrences(of: #"§[0-9a-fk-or]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let rawFavicon = obj["favicon"] as? String
        let faviconB64 = rawFavicon?.replacingOccurrences(of: "data:image/png;base64,", with: "")

        return ServerPingResult(
            motd: motd,
            versionName: (versionObj?["name"] as? String) ?? "",
            onlinePlayers: (playersObj?["online"] as? Int) ?? 0,
            maxPlayers: (playersObj?["max"] as? Int) ?? 0,
            latencyMs: latencyMs,
            faviconBase64: faviconB64
        )
    }

    private static func extractPlainText(from value: Any?) -> String {
        if let s = value as? String { return s }
        if let dict = value as? [String: Any] {
            var out = (dict["text"] as? String) ?? ""
            if let extra = dict["extra"] as? [Any] {
                for item in extra { out += extractPlainText(from: item) }
            }
            return out
        }
        return ""
    }

    public static func ping(host: String, port: UInt16 = 25565, timeoutSeconds: Double = 5.0) async throws -> ServerPingResult {
        guard !host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw ServerPingError.invalidAddress
        }

        return try await withCheckedThrowingContinuation { continuation in
            let session = PingSession(
                host: host,
                port: port,
                nwPort: nwPort,
                timeoutSeconds: timeoutSeconds,
                continuation: continuation
            )
            session.start()
        }
    }

    private final class PingSession: @unchecked Sendable {
        private let lock = NSLock()
        private let host: String
        private let port: UInt16
        private let connection: NWConnection
        private let queue: DispatchQueue
        private let startTime = Date()
        private let timeoutSeconds: Double
        private var continuation: CheckedContinuation<ServerPingResult, Error>?
        private var accumulated = Data()

        init(
            host: String,
            port: UInt16,
            nwPort: NWEndpoint.Port,
            timeoutSeconds: Double,
            continuation: CheckedContinuation<ServerPingResult, Error>
        ) {
            self.host = host
            self.port = port
            self.timeoutSeconds = timeoutSeconds
            self.continuation = continuation
            self.connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            self.queue = DispatchQueue(label: "org.prismlauncher.slp.\(UUID().uuidString)")
        }

        func start() {
            queue.asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                self?.finish(with: .failure(ServerPingError.timeout))
            }

            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let packet = ServerPinger.buildHandshakeAndStatusRequest(host: self.host, port: self.port)
                    self.connection.send(content: packet, completion: .contentProcessed { [weak self] sendErr in
                        guard let self else { return }
                        if let sendErr {
                            self.finish(with: .failure(ServerPingError.connectionFailed(sendErr.localizedDescription)))
                        } else {
                            self.receiveNext()
                        }
                    })
                case .failed(let err):
                    self.finish(with: .failure(ServerPingError.connectionFailed(err.localizedDescription)))
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }

        private func receiveNext() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
                guard let self else { return }
                if let error {
                    self.finish(with: .failure(ServerPingError.connectionFailed(error.localizedDescription)))
                    return
                }
                if let content {
                    self.accumulated.append(content)
                    let bytes = [UInt8](self.accumulated)
                    var off = 0
                    if let packetLen = ServerPinger.decodeVarInt(from: bytes, offset: &off),
                       bytes.count >= off + packetLen {
                        let packetID = ServerPinger.decodeVarInt(from: bytes, offset: &off)
                        let jsonLen = ServerPinger.decodeVarInt(from: bytes, offset: &off)
                        if packetID == 0, let jsonLen, off + jsonLen <= bytes.count {
                            let jsonSlice = Data(bytes[off..<(off + jsonLen)])
                            let ms = max(1, Int(Date().timeIntervalSince(self.startTime) * 1000))
                            do {
                                let parsed = try ServerPinger.parseStatusJSON(jsonSlice, latencyMs: ms)
                                self.finish(with: .success(parsed))
                            } catch {
                                self.finish(with: .failure(error))
                            }
                            return
                        }
                    }
                }
                if isComplete {
                    self.finish(with: .failure(ServerPingError.malformedPacket))
                } else {
                    self.receiveNext()
                }
            }
        }

        private func finish(with result: Result<ServerPingResult, Error>) {
            lock.lock()
            let cont = continuation
            continuation = nil
            lock.unlock()
            if cont != nil {
                connection.cancel()
                cont?.resume(with: result)
            }
        }
    }
}
