import Foundation

// MARK: - Sign-in without a password (docs/API.md «Innlogging uten passord (v2)»)

/// `SystemInfo.auth` – which passwordless sign-in methods the server offers.
struct AuthCapabilities: Codable, Hashable, Sendable {
    var passkeys: Bool
    var deviceLogin: Bool
    var skjoldId: SkjoldIDInfo

    init(passkeys: Bool = false, deviceLogin: Bool = false, skjoldId: SkjoldIDInfo = SkjoldIDInfo()) {
        self.passkeys = passkeys
        self.deviceLogin = deviceLogin
        self.skjoldId = skjoldId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        passkeys = c.value(.passkeys, false)
        deviceLogin = c.value(.deviceLogin, false)
        skjoldId = c.value(.skjoldId, SkjoldIDInfo())
    }

    enum CodingKeys: String, CodingKey { case passkeys, deviceLogin, skjoldId }
}

struct SkjoldIDInfo: Codable, Hashable, Sendable {
    var enabled: Bool
    var label: String
    /// Serveren er koblet til Skjold Cloud: «Logg inn med passkey» bruker den universelle Skjold-passkeyen
    /// (OIDC med `login_hint=passkey`, docs/UNIVERSELL_PASSKEY.md i skjold-repoet).
    var passkey: Bool
    /// `<cloud>/konto/?side=sikkerhet` – der den universelle passkeyen administreres.
    var passkeyAccountUrl: String?

    init(enabled: Bool = false, label: String = "", passkey: Bool = false, passkeyAccountUrl: String? = nil) {
        self.enabled = enabled
        self.label = label
        self.passkey = passkey
        self.passkeyAccountUrl = passkeyAccountUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.value(.enabled, false)
        label = c.value(.label, "")
        passkey = c.value(.passkey, false)
        passkeyAccountUrl = try? c.decodeIfPresent(String.self, forKey: .passkeyAccountUrl)
    }

    enum CodingKeys: String, CodingKey { case enabled, label, passkey, passkeyAccountUrl }
}

extension SystemInfo {
    var supportsDeviceLogin: Bool { auth?.deviceLogin ?? false }
    var supportsPasskeys: Bool { auth?.passkeys ?? false }
    var supportsSkjoldID: Bool { auth?.skjoldId.enabled ?? false }
    /// «Logg inn med passkey» går til Skjold Cloud (universell passkey) i stedet for serverens egne passkeys.
    var usesUniversalPasskey: Bool { supportsSkjoldID && (auth?.skjoldId.passkey ?? false) }
    var passkeyAccountURL: URL? {
        guard usesUniversalPasskey, let text = auth?.skjoldId.passkeyAccountUrl else { return nil }
        return URL(string: text)
    }
}

/// POST /api/auth/device/start
struct DeviceLoginStart: Decodable, Sendable {
    var code: String
    var displayCode: String
    var qrUrl: String
    var pollToken: String
    /// Seconds between polls.
    var interval: Double
    var expiresAt: Date?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        pollToken = try c.decode(String.self, forKey: .pollToken)
        displayCode = c.value(.displayCode, DeviceCode.display(code))
        qrUrl = c.value(.qrUrl, "")
        interval = max(1, c.value(.interval, 2.0))
        expiresAt = FlexibleDate.decode(c, .expiresAt)
    }

    enum CodingKeys: String, CodingKey { case code, displayCode, qrUrl, pollToken, interval, expiresAt }

    /// "media.eksempel.no/link" – what the user types on the approving device.
    var linkAddress: String? {
        guard let components = URLComponents(string: qrUrl), let host = components.host else { return nil }
        var text = host
        if let port = components.port { text += ":\(port)" }
        let path = components.path
        text += path.isEmpty ? "/link" : path
        return text
    }
}

/// GET /api/auth/device/poll
struct DeviceLoginPoll: Decodable, Sendable {
    enum Status: String, Sendable {
        case pending, approved, denied, expired
    }

    var status: Status
    var token: String?
    var user: User?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw: String = c.value(.status, "pending")
        status = Status(rawValue: raw.lowercased()) ?? .pending
        token = c.optional(.token)
        user = c.optional(.user)
    }

    enum CodingKeys: String, CodingKey { case status, token, user }
}

/// GET /api/auth/device/:code – shown on the approving device.
struct DeviceLoginInfo: Decodable, Hashable, Sendable {
    var code: String
    var deviceName: String
    var deviceType: String
    var createdAt: String?
    var ip: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.value(.code, "")
        deviceName = c.value(.deviceName, "Ukjent enhet")
        deviceType = c.value(.deviceType, "")
        createdAt = c.optional(.createdAt)
        ip = c.optional(.ip)
    }

    enum CodingKeys: String, CodingKey { case code, deviceName, deviceType, createdAt, ip }

    var symbol: String {
        switch deviceType.lowercased() {
        case "ios": "iphone"
        case "tvos", "androidtv": "appletv"
        case "macos": "laptopcomputer"
        case "android": "candybarphone"
        case "web", "browser": "globe"
        default: "display"
        }
    }

    var typeLabel: String {
        switch deviceType.lowercased() {
        case "ios": "iPhone / iPad"
        case "tvos": "Apple TV"
        case "androidtv": "Android TV"
        case "macos": "Mac"
        case "android": "Android"
        case "web", "browser": "Nettleser"
        default: deviceType
        }
    }
}

/// Browser-based sign-in methods (ASWebAuthenticationSession → /auth/app).
enum WebSignInMethod: String, Sendable {
    case passkey, skjold
}

/// A request to approve another device («Koble til en enhet»), optionally with a code already known
/// (scanned QR, `skjold://link?code=…`).
struct LinkRequest: Identifiable, Equatable {
    let id = UUID()
    var code: String?
}

// MARK: - Helpers

enum DeviceCode {
    static let alphabet = Set("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    /// Upper-cases and strips separators: "k7q-4mx" → "K7Q4MX".
    static func normalize(_ input: String) -> String {
        String(input.uppercased().filter { $0.isLetter || $0.isNumber })
    }

    /// "K7Q4MX" → "K7Q-4MX".
    static func display(_ code: String) -> String {
        let clean = normalize(code)
        guard clean.count == 6 else { return clean }
        return String(clean.prefix(3)) + "-" + String(clean.suffix(3))
    }

    static func isValid(_ code: String) -> Bool {
        let clean = normalize(code)
        return clean.count == 6 && clean.allSatisfy { alphabet.contains($0) }
    }

    /// Accepts a scanned / pasted payload: a `…/link?code=…` URL, `skjold://link?code=…` or the bare code.
    static func extract(from payload: String) -> String? {
        let text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("://") || text.contains("?"),
           let components = URLComponents(string: text),
           let value = components.queryItems?.first(where: { $0.name.lowercased() == "code" })?.value {
            let code = normalize(value)
            return code.isEmpty ? nil : code
        }
        let code = normalize(text)
        return isValid(code) ? code : nil
    }
}

enum FlexibleDate {
    /// ISO 8601 string (with or without fractional seconds) or a Unix timestamp in seconds / milliseconds.
    static func decode<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> Date? {
        if let text: String = container.optional(key) {
            return parse(text)
        }
        if let number: Double = container.optional(key) {
            return Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number)
        }
        return nil
    }

    static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        if let number = Double(text) {
            return Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number)
        }
        return nil
    }
}
