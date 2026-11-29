import Foundation

// Household profiles – «Hvem ser på?» (docs/PROFILES.md).

struct ProfilesCapabilities: Codable, Hashable, Sendable {
    var enabled: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.value(.enabled, false)
    }

    enum CodingKeys: String, CodingKey { case enabled }
}

/// Emoji/colour avatar used when a profile has no picture: `{ "kind": "emoji", "value": "😎", "bg": "#F0C46A" }`.
struct ProfileAvatar: Codable, Hashable, Sendable {
    var kind: String
    var value: String
    var bg: String?

    init(kind: String = "emoji", value: String, bg: String?) {
        self.kind = kind
        self.value = value
        self.bg = bg
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.value(.kind, "emoji")
        value = c.value(.value, "")
        bg = c.optional(.bg)
    }

    enum CodingKeys: String, CodingKey { case kind, value, bg }
}

/// `GET /api/profiles`
struct Profile: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var avatarUrl: String?
    var avatar: ProfileAvatar?
    var isKid: Bool
    var hasPin: Bool
    var isAdmin: Bool
    /// This device currently uses the profile.
    var active: Bool

    enum CodingKeys: String, CodingKey { case id, name, avatarUrl, avatar, isKid, hasPin, isAdmin, active }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(FlexibleID.self, forKey: .id).stringValue
        name = c.value(.name, "")
        avatarUrl = c.optional(.avatarUrl)
        avatar = c.optional(.avatar)
        isKid = c.value(.isKid, false)
        hasPin = c.value(.hasPin, false)
        isAdmin = c.value(.isAdmin, false)
        active = c.value(.active, false)
    }
}

/// `POST /api/profiles` (admin).
struct NewProfileBody: Encodable, Sendable {
    var name: String
    var avatar: ProfileAvatar?
    var isKid: Bool?
    var maxRating: String?
    var pin: String?
}

struct ProfileSwitchBody: Encodable, Sendable {
    var pin: String?
}

enum ProfileSwitchError: LocalizedError, Sendable {
    case wrongPin
    case locked(String?)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .wrongPin: "Feil PIN-kode. Prøv igjen."
        case .locked(let message): message ?? "For mange forsøk. Vent ett minutt og prøv igjen."
        case .failed(let message): message
        }
    }
}

/// Age limits offered when an admin creates a kids profile (Norwegian ratings, see PROFILES.md).
enum KidRating: String, CaseIterable, Identifiable, Sendable {
    case all = "A", six = "6", nine = "9", twelve = "12", fifteen = "15"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: "Tillatt for alle"
        case .six: "6 år"
        case .nine: "9 år"
        case .twelve: "12 år"
        case .fifteen: "15 år"
        }
    }
}
