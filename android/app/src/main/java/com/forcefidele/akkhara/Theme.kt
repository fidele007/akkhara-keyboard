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
    val plate = (if (dark) scheme.surfaceContainer else scheme.surfaceContainerHigh).toArgb()
    val key = (if (dark) scheme.surfaceContainerHighest else scheme.surfaceContainerLowest).toArgb()
    val text = scheme.onSurface.toArgb()
    val subText = scheme.onSurfaceVariant.toArgb()
    val special = scheme.secondaryContainer.toArgb()
    val onSpecial = scheme.onSecondaryContainer.toArgb()
    val accent = scheme.primary.toArgb()
    val onAccent = scheme.onPrimary.toArgb()
    val pressed = scheme.primaryContainer.toArgb()
    val onPressed = scheme.onPrimaryContainer.toArgb()
    val popup = (if (dark) scheme.surfaceBright else scheme.surfaceContainerLowest).toArgb()
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun AkkharaTheme(content: @Composable () -> Unit) =
    MaterialExpressiveTheme(colorScheme = colorScheme(LocalContext.current), motionScheme = MotionScheme.expressive(), content = content)
