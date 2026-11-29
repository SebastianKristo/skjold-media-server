package no.skjold.core.model

import kotlinx.serialization.Serializable

// Household profiles – «Hvem ser på?» (docs/PROFILES.md).

/** `/api/system/info` → `profiles`. */
@Serializable
data class ProfilesInfo(val enabled: Boolean = false)

/** Emoji/colour avatar used when there is no picture: `{ kind: "emoji", value: "😎", bg: "#F0C46A" }`. */
@Serializable
data class ProfileAvatar(
    val kind: String = "emoji",
    val value: String = "",
    val bg: String? = null,
)

@Serializable
data class Profile(
    val id: String,
    val name: String = "",
    val avatarUrl: String? = null,
    val avatar: ProfileAvatar? = null,
    val isKid: Boolean = false,
    val hasPin: Boolean = false,
    val isAdmin: Boolean = false,
    /** This device currently uses the profile. */
    val active: Boolean = false,
    val maxRating: String? = null,
)

@Serializable
data class ProfileSwitchRequest(val pin: String? = null)

@Serializable
data class CreateProfileRequest(
    val name: String,
    val avatar: ProfileAvatar? = null,
    val isKid: Boolean = false,
    val maxRating: String? = null,
    val pin: String? = null,
)

@Serializable
data class HouseholdDeviceRequest(val householdDevice: Boolean)

/** Norwegian age limits offered for kids' profiles (docs/PROFILES.md «Barnefilter»). */
object AgeLimits {
    val all = listOf("A", "6", "9", "12", "15", "18")
    fun label(value: String?): String = when (value) {
        null, "" -> "Ingen grense"
        "A" -> "Alle (A)"
        else -> "$value år"
    }
}

/** Avatar colours (Skjold brand + soft accents). */
object AvatarColors {
    val all = listOf("#F0C46A", "#D9A441", "#6FCF7F", "#7C83F7", "#E8564A", "#5AC8FA", "#D8CFB4", "#BF5AF2")
    val emojis = listOf("😎", "🦊", "🐻", "🐼", "🦁", "🐸", "🚀", "⚽", "🎮", "🌟", "🦄", "🐧")
}

/** Wrong PIN (`401 { error: "pin" }`) or locked after 5 attempts (60 s). */
class ProfilePinException(val locked: Boolean, message: String) : Exception(message)
