package com.forcefidele.akkhara

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.toShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import kotlin.math.cos
import kotlin.math.exp

/** The logo as a key pressed now and then: it dips, then springs back with a small wobble (iOS: AnimatedLogo). */
@Composable
fun AnimatedLogo(size: Dp) {
    val s = clock(3000) * 3
    val press = if (s < 1.5f) 0f else if (s < 1.65f) (s - 1.5f) / 0.15f else exp(-5 * (s - 1.65f)) * cos(14 * (s - 1.65f))
    Image(painterResource(R.drawable.logo), null, Modifier.size(size).graphicsLayer {
        scaleX = 1 + 0.04f * press
        scaleY = 1 - 0.08f * press
        rotationZ = -3 * press
        transformOrigin = TransformOrigin(0.5f, 1f)
        clip = true
        shape = RoundedCornerShape(size / 4)
    })
}

/**
 * The walkthrough shown on first launch, and again from Getting started: a
 * welcome, what sets Akkhara apart, then turning it on and switching to it,
 * each step moving on by itself once done.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun Onboarding(app: SettingsActivity, onDone: () -> Unit) {
    val pages = 4
    val pager = rememberPagerState { pages }
    val scope = rememberCoroutineScope()
    fun next() = scope.launch { if (pager.currentPage == pages - 1) onDone() else pager.animateScrollToPage(pager.currentPage + 1) }
    // Back from the system's keyboard settings or picker: on to the next step.
    LaunchedEffect(app.setup) {
        if (app.setup != SettingsActivity.Setup.OFF && pager.currentPage == 2) pager.animateScrollToPage(3)
    }
    val colors = MaterialTheme.colorScheme
    Surface(color = colors.surfaceContainer, modifier = Modifier.fillMaxSize()) {
        Column(Modifier.windowInsetsPadding(WindowInsets.safeDrawing)) {
            Box(Modifier.fillMaxWidth().height(48.dp).padding(horizontal = 8.dp)) {
                Row(Modifier.align(Alignment.Center), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    repeat(pages) { i ->
                        val width by animateDpAsState(if (i == pager.currentPage) 30.dp else 8.dp, label = "dot")
                        Box(Modifier.size(width, 8.dp).background(
                            colors.primary.copy(alpha = if (i == pager.currentPage) 1f else if (i < pager.currentPage) 0.5f else 0.2f),
                            CircleShape))
                    }
                }
                if (pager.currentPage < pages - 1) TextButton(onDone, Modifier.align(Alignment.CenterEnd)) { Text(t("Skip")) }
            }
            HorizontalPager(pager, Modifier.weight(1f)) { page ->
                when (page) {
                    0 -> Hero("Welcome to Akkhara Keyboard",
                        "A Khmer and Latin keyboard that suggests, corrects and learns as you type, entirely on your device.") {
                        AnimatedLogo(140.dp)
                    }
                    1 -> Column(Modifier.verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                        Text(t("Typing, made easier"), style = MaterialTheme.typography.headlineMedium)
                        for (tip in listOf(Tip.ROMAN, Tip.SWIPE, Tip.FLICK)) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(painterResource(tip.icon), null, tint = colors.primary)
                                Spacer(Modifier.width(12.dp))
                                Text(t(tip.text), style = MaterialTheme.typography.bodyLarge)
                            }
                            TipDemo(tip)
                        }
                        Text(t("It learns your words and fixes mistakes from context. Nothing leaves your device."),
                            color = colors.onSurfaceVariant)
                    }
                    2 -> Hero("Turn on Akkhara", "In the list of keyboards that opens, turn on Akkhara. Android asks you to confirm: Akkhara keeps what you type on this device.") {
                        StepBadge("1")
                    }
                    else -> Hero("Switch to Akkhara", "Pick Akkhara in the list of keyboards. Later, hold ក/A or the emoji key to switch keyboards.") {
                        StepBadge("2")
                    }
                }
            }
            Column(Modifier.fillMaxWidth().padding(24.dp)) {
                val setup = app.setup
                val (label, action) = when (pager.currentPage) {
                    0 -> "Get started" to { next(); Unit }
                    2 -> if (setup == SettingsActivity.Setup.OFF) "Open keyboard settings" to { app.openKeyboardSettings() } else "Next" to { next(); Unit }
                    3 -> if (setup != SettingsActivity.Setup.CURRENT) "Switch keyboard" to { app.showPicker() } else "Start typing" to onDone
                    else -> "Next" to { next(); Unit }
                }
                Button(onClick = action, modifier = Modifier.fillMaxWidth().height(56.dp), shapes = ButtonDefaults.shapes()) {
                    Text(t(label), style = MaterialTheme.typography.titleMedium)
                }
                if (pager.currentPage == 3 && setup != SettingsActivity.Setup.CURRENT) {
                    FilledTonalButton(onDone, Modifier.fillMaxWidth().padding(top = 8.dp).height(48.dp)) { Text(t("Later")) }
                }
            }
        }
    }
}

@Composable
private fun Hero(title: String, subtitle: String, art: @Composable () -> Unit) =
    Column(Modifier.fillMaxSize().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically)) {
        art()
        Text(t(title), style = MaterialTheme.typography.headlineLarge, textAlign = TextAlign.Center)
        Text(t(subtitle), style = MaterialTheme.typography.bodyLarge, textAlign = TextAlign.Center,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun StepBadge(number: String) =
    Surface(shape = MaterialShapes.Cookie9Sided.toShape(),
        color = MaterialTheme.colorScheme.primaryContainer, modifier = Modifier.size(120.dp)) {
        Box(contentAlignment = Alignment.Center) {
            Text(number, style = MaterialTheme.typography.displayLarge, color = MaterialTheme.colorScheme.onPrimaryContainer)
        }
    }
