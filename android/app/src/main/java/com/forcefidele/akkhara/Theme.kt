package com.forcefidele.akkhara

import android.content.Context
import android.content.res.Configuration
import android.os.Build
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.expressiveLightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext

/**
 * Material 3 colours, from the wallpaper (dynamic colour) on Android 12 and
 * later. The app and the keyboard share them, so the keys match the settings.
 */
fun colorScheme(context: Context): ColorScheme {
    val dark = isDark(context)
    return when {
        Build.VERSION.SDK_INT >= 31 -> if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        dark -> darkColorScheme()
        else -> expressiveLightColorScheme()
    }
}

fun isDark(context: Context) =
    context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES

/** The keyboard's colours (ARGB, for Canvas), from the same scheme. */
class KeyColours(context: Context) {
    private val scheme = colorScheme(context)
    private val dark = isDark(context)
    private val customPlate = Settings.plateColor(context)
    val plate = customPlate?.let(::opaque) ?: (if (dark) scheme.surfaceContainer else scheme.surfaceContainerHigh).toArgb()
    /** Text and icons that sit on the plate follow its colour, not the keys'. */
    val plateText = customPlate?.let(::textOn) ?: scheme.onSurface.toArgb()
    val plateSubText = customPlate?.let { (textOn(it) and 0xFFFFFF) or 0x99000000.toInt() } ?: scheme.onSurfaceVariant.toArgb()
    private val custom = Settings.keyColor(context)
    val key = custom?.let(::opaque) ?: (if (dark) scheme.surfaceContainerHighest else scheme.surfaceContainerLowest).toArgb()
    val text = custom?.let(::textOn) ?: scheme.onSurface.toArgb()
    val subText = custom?.let { (textOn(it) and 0xFFFFFF) or 0x99000000.toInt() } ?: scheme.onSurfaceVariant.toArgb()
    val special = custom?.let(::opaque) ?: scheme.secondaryContainer.toArgb()
    val onSpecial = custom?.let(::textOn) ?: scheme.onSecondaryContainer.toArgb()
    val accent = scheme.primary.toArgb()
    val onAccent = scheme.onPrimary.toArgb()
    val pressed = scheme.primaryContainer.toArgb()
    val onPressed = scheme.onPrimaryContainer.toArgb()
    val popup = custom?.let(::opaque) ?: (if (dark) scheme.surfaceBright else scheme.surfaceContainerLowest).toArgb()
}

/** `rgb` (0xRRGGBB) as an opaque ARGB colour. */
fun opaque(rgb: Int) = 0xFF000000.toInt() or (rgb and 0xFFFFFF)

/** Black or white, whichever reads better on `rgb` (WCAG relative luminance). */
fun textOn(rgb: Int): Int {
    fun linear(c: Int) = (c / 255.0).let { if (it <= 0.03928) it / 12.92 else Math.pow((it + 0.055) / 1.055, 2.4) }
    val luminance = 0.2126 * linear(rgb shr 16 and 0xFF) + 0.7152 * linear(rgb shr 8 and 0xFF) + 0.0722 * linear(rgb and 0xFF)
    return if (luminance > 0.179) 0xFF000000.toInt() else 0xFFFFFFFF.toInt()
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun AkkharaTheme(content: @Composable () -> Unit) =
    MaterialExpressiveTheme(colorScheme = colorScheme(LocalContext.current), motionScheme = MotionScheme.expressive(), content = content)
