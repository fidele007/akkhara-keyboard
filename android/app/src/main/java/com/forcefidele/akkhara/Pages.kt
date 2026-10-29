package com.forcefidele.akkhara

import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue

/** The settings pages the home screen opens, as on iOS (SettingsPages.swift). */

fun LazyListScope.khmerKeyboardPage(app: SettingsActivity) {
    section("Layout", rows = app.layouts.map { name -> { RadioRow(name, name == app.layout, it) { app.chooseLayout(name) } } })
    section(
        footer = "Flick a consonant up for its subscript, or down for the character above it on the key. Changes apply the next time the keyboard opens.",
        rows = listOf(
            { SwitchRow("Flick up for a subscript", app.flags[Settings.SUBSCRIPT_FLICKS] == true, it) { on -> app.setFlag(Settings.SUBSCRIPT_FLICKS, on) } },
            { TipRow(Tip.FLICK, it) },
            { TipRow(Tip.FLICK_DOWN, it) },
        ),
    )
}

fun LazyListScope.typingPage(app: SettingsActivity) {
    section(
        footer = "Auto-correction fixes obvious typos in English and Khmer when you press space or punctuation, but leaves " +
            "unknown Khmer words like names alone. Backspace right after a correction to undo it for good. Double tap " +
            "space for “. ” on the Latin keyboard, and “។ ” on the Khmer one.",
        rows = listOf(
            { SwitchRow("Auto-correction", app.flags[Settings.AUTO_CORRECTION] == true, it) { on -> app.setFlag(Settings.AUTO_CORRECTION, on) } },
            { SwitchRow("Auto-capitalization", app.flags[Settings.AUTO_CAPS] == true, it) { on -> app.setFlag(Settings.AUTO_CAPS, on) } },
        ),
    )
    val roman = app.flags[Settings.ROMAN_CORRECTION] == true
    section(
        "Khmer",
        footer = "“Roman → Khmer suggestions” suggests Khmer for words typed in Latin letters; with Auto-correction on, " +
            "space converts a word with one clear Khmer spelling. “Repeat sign ៗ” turns ក្រុម typed twice into ក្រុមៗ, " +
            "or only suggests it with Auto-correction off.",
        rows = listOfNotNull(
            { SwitchRow("Roman → Khmer suggestions", roman, it) { on -> app.setFlag(Settings.ROMAN_CORRECTION, on) } },
            if (roman) { { TipRow(Tip.ROMAN, it) } } else null,
            { SwitchRow("Repeat sign ៗ", app.flags[Settings.KHMER_REPEAT] == true, it) { on -> app.setFlag(Settings.KHMER_REPEAT, on) } },
        ),
    )
}

fun LazyListScope.learningPage(app: SettingsActivity) {
    section(
        footer = "Ranks the words you use, in Khmer and English, higher in suggestions, and remembers the corrections you " +
            "undo or pick, and the Khmer words you pick for roman spellings. Everything stays on this device.",
        rows = listOf(
            { SwitchRow("Learn from my typing", app.flags[Settings.WORD_LEARNING] == true, it) { on -> app.setFlag(Settings.WORD_LEARNING, on) } },
            { shape ->
                var confirm by rememberSaveable { mutableStateOf(false) }
                ActionRow("Forget learned words", shape, destructive = true) { confirm = true }
                if (confirm) AlertDialog(
                    onDismissRequest = { confirm = false },
                    title = { Text("Forget learned words?") },
                    text = { Text("Everything the keyboard learned from your typing is cleared.") },
                    confirmButton = {
                        TextButton({ confirm = false; Engine.start(app) { Engine.call("forget") } }) { Text("Forget") }
                    },
                    dismissButton = { TextButton({ confirm = false }) { Text("Cancel") } },
                )
            },
        ),
    )
}

fun LazyListScope.tipsPage() {
    section("Both keyboards", rows = listOf(Tip.SWITCH_LANGUAGE, Tip.LONG_PRESS, Tip.SPACE_SLIDE).map { tip -> { TipRow(tip, it) } })
    section("Khmer keyboard", rows = listOf(Tip.FLICK, Tip.FLICK_DOWN, Tip.DIACRITIC, Tip.DOUBLE_VOWEL, Tip.KHNHOM, Tip.DOUBLE_STOP)
        .map { tip -> { TipRow(tip, it) } })
    section("Latin keyboard", rows = listOf<@androidx.compose.runtime.Composable (androidx.compose.ui.graphics.Shape) -> Unit>({ TipRow(Tip.ROMAN, it) }))
}
