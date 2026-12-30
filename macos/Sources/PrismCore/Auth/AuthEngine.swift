import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import AppKit

public struct DeviceCodeChallenge: Sendable, Equatable {
    public let deviceCode: String
    public let userCode: String
    public let verificationURI: URL
    public let expiresIn: Int
    public let interval: Int
}

public enum AuthEngineError: Error, LocalizedError, Sendable {
    case httpError(Int, String)
    case invalidResponse(String)
    case expired
    case cancelled
    case noMinecraftLicense
    case missingRefreshToken

    public var errorDescription: String? {
        switch self {
        case .httpError(let code, let body): return "Authentication request failed (HTTP \(code)): \(body)"
        case .invalidResponse(let msg): return "Invalid authentication response: \(msg)"
        case .expired: return "Authentication session expired. Please try again."
        case .cancelled: return "Authentication was cancelled."
        case .noMinecraftLicense: return "This Microsoft account does not own Minecraft: Java Edition."
        case .missingRefreshToken: return "Account has no refresh token. Please sign in again."
        }
    }
}

public enum QRCodeGenerator {
    public static func generateImage(from text: String, size: CGFloat = 180) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaleX = size / outputImage.extent.width
        let scaleY = size / outputImage.extent.height
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        let rep = NSCIImageRep(ciImage: scaled)
        let nsImage = NSImage(size: rep.size)
        nsImage.addRepresentation(rep)
        return nsImage
    }
}

/// Complete Microsoft OAuth (Device Code + Refresh) -> Xbox Live -> XSTS -> Minecraft Services authentication engine.
public actor AuthEngine {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Step 1: Microsoft Device Code Flow

    public func startDeviceCode(clientID: String) async throws -> DeviceCodeChallenge {
        let url = URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0/devicecode")!
        let form = formEncoded([
            "client_id": clientID,
            "scope": "XboxLive.SignIn XboxLive.offline_access"
        ])
        let data = try await postForm(url: url, body: form)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let deviceCode = obj["device_code"] as? String,
              let userCode = obj["user_code"] as? String,
              let uriStr = obj["verification_uri"] as? String,
              let uri = URL(string: uriStr) else {
            throw AuthEngineError.invalidResponse("Missing device_code or verification_uri")
        }
        return DeviceCodeChallenge(
            deviceCode: deviceCode,
            userCode: userCode,
            verificationURI: uri,
            expiresIn: (obj["expires_in"] as? Int) ?? 900,
            interval: max(3, (obj["interval"] as? Int) ?? 5)
        )
    }

    public func pollDeviceCode(
        challenge: DeviceCodeChallenge,
        clientID: String,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async throws -> MinecraftAccount {
        let deadline = Date().addingTimeInterval(TimeInterval(challenge.expiresIn))
        var pollInterval = challenge.interval

        onStatus?("Waiting for Microsoft sign-in…")
        while Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(for: .seconds(pollInterval))
            try Task.checkCancellation()

            let url = URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0/token")!
            let form = formEncoded([
                "client_id": clientID,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                "device_code": challenge.deviceCode
            ])

            let (data, status) = try await postFormRaw(url: url, body: form)
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if status == 200, let accessToken = obj["access_token"] as? String {
                let now = Int64(Date().timeIntervalSince1970)
                let expiresIn = Int64((obj["expires_in"] as? Int) ?? 3600)
                let msaToken = AccountToken(
                    iat: now,
                    exp: now + expiresIn,
                    token: accessToken,
                    refreshToken: obj["refresh_token"] as? String
                )
                return try await completeMinecraftChain(msaToken: msaToken, clientID: clientID, onStatus: onStatus)
            }

            let errorCode = obj["error"] as? String ?? ""
            switch errorCode {
            case "authorization_pending":
                continue
            case "slow_down":
                pollInterval += 5
                continue
            case "expired_token":
                throw AuthEngineError.expired
            case "authorization_declined":
                throw AuthEngineError.cancelled
            default:
                let desc = (obj["error_description"] as? String) ?? String(decoding: data, as: UTF8.self)
                throw AuthEngineError.httpError(status, desc)
            }
        }
        throw AuthEngineError.expired
    }

    // MARK: - Refresh Existing MSA Account

    public func refreshAccount(
        _ account: MinecraftAccount,
        fallbackClientID: String,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async throws -> MinecraftAccount {
        guard account.type == .msa else { return account }
        guard let refreshToken = account.msa?.refreshToken, !refreshToken.isEmpty else {
            throw AuthEngineError.missingRefreshToken
        }
        let clientID = (account.msaClientID?.isEmpty == false) ? account.msaClientID! : fallbackClientID

        onStatus?("Refreshing Microsoft token…")
        let url = URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0/token")!
        let form = formEncoded([
            "client_id": clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "scope": "XboxLive.SignIn XboxLive.offline_access"
        ])
        let data = try await postForm(url: url, body: form)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = obj["access_token"] as? String else {
            throw AuthEngineError.invalidResponse("Missing access_token in refresh response")
        }
        let now = Int64(Date().timeIntervalSince1970)
        let expiresIn = Int64((obj["expires_in"] as? Int) ?? 3600)
        let msaToken = AccountToken(
            iat: now,
            exp: now + expiresIn,
            token: accessToken,
            refreshToken: (obj["refresh_token"] as? String) ?? refreshToken
        )
        var updated = try await completeMinecraftChain(msaToken: msaToken, clientID: clientID, onStatus: onStatus)
        updated.active = account.active
        return updated
    }

    // MARK: - Xbox Live -> XSTS -> Minecraft Services Chain

    private func completeMinecraftChain(
        msaToken: AccountToken,
        clientID: String,
        onStatus: (@Sendable (String) -> Void)?
    ) async throws -> MinecraftAccount {
        // Step 2: Xbox Live User Auth
        onStatus?("Authenticating with Xbox Live…")
        let xblPayload: [String: Any] = [
            "Properties": [
                "AuthMethod": "RPS",
                "SiteName": "user.auth.xboxlive.com",
                "RpsTicket": "d=\(msaToken.token ?? "")"
            ],
            "RelyingParty": "http://auth.xboxlive.com",
            "TokenType": "JWT"
        ]
        let xblData = try await postJSON(
            url: URL(string: "https://user.auth.xboxlive.com/user/authenticate")!,
            json: xblPayload,
            extraHeaders: ["x-xbl-contract-version": "1"]
        )
        guard let xblObj = try? JSONSerialization.jsonObject(with: xblData) as? [String: Any],
              let xblToken = xblObj["Token"] as? String,
              let displayClaims = xblObj["DisplayClaims"] as? [String: Any],
              let xui = (displayClaims["xui"] as? [[String: Any]])?.first,
              let uhs = xui["uhs"] as? String else {
            throw AuthEngineError.invalidResponse("Invalid Xbox Live user authentication response")
        }

        let now = Int64(Date().timeIntervalSince1970)
        let utoken = AccountToken(iat: now, exp: now + 86400, token: xblToken, extra: ["uhs": .string(uhs)])

        // Step 3: XSTS Token for Minecraft Services
        onStatus?("Authorizing Xbox Security Token…")
        let xstsPayload: [String: Any] = [
            "Properties": [
                "SandboxId": "RETAIL",
                "UserTokens": [xblToken]
            ],
            "RelyingParty": "rp://api.minecraftservices.com/",
            "TokenType": "JWT"
        ]
        let xstsData = try await postJSON(
            url: URL(string: "https://xsts.auth.xboxlive.com/xsts/authorize")!,
            json: xstsPayload,
            extraHeaders: ["x-xbl-contract-version": "1"]
        )
        guard let xstsObj = try? JSONSerialization.jsonObject(with: xstsData) as? [String: Any],
              let xstsToken = xstsObj["Token"] as? String else {
            throw AuthEngineError.invalidResponse("Invalid XSTS authorization response")
        }
        let xrpMC = AccountToken(iat: now, exp: now + 86400, token: xstsToken, extra: ["uhs": .string(uhs)])

        // Step 4: Minecraft Launcher Login (matches PrismLauncher's LauncherLoginStep.cpp)
        onStatus?("Logging in to Minecraft Services…")
        let mcLoginPayload: [String: Any] = [
            "xtoken": "XBL3.0 x=\(uhs);\(xstsToken)",
            "platform": "PC_LAUNCHER"
        ]
        let mcLoginData = try await postJSON(
            url: URL(string: "https://api.minecraftservices.com/launcher/login")!,
            json: mcLoginPayload
        )
        guard let mcLoginObj = try? JSONSerialization.jsonObject(with: mcLoginData) as? [String: Any],
              let mcAccessToken = mcLoginObj["access_token"] as? String else {
            throw AuthEngineError.invalidResponse("Invalid Minecraft launcher/login response")
        }
        let mcExpiresIn = Int64((mcLoginObj["expires_in"] as? Int) ?? 86400)
        let yggToken = AccountToken(iat: now, exp: now + mcExpiresIn, token: mcAccessToken)

        // Step 5: Minecraft Profile & Skin
        onStatus?("Fetching Minecraft profile and skin…")
        let profile = try await fetchProfile(mcAccessToken: mcAccessToken)

        let entitlement = MinecraftEntitlement(
            ownsMinecraft: !profile.id.isEmpty,
            canPlayMinecraft: !profile.id.isEmpty
        )

        return MinecraftAccount(
            active: nil,
            type: .msa,
            msaClientID: clientID,
            msa: msaToken,
            utoken: utoken,
            xrpMC: xrpMC,
            ygg: yggToken,
            profile: profile,
            entitlement: entitlement
        )
    }

    public func fetchProfile(mcAccessToken: String) async throws -> MinecraftProfile {
        var req = URLRequest(url: URL(string: "https://api.minecraftservices.com/minecraft/profile")!)
        req.setValue("Bearer \(mcAccessToken)", forHTTPHeaderField: "Authorization")
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AuthEngineError.invalidResponse("No HTTP response for profile")
        }
        if http.statusCode == 404 {
            throw AuthEngineError.noMinecraftLicense
        }
        guard (200...299).contains(http.statusCode) else {
            throw AuthEngineError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = obj["id"] as? String,
              let name = obj["name"] as? String else {
            throw AuthEngineError.invalidResponse("Missing id or name in Minecraft profile")
        }

        var activeSkin = AccountSkin()
        if let skins = obj["skins"] as? [[String: Any]],
           let chosen = skins.first(where: { ($0["state"] as? String) == "ACTIVE" }) ?? skins.first {
            let skinURL = (chosen["url"] as? String ?? "")
                .replacingOccurrences(of: "http://textures.minecraft.net", with: "https://textures.minecraft.net")
            var skinB64: String?
            if let u = URL(string: skinURL), let (pngData, _) = try? await session.data(from: u) {
                skinB64 = pngData.base64EncodedString()
            }
            activeSkin = AccountSkin(
                id: chosen["id"] as? String ?? "",
                url: skinURL,
                variant: chosen["variant"] as? String ?? "CLASSIC",
                data: skinB64
            )
        }

        var capes: [AccountCape] = []
        var activeCapeID: String?
        if let rawCapes = obj["capes"] as? [[String: Any]] {
            for c in rawCapes {
                guard let cid = c["id"] as? String,
                      let rawURL = c["url"] as? String else { continue }
                let capeURL = rawURL.replacingOccurrences(of: "http://textures.minecraft.net", with: "https://textures.minecraft.net")
                let alias = c["alias"] as? String ?? cid
                var capeB64: String?
                if let u = URL(string: capeURL), let (pngData, _) = try? await session.data(from: u) {
                    capeB64 = pngData.base64EncodedString()
                }
                capes.append(AccountCape(id: cid, url: capeURL, alias: alias, data: capeB64))
                if (c["state"] as? String) == "ACTIVE" {
                    activeCapeID = cid
                }
            }
        }

        return MinecraftProfile(id: id, name: name, cape: activeCapeID, skin: activeSkin, capes: capes)
    }

    // MARK: - Skin & Cape Upload Services

    public func uploadSkin(mcAccessToken: String, pngData: Data, variant: String) async throws {
        let boundary = "PrismBoundary-\(UUID().uuidString)"
        var req = URLRequest(url: URL(string: "https://api.minecraftservices.com/minecraft/profile/skins")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(mcAccessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")

        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"variant\"\r\n\r\n".utf8))
        body.append(Data("\(variant.lowercased())\r\n".utf8))
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"skin.png\"\r\n".utf8))
        body.append(Data("Content-Type: image/png\r\n\r\n".utf8))
        body.append(pngData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        req.httpBody = body

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AuthEngineError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
    }

    public func setActiveCape(mcAccessToken: String, capeID: String?) async throws {
        var req = URLRequest(url: URL(string: "https://api.minecraftservices.com/minecraft/profile/capes/active")!)
        req.setValue("Bearer \(mcAccessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        if let capeID, !capeID.isEmpty {
            req.httpMethod = "PUT"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["capeId": capeID])
        } else {
            req.httpMethod = "DELETE"
        }
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AuthEngineError.httpError(http.statusCode, String(decoding: data, as: UTF8.self))
        }
    }

    // MARK: - HTTP Helpers

    /// Strict RFC 3986 / `application/x-www-form-urlencoded` encoder.
    /// Unlike `URLComponents.percentEncodedQuery`, this properly encodes `+`, `/`, `=`, `&`, etc.
    /// so Microsoft OAuth `refresh_token` values are never corrupted.
    public static func formEncode(_ params: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = params.keys.sorted().map { key -> String in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = (params[key] ?? "").addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }

    private func formEncoded(_ params: [String: String]) -> Data {
        Self.formEncode(params)
    }

    private func postFormRaw(url: URL, body: Data) async throws -> (Data, Int) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = body
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }

    private func postForm(url: URL, body: Data) async throws -> Data {
        let (data, status) = try await postFormRaw(url: url, body: body)
        guard (200...299).contains(status) else {
            throw AuthEngineError.httpError(status, "\(url.host ?? "")\(url.path): \(String(decoding: data, as: UTF8.self))")
        }
        return data
    }

    private func postJSON(url: URL, json: [String: Any], extraHeaders: [String: String] = [:]) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(PrismBuildInfo.userAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw AuthEngineError.httpError(status, "\(url.host ?? "")\(url.path): \(String(decoding: data, as: UTF8.self))")
        }
        return data
    }
}
