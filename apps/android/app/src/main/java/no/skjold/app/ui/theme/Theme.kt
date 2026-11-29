package no.skjold.app.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import no.skjold.app.R

/** Skjold brand typefaces (brand/fonts): Sora for text and titles, IBM Plex Mono for small labels and numbers. */
val SoraFamily = FontFamily(
    Font(R.font.sora_light, FontWeight.Light),
    Font(R.font.sora_regular, FontWeight.Normal),
    Font(R.font.sora_semibold, FontWeight.SemiBold),
    Font(R.font.sora_semibold, FontWeight.Bold),
)

val PlexMonoFamily = FontFamily(
    Font(R.font.plexmono_regular, FontWeight.Normal),
    Font(R.font.plexmono_medium, FontWeight.Medium),
    Font(R.font.plexmono_medium, FontWeight.SemiBold),
)

/** Skjold brand colours (brand/README.md). */
object Brand {
    val gold = Color(0xFFD9A441)
    val goldLight = Color(0xFFF0C46A)
    val background = Color(0xFF0B0B0C)
    val card = Color(0xFF141415)
    val muted = Color(0xFF8B8B86)
    val green = Color(0xFF6FCF7F)
    val red = Color(0xFFE8564A)
    val indigo = Color(0xFF5E5CE6)
}

/** Design tokens from docs/DESIGN.md. */
@Immutable
data class SkjoldColors(
    val isDark: Boolean,
    val background: Color,
    /** "surface (elevated)" – translucent glass. */
    val glass: Color,
    /** Slightly denser glass for sheets/menus over busy artwork. */
    val glassStrong: Color,
    val separator: Color,
    val label: Color,
    val secondaryLabel: Color,
    val accent: Color,
    val onAccent: Color,
    val success: Color,
    val placeholder: Color,
)

val DarkSkjoldColors = SkjoldColors(
    isDark = true,
    background = Brand.background,
    glass = Color(0xB81C1C20),
    glassStrong = Color(0xE61C1C20),
    separator = Color(0x1AFFFFFF),
    label = Color(0xFFFFFFFF),
    secondaryLabel = Color(0x9EEBEBF5),
    accent = Brand.gold,
    onAccent = Color(0xFF1A1200),
    success = Brand.green,
    placeholder = Color(0xFF1C1C1E),
)

val LightSkjoldColors = SkjoldColors(
    isDark = false,
    background = Color(0xFFF5F5F7),
    glass = Color(0xB8FFFFFF),
    glassStrong = Color(0xF2FFFFFF),
    separator = Color(0x1A000000),
    label = Color(0xFF1D1D1F),
    secondaryLabel = Color(0x9E3C3C43),
    accent = Color(0xFFB8862E),
    onAccent = Color(0xFFFFFFFF),
    success = Color(0xFF28A745),
    placeholder = Color(0xFFE3E3E8),
)

val LocalSkjoldColors = staticCompositionLocalOf { DarkSkjoldColors }
val LocalGutter = staticCompositionLocalOf { 16.dp }

object Skj {
    val colors: SkjoldColors
        @Composable @ReadOnlyComposable get() = LocalSkjoldColors.current

    /** Screen side gutter: 16 phone, 24 tablet. */
    val gutter: Dp
        @Composable @ReadOnlyComposable get() = LocalGutter.current
}

private val BaseTypography = Typography(
    // Large title 34/700
    headlineLarge = TextStyle(fontSize = 34.sp, lineHeight = 41.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.01.em),
    headlineMedium = TextStyle(fontSize = 28.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold),
    headlineSmall = TextStyle(fontSize = 24.sp, lineHeight = 30.sp, fontWeight = FontWeight.Bold),
    // Title 22/700
    titleLarge = TextStyle(fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold),
    // Headline 17/600
    titleMedium = TextStyle(fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold),
    titleSmall = TextStyle(fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold),
    // Body 17/400
    bodyLarge = TextStyle(fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.Normal),
    bodyMedium = TextStyle(fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Normal),
    // Footnote 13/400
    bodySmall = TextStyle(fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.Normal),
    labelLarge = TextStyle(fontSize = 16.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold),
    labelMedium = TextStyle(fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium),
    // Caption 12/500 +0.04em (uppercase applied by callers)
    labelSmall = TextStyle(fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.04.em),
)

private fun TextStyle.sora() = copy(fontFamily = SoraFamily)

private val SkjoldTypography = BaseTypography.run {
    copy(
        headlineLarge = headlineLarge.sora(),
        headlineMedium = headlineMedium.sora(),
        headlineSmall = headlineSmall.sora(),
        titleLarge = titleLarge.sora(),
        titleMedium = titleMedium.sora(),
        titleSmall = titleSmall.sora(),
        bodyLarge = bodyLarge.sora(),
        bodyMedium = bodyMedium.sora(),
        bodySmall = bodySmall.sora(),
        labelLarge = labelLarge.sora(),
        labelMedium = labelMedium.sora(),
        // Captions/pills use the mono face.
        labelSmall = labelSmall.copy(fontFamily = PlexMonoFamily),
    )
}

private val SkjoldShapes = Shapes(
    extraSmall = RoundedCornerShape(8.dp),
    small = RoundedCornerShape(12.dp),
    medium = RoundedCornerShape(12.dp),
    large = RoundedCornerShape(20.dp),
    extraLarge = RoundedCornerShape(20.dp),
)

/** theme: "dark" (default), "light" or "system". */
@Composable
fun SkjoldTheme(theme: String = "dark", content: @Composable () -> Unit) {
    val dark = when (theme) {
        "light" -> false
        "system" -> isSystemInDarkTheme()
        else -> true
    }
    val c = if (dark) DarkSkjoldColors else LightSkjoldColors
    val scheme = if (dark) {
        darkColorScheme(
            primary = c.accent,
            onPrimary = c.onAccent,
            primaryContainer = c.accent.copy(alpha = 0.22f),
            onPrimaryContainer = c.accent,
            secondary = c.accent,
            onSecondary = c.onAccent,
            secondaryContainer = Color(0xFF2C2C31),
            onSecondaryContainer = c.label,
            tertiary = c.success,
            background = c.background,
            onBackground = c.label,
            surface = Color(0xFF141418),
            onSurface = c.label,
            surfaceVariant = Color(0xFF1C1C20),
            onSurfaceVariant = c.secondaryLabel,
            surfaceContainerLowest = Color(0xFF0B0B0F),
            surfaceContainerLow = Color(0xFF121216),
            surfaceContainer = Color(0xFF16161A),
            surfaceContainerHigh = Color(0xFF1C1C20),
            surfaceContainerHighest = Color(0xFF242429),
            outline = Color(0x33FFFFFF),
            outlineVariant = c.separator,
            error = Brand.red,
        )
    } else {
        lightColorScheme(
            primary = c.accent,
            onPrimary = c.onAccent,
            primaryContainer = c.accent.copy(alpha = 0.18f),
            onPrimaryContainer = Color(0xFF6B4200),
            secondary = c.accent,
            onSecondary = c.onAccent,
            secondaryContainer = Color(0xFFE5E5EA),
            onSecondaryContainer = c.label,
            tertiary = c.success,
            background = c.background,
            onBackground = c.label,
            surface = Color(0xFFFFFFFF),
            onSurface = c.label,
            surfaceVariant = Color(0xFFEDEDF0),
            onSurfaceVariant = c.secondaryLabel,
            surfaceContainerLowest = Color(0xFFFFFFFF),
            surfaceContainerLow = Color(0xFFF9F9FB),
            surfaceContainer = Color(0xFFF2F2F5),
            surfaceContainerHigh = Color(0xFFECECF0),
            surfaceContainerHighest = Color(0xFFE5E5EA),
            outline = Color(0x33000000),
            outlineVariant = c.separator,
            error = Color(0xFFFF3B30),
        )
    }
    val gutter = if (LocalConfiguration.current.screenWidthDp >= 600) 24.dp else 16.dp
    CompositionLocalProvider(LocalSkjoldColors provides c, LocalGutter provides gutter) {
        MaterialTheme(colorScheme = scheme, typography = SkjoldTypography, shapes = SkjoldShapes, content = content)
    }
}
