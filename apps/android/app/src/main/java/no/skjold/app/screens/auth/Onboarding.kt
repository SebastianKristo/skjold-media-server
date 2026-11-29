package no.skjold.app.screens.auth

import android.graphics.Bitmap
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import no.skjold.app.R

// Shared setup / sign-in template (CLAUDE.md rule 3, same as the Apple OnboardingComponents):
// black canvas with a breathing glow at the top (indigo left, Skjold amber right; warmer on sign-in),
// logo / top bar at the top, heavy title + form anchored to the bottom, white capsule call to action.

object OnboardingPalette {
    val errorRed = Color(0xFFFF665C)
    val fieldFill = Color.White.copy(alpha = 0.06f)
    val fieldStroke = Color.White.copy(alpha = 0.13f)
    val secondary = Color.White.copy(alpha = 0.62f)
    val tertiary = Color.White.copy(alpha = 0.45f)
    val indigo = Color(0xFF1C339E)
    val amber = Color(0xFFDB7A0D)
    val ember = Color(0xFF8C0D1F)
}

/** Black background with the slow breathing glow. */
@Composable
fun OnboardingBackground(warm: Boolean, modifier: Modifier = Modifier) {
    val transition = rememberInfiniteTransition(label = "glow")
    val breathe by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(7000, easing = LinearEasing), RepeatMode.Reverse),
        label = "breathe",
    )
    Box(
        modifier
            .fillMaxSize()
            .background(Color.Black)
            .drawBehind {
                val m = maxOf(size.width, size.height)
                drawRect(
                    Brush.radialGradient(
                        listOf(OnboardingPalette.indigo.copy(alpha = 0.95f), Color.Transparent),
                        center = Offset(-0.05f * size.width, 0.08f * size.height),
                        radius = m * (0.55f + 0.07f * breathe),
                    ),
                )
                drawRect(
                    Brush.radialGradient(
                        listOf(OnboardingPalette.amber.copy(alpha = if (warm) 0.55f else 0.42f), Color.Transparent),
                        center = Offset(1.05f * size.width, 0f),
                        radius = m * (0.55f - 0.07f * breathe),
                    ),
                )
                if (warm) {
                    drawRect(
                        Brush.radialGradient(
                            listOf(OnboardingPalette.ember.copy(alpha = 0.55f), Color.Transparent),
                            center = Offset(0.5f * size.width, 0.14f * size.height),
                            radius = m * 0.38f,
                        ),
                    )
                }
                drawRect(
                    Brush.verticalGradient(
                        0f to Color.Transparent,
                        0.22f to Color.Transparent,
                        0.58f to Color.Black,
                    ),
                )
            },
    )
}

/** Top bar at the top, everything else pinned to the bottom; scrolls when the keyboard needs room. */
@Composable
fun OnboardingScaffold(
    warm: Boolean = false,
    top: @Composable () -> Unit,
    bottom: @Composable ColumnScope.() -> Unit,
) {
    Box(Modifier.fillMaxSize()) {
        OnboardingBackground(warm)
        BoxWithConstraints(
            Modifier
                .fillMaxSize()
                .systemBarsPadding()
                .imePadding(),
        ) {
            val minHeight = maxHeight
            Column(
                Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState()),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Column(
                    Modifier
                        .heightIn(min = minHeight)
                        .widthIn(max = 520.dp)
                        .fillMaxWidth()
                        .padding(horizontal = 28.dp)
                        .padding(top = 12.dp, bottom = 28.dp),
                    verticalArrangement = Arrangement.SpaceBetween,
                ) {
                    Box(Modifier.fillMaxWidth()) { top() }
                    Spacer(Modifier.height(40.dp))
                    Column(verticalArrangement = Arrangement.spacedBy(16.dp), content = bottom)
                }
            }
        }
    }
}

/** Skjold logo top-left. */
@Composable
fun OnboardingLogo() {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Image(painterResource(R.drawable.ic_skjold_logo), contentDescription = null, modifier = Modifier.size(50.dp))
        Spacer(Modifier.width(10.dp))
        Text(stringResource(R.string.app_name), color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Bold, letterSpacing = (-1).sp)
    }
}

@Composable
fun OnboardingTitle(title: String, subtitle: String) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.padding(bottom = 8.dp)) {
        Text(title, color = Color.White, fontSize = 40.sp, lineHeight = 44.sp, fontWeight = FontWeight.ExtraBold, letterSpacing = (-1).sp)
        Text(subtitle, color = OnboardingPalette.secondary, fontSize = 19.sp, lineHeight = 25.sp, fontWeight = FontWeight.Medium)
    }
}

/** Rounded field container: red outline + red-tinted fill when [isError]. */
@Composable
fun OnboardingFieldBox(isError: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(22.dp)
    Column(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (isError) OnboardingPalette.errorRed.copy(alpha = 0.07f) else OnboardingPalette.fieldFill)
            .border(1.dp, if (isError) OnboardingPalette.errorRed.copy(alpha = 0.65f) else OnboardingPalette.fieldStroke, shape),
        content = content,
    )
}

/** One input row: leading icon, the text field, optional trailing accessory. */
@Composable
fun OnboardingFieldRow(
    icon: ImageVector,
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    password: Boolean = false,
    keyboardType: KeyboardType = KeyboardType.Text,
    imeAction: ImeAction = ImeAction.Next,
    onDone: () -> Unit = {},
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 60.dp)
            .padding(horizontal = 20.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = OnboardingPalette.tertiary, modifier = Modifier.size(24.dp))
        Spacer(Modifier.width(16.dp))
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            if (value.isEmpty()) {
                Text(placeholder, color = OnboardingPalette.tertiary, fontSize = 19.sp, maxLines = 1)
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = true,
                textStyle = TextStyle(color = Color.White, fontSize = 19.sp),
                cursorBrush = SolidColor(Color.White),
                visualTransformation = if (password) PasswordVisualTransformation() else VisualTransformation.None,
                keyboardOptions = KeyboardOptions(
                    keyboardType = if (password) KeyboardType.Password else keyboardType,
                    imeAction = imeAction,
                    autoCorrectEnabled = false,
                ),
                keyboardActions = KeyboardActions(onDone = { onDone() }, onGo = { onDone() }, onNext = { onDone() }),
                modifier = Modifier
                    .fillMaxWidth()
                    .semantics { contentDescription = placeholder },
            )
        }
        if (trailing != null) trailing()
    }
}

@Composable
fun OnboardingFieldDivider() {
    Box(
        Modifier
            .fillMaxWidth()
            .height(0.5.dp)
            .background(Color.White.copy(alpha = 0.10f)),
    )
}

/** Red error line with a circled mark. */
@Composable
fun OnboardingErrorRow(message: String) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(horizontal = 6.dp)) {
        Icon(Icons.Rounded.ErrorOutline, contentDescription = null, tint = OnboardingPalette.errorRed, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(8.dp))
        Text(message, color = OnboardingPalette.errorRed, fontSize = 16.sp, fontWeight = FontWeight.Medium)
    }
}

/** Full-width white capsule call to action. */
@Composable
fun OnboardingPrimaryButton(text: String, onClick: () -> Unit, loading: Boolean = false, enabled: Boolean = true) {
    Box(
        Modifier
            .fillMaxWidth()
            .height(58.dp)
            .clip(CircleShape)
            .background(Color(0xFFF0F0F0).copy(alpha = if (enabled) 1f else 0.5f))
            .clickable(enabled = enabled && !loading, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        if (loading) {
            CircularProgressIndicator(color = Color.Black, strokeWidth = 2.5.dp, modifier = Modifier.size(24.dp))
        } else {
            Text(text, color = Color.Black, fontSize = 19.sp, fontWeight = FontWeight.Bold)
        }
    }
}

/** Full-width glass capsule for alternative actions («Logg inn med kode» …). */
@Composable
fun OnboardingSecondaryButton(text: String, icon: ImageVector?, onClick: () -> Unit, loading: Boolean = false) {
    Row(
        Modifier
            .fillMaxWidth()
            .height(52.dp)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.08f))
            .border(1.dp, OnboardingPalette.fieldStroke, CircleShape)
            .clickable(enabled = !loading, onClick = onClick),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        if (loading) {
            CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.size(22.dp))
        } else {
            if (icon != null) {
                Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(10.dp))
            }
            Text(text, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
fun OnboardingOrDivider(label: String) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 4.dp)) {
        Box(Modifier.weight(1f).height(0.5.dp).background(Color.White.copy(alpha = 0.14f)))
        Text(label, color = OnboardingPalette.tertiary, fontSize = 15.sp, modifier = Modifier.padding(horizontal = 14.dp))
        Box(Modifier.weight(1f).height(0.5.dp).background(Color.White.copy(alpha = 0.14f)))
    }
}

/** Round glass back button. */
@Composable
fun OnboardingBackButton(contentDescription: String, onClick: () -> Unit) {
    Box(
        Modifier
            .size(50.dp)
            .clip(CircleShape)
            .background(Color(0x594D4D8C))
            .border(0.5.dp, Color.White.copy(alpha = 0.18f), CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowLeft, contentDescription = contentDescription, tint = Color.White, modifier = Modifier.size(30.dp))
    }
}

/** Server chip (top right on the sign-in screen) with a «Bytt server» menu. */
@Composable
fun OnboardingServerChip(name: String, address: String?, changeServerLabel: String, onChangeServer: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier
                .clip(CircleShape)
                .background(Color(0x4D8C381A))
                .border(0.5.dp, Color.White.copy(alpha = 0.18f), CircleShape)
                .clickable { open = true }
                .padding(start = 8.dp, end = 14.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Image(painterResource(R.drawable.ic_skjold_logo), contentDescription = null, modifier = Modifier.size(30.dp).clip(RoundedCornerShape(8.dp)))
            Spacer(Modifier.width(10.dp))
            Text(name, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.widthIn(max = 180.dp))
            Spacer(Modifier.width(4.dp))
            Icon(Icons.Rounded.KeyboardArrowDown, contentDescription = null, tint = OnboardingPalette.secondary, modifier = Modifier.size(20.dp))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (address != null) {
                DropdownMenuItem(text = { Text(address, color = OnboardingPalette.tertiary) }, onClick = {}, enabled = false)
            }
            DropdownMenuItem(text = { Text(changeServerLabel) }, onClick = {
                open = false
                onChangeServer()
            })
        }
    }
}

/** QR code (one pixel per module) scaled up crisp inside a rounded white card. */
@Composable
fun QrCard(bitmap: Bitmap?, size: Dp, contentDescription: String) {
    Box(
        Modifier
            .size(size)
            .clip(RoundedCornerShape(size * 0.12f))
            .background(Color.White)
            .padding(size * 0.06f)
            .semantics { this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center,
    ) {
        if (bitmap != null) {
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = null,
                filterQuality = FilterQuality.None,
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            CircularProgressIndicator(color = Color.Black, strokeWidth = 2.5.dp, modifier = Modifier.size(28.dp))
        }
    }
}

/** "9:42" */
fun formatCountdown(millis: Long): String {
    val total = (millis.coerceAtLeast(0) / 1000).toInt()
    return "%d:%02d".format(total / 60, total % 60)
}
