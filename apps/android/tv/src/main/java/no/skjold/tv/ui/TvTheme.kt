package no.skjold.tv.ui

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Shapes
import androidx.tv.material3.Typography
import androidx.tv.material3.darkColorScheme

/** DESIGN.md tokens (TV is always dark). */
object TvColors {
    val background = Color(0xFF0B0B0F)
    val glass = Color(0xB81C1C20)
    val glassStrong = Color(0xE61C1C20)
    val separator = Color(0x1AFFFFFF)
    val label = Color(0xFFFFFFFF)
    val secondaryLabel = Color(0x9EEBEBF5)
    val accent = Color(0xFFFFB340)
    val onAccent = Color(0xFF1A1200)
    val success = Color(0xFF32D74B)
    val placeholder = Color(0xFF1C1C21)
}

/** Screen side gutter on TV. */
val TvGutter = 80.dp

private val TvTypography = Typography(
    displaySmall = TextStyle(fontSize = 44.sp, lineHeight = 52.sp, fontWeight = FontWeight.Bold),
    headlineLarge = TextStyle(fontSize = 34.sp, lineHeight = 41.sp, fontWeight = FontWeight.Bold),
    headlineMedium = TextStyle(fontSize = 28.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold),
    titleLarge = TextStyle(fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold),
    titleMedium = TextStyle(fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold),
    titleSmall = TextStyle(fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold),
    bodyLarge = TextStyle(fontSize = 17.sp, lineHeight = 24.sp),
    bodyMedium = TextStyle(fontSize = 15.sp, lineHeight = 21.sp),
    bodySmall = TextStyle(fontSize = 13.sp, lineHeight = 18.sp),
    labelLarge = TextStyle(fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold),
    labelMedium = TextStyle(fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium),
    labelSmall = TextStyle(fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.04.em),
)

@Composable
fun SkjoldTvTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = TvColors.accent,
            onPrimary = TvColors.onAccent,
            secondary = TvColors.accent,
            onSecondary = TvColors.onAccent,
            background = TvColors.background,
            onBackground = TvColors.label,
            surface = Color(0xFF16161A),
            onSurface = TvColors.label,
            surfaceVariant = Color(0xFF1C1C20),
            onSurfaceVariant = TvColors.secondaryLabel,
            border = TvColors.accent,
        ),
        shapes = Shapes(
            extraSmall = RoundedCornerShape(8.dp),
            small = RoundedCornerShape(12.dp),
            medium = RoundedCornerShape(12.dp),
            large = RoundedCornerShape(20.dp),
            extraLarge = RoundedCornerShape(20.dp),
        ),
        typography = TvTypography,
        content = content,
    )
}
