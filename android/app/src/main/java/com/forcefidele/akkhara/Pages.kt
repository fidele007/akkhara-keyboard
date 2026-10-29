package com.forcefidele.akkhara

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.sp
import org.json.JSONArray
import org.json.JSONObject
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue

/** The settings pages the home screen opens, as on iOS (SettingsPages.swift). */

private fun toggle(app: SettingsActivity, key: String, title: String): @Composable (Shape) -> Unit =
    { SwitchRow(title, app.flags[key] == true, it) { on -> app.setFlag(key, on) } }

fun LazyListScope.typingPage(app: SettingsActivity) {
    section(
        footer = "Auto-correction fixes obvious typos in English and Khmer when you press space or punctuation, but leaves " +
            "unknown Khmer words like names alone. Backspace right after a correction to undo it for good. “.” Shortcut: " +
            "double tap space on the Latin keyboard for “. ”. Smart Punctuation types curly quotes and turns -- into —. " +
            "“។” Shortcut: the same on the Khmer keyboard for “។ ”.",
        rows = listOf(
            toggle(app, Settings.AUTO_CORRECTION, "Auto-correction"),
            toggle(app, Settings.AUTO_CAPS, "Auto-capitalization"),
            toggle(app, Settings.PERIOD_SHORTCUT, "“.” Shortcut"),
            toggle(app, Settings.KHAN_SHORTCUT, "“។” Shortcut"),
            toggle(app, Settings.SMART_PUNCTUATION, "Smart Punctuation"),
        ),
    )
    val model = app.string(Settings.REAL_WORD_MODEL, "neural")
    section(
        "Real-word correction",
        footer = "Fixes a typo that makes another English word, like “I came form the office” → “from”. Word statistics " +
            "fixes it when you press space. The neural model, the default, reads the whole sentence and fixes it after " +
            "the next word, with fewer false fixes.",
        rows = listOf("ngram" to "Word statistics", "neural" to "Neural model").map { (id, name) ->
            { shape -> RadioRow(t(name), id == model, shape) { app.setString(Settings.REAL_WORD_MODEL, id) } }
        },
    )
    val roman = app.flags[Settings.ROMAN_CORRECTION] == true
    section(
        "Khmer",
        footer = "“Roman → Khmer suggestions” suggests Khmer for words typed in Latin letters; with Auto-correction on, " +
            "space converts a word with one clear Khmer spelling. “Repeat sign ៗ” turns ក្រុម typed twice into ក្រុមៗ, " +
            "or only suggests it with Auto-correction off. Changes apply the next time the keyboard opens.",
        rows = listOfNotNull(
            { SwitchRow("Roman → Khmer suggestions", roman, it) { on -> app.setFlag(Settings.ROMAN_CORRECTION, on) } },
            if (roman) { { TipRow(Tip.ROMAN, it) } } else null,
            { SwitchRow("Repeat sign ៗ", app.flags[Settings.KHMER_REPEAT] == true, it) { on -> app.setFlag(Settings.KHMER_REPEAT, on) } },
        ),
    )
    section(
        footer = "Works on both the Khmer and Latin layouts: drag across the keys to type a whole word, and tap a suggestion to correct it.",
        rows = listOfNotNull(
            toggle(app, Settings.SWIPE, "Swipe typing"),
            if (app.flags[Settings.SWIPE] == true) { { TipRow(Tip.SWIPE, it) } } else null,
        ),
    )
}

/** The Latin layout, and the languages it suggests and corrects in. */
fun LazyListScope.latinKeyboardPage(app: SettingsActivity) {
    val chosen = app.string(Settings.LATIN_LAYOUT, "qwerty")
    section("Layout", rows = app.latinLayouts.map { (id, name) -> { RadioRow(name, id == chosen, it) { app.setString(Settings.LATIN_LAYOUT, id) } } })
    val enabled = app.string(Settings.LATIN_LANGUAGES, "en").split(",").filter { it.isNotEmpty() }
    section(
        "Languages",
        footer = "Suggestions, corrections and swipe typing use every language on, favoring the one you’re typing in; the " +
            "first one turned on leads at first. With none on, the Latin layout suggests only Khmer. Tap EN or FR beside " +
            "the logo on the keyboard to switch them there too.",
        rows = (enabled + Settings.latinLanguageNames.keys.filter { it !in enabled }).map { code ->
            { shape ->
                SwitchRow(Settings.latinLanguageNames[code] ?: code, code in enabled, shape) { on ->
                    app.setString(Settings.LATIN_LANGUAGES, (if (on) enabled + code else enabled - code).joinToString(","))
                }
            }
        },
    )
}

fun LazyListScope.fontPage(app: SettingsActivity) {
    val chosen = app.string(Settings.FONT, "system")
    section(
        footer = "Applies to Khmer letters on the keys and in suggestions; text you type keeps each app's font. Changes apply the next time the keyboard opens.",
        rows = KhmerFonts.choices.map { (id, name) ->
            { shape ->
                val family = remember(id) { KhmerFonts.typeface(app, id)?.let { FontFamily(it) } ?: FontFamily.Default }
                Cell(shape, id == chosen) {
                    ListItem(
                        headlineContent = { Text(name) },
                        supportingContent = { Text(t("ជាតិ សាសនា ព្រះមហាក្សត្រ"), fontFamily = family, fontSize = 20.sp) },
                        leadingContent = { RadioButton(id == chosen, null) },
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        modifier = Modifier.selectable(id == chosen, role = Role.RadioButton) { app.setString(Settings.FONT, id) },
                    )
                }
            }
        },
    )
}

/** Clipboard history: the toggle, the snippets kept for good, and clearing the rest. */
fun LazyListScope.clipboardPage(app: SettingsActivity) {
    val json = app.string(Settings.CLIPBOARD_ITEMS, "[]")
    val items = JSONArray(json)
    val snippets = (0 until items.length()).map { items.getJSONObject(it) }.filter { it.optBoolean("pinned") }
    fun save(keep: (JSONObject) -> Boolean, add: JSONObject? = null) {
        val next = JSONArray()
        add?.let(next::put)
        for (i in 0 until items.length()) items.getJSONObject(i).takeIf(keep)?.let(next::put)
        app.setString(Settings.CLIPBOARD_ITEMS, next.toString())
    }
    section(
        footer = "Adds a clipboard button to quick settings (tap the Akkhara logo on the keyboard) listing your snippets and " +
            "what you copied in the last day, up to 20 items. Skips one-time codes and passwords. Everything stays on this device.",
        rows = listOf(toggle(app, Settings.CLIPBOARD, "Clipboard history")),
    )
    section(
        "Snippets",
        footer = "Snippets stay at the top of the list until you delete them. Pin a copied item in the keyboard to keep it here too.",
        rows = snippets.map<JSONObject, @Composable (Shape) -> Unit> { snippet ->
            { shape ->
                Cell(shape) {
                    ListItem(
                        headlineContent = { Text(snippet.getString("text"), maxLines = 3) },
                        trailingContent = {
                            IconButton({ save({ it.getString("text") != snippet.getString("text") }) }) {
                                Icon(painterResource(R.drawable.ic_delete), "Delete")
                            }
                        },
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    )
                }
            }
        } + listOf<@Composable (Shape) -> Unit> { shape ->
            var text by rememberSaveable { mutableStateOf("") }
            Cell(shape) {
                ListItem(
                    headlineContent = {
                        OutlinedTextField(text, { text = it }, placeholder = { Text(t("New snippet")) }, modifier = Modifier.fillMaxWidth())
                    },
                    trailingContent = {
                        TextButton({
                            val trimmed = text.trim()
                            // Seconds since 2001, as the engine's ClipboardItem dates are.
                            val now = System.currentTimeMillis() / 1000.0 - 978_307_200
                            save({ it.getString("text") != trimmed }, JSONObject().put("text", trimmed).put("date", now).put("pinned", true))
                            text = ""
                        }, enabled = text.isNotBlank()) { Text(t("Add")) }
                    },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                )
            }
        },
    )
    section(footer = "Removes everything but your snippets.", rows = listOf({ shape ->
        ActionRow("Clear history", shape, destructive = true) { save({ it.optBoolean("pinned") }) }
    }))
}

fun LazyListScope.learningPage(app: SettingsActivity, go: (SettingsActivity.Screen) -> Unit) {
    section(
        footer = "Ranks the words you use, in Khmer, English and French, higher in suggestions, and remembers the corrections you " +
            "undo or pick, and the Khmer words you pick for roman spellings. Everything stays on this device.",
        rows = listOf(
            { SwitchRow("Learn from my typing", app.flags[Settings.WORD_LEARNING] == true, it) { on -> app.setFlag(Settings.WORD_LEARNING, on) } },
            { shape ->
                var confirm by rememberSaveable { mutableStateOf(false) }
                ActionRow("Forget learned words", shape, destructive = true) { confirm = true }
                if (confirm) AlertDialog(
                    onDismissRequest = { confirm = false },
                    title = { Text(t("Forget learned words?")) },
                    text = { Text(t("Everything the keyboard learned from your typing is cleared.")) },
                    confirmButton = {
                        TextButton({ confirm = false; Engine.start(app) { Engine.call("forget") } }) { Text(t("Forget")) }
                    },
                    dismissButton = { TextButton({ confirm = false }) { Text(t("Cancel")) } },
                )
            },
        ),
    )
    section(rows = listOf(
        { LinkRow(R.drawable.ic_menu_book, "Learned words", it) { go(SettingsActivity.Screen.LEARNED) } },
        { LinkRow(R.drawable.ic_translate, "Custom dictionary", it) { go(SettingsActivity.Screen.CUSTOM) } },
    ))
    section(
        footer = "Saves your settings, custom dictionary, clipboard snippets and everything the keyboard learned to one " +
            "file, to keep or to move to another phone. Restoring replaces what’s here, and Akkhara starts over.",
        rows = listOf(
            { ActionRow("Back up all data", it) { app.backUp() } },
            { shape ->
                ActionRow("Restore from backup", shape) { app.pickBackup() }
                app.pendingRestore?.let { uri ->
                    AlertDialog(
                        onDismissRequest = { app.pendingRestore = null },
                        title = { Text(t("Replace all data with this backup?")) },
                        text = { Text(t("Your settings and learned words are replaced by the backup's.")) },
                        confirmButton = { TextButton({ app.pendingRestore = null; app.restore(uri) }) { Text(t("Restore")) } },
                        dismissButton = { TextButton({ app.pendingRestore = null }) { Text(t("Cancel")) } },
                    )
                }
            },
        ),
    )
}

/** The words the keyboard learned, to search and remove (iOS: LearnedWordsView). */
fun LazyListScope.learnedWordsPage(app: SettingsActivity) {
    item {
        LaunchedEffect(Unit) {
            Engine.start(app) {
                app.learned.clear()
                app.learned += Engine.call("learnedWords").optJSONArray("list")?.strings().orEmpty()
            }
        }
        OutlinedTextField(app.learnedQuery, { app.learnedQuery = it }, Modifier.fillMaxWidth().padding(top = 8.dp),
            placeholder = { Text(t("Search learned words")) }, singleLine = true, shape = MaterialTheme.shapes.extraLarge,
            leadingIcon = { Icon(painterResource(R.drawable.ic_search), null) })
    }
    val shown = app.learned.filter { it.contains(app.learnedQuery, ignoreCase = true) }
    section(
        footer = if (app.learned.isEmpty()) "Nothing learned yet. As you type Khmer, the words you use appear here."
            else "Tap ✕ to remove a word; the keyboard forgets it. Saved roman spellings live in the custom dictionary.",
        rows = shown.map<String, @Composable (Shape) -> Unit> { word ->
            { shape ->
                Cell(shape) {
                    ListItem(
                        headlineContent = { Text(word) },
                        trailingContent = {
                            IconButton({
                                Engine.call("removeLearned", "words" to JSONArray(listOf(word)))
                                app.learned.remove(word)
                            }) { Icon(painterResource(R.drawable.ic_close), "Remove") }
                        },
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    )
                }
            }
        },
    )
}

/** Roman spellings of the user's own for Khmer words (iOS: CustomMappingsView). */
fun LazyListScope.customDictionaryPage(app: SettingsActivity) {
    val mappings = JSONArray(app.string(Settings.CUSTOM_MAPPINGS, "[]"))
    val list = (0 until mappings.length()).map { mappings.getJSONObject(it) }
    fun save(items: List<JSONObject>) = app.setString(Settings.CUSTOM_MAPPINGS, JSONArray(items).toString())
    section(
        footer = "Type the romanization on the Latin keyboard to get the Khmer word as a suggestion. Changes apply the next time the keyboard opens.",
        rows = listOf({ shape ->
            var khmer by rememberSaveable { mutableStateOf("") }
            var roman by rememberSaveable { mutableStateOf("") }
            Cell(shape) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(khmer, { khmer = it }, Modifier.fillMaxWidth(), placeholder = { Text(t("ពាក្យខ្មែរ (Khmer word)")) }, singleLine = true)
                    OutlinedTextField(roman, { roman = it }, Modifier.fillMaxWidth(), placeholder = { Text(t("Romanization (e.g. songsa)")) }, singleLine = true)
                    Button({
                        val item = JSONObject().put("khmer", khmer.trim()).put("roman", roman.trim().lowercase())
                        save(list.filter { it.getString("khmer") != item.getString("khmer") || it.getString("roman") != item.getString("roman") } + item)
                        khmer = ""; roman = ""
                    }, enabled = khmer.isNotBlank() && roman.isNotBlank() && roman.trim().all { it.isLetter() && it.code < 128 }) { Text(t("Add")) }
                }
            }
        }),
    )
    if (list.isNotEmpty()) section("My mappings", rows = list.reversed().map<JSONObject, @Composable (Shape) -> Unit> { item ->
        { shape ->
            Cell(shape) {
                ListItem(
                    headlineContent = { Text(item.getString("khmer")) },
                    supportingContent = { Text(item.getString("roman")) },
                    trailingContent = { IconButton({ save(list - item) }) { Icon(painterResource(R.drawable.ic_delete), "Delete") } },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                )
            }
        }
    })
}

fun LazyListScope.tipsPage() {
    section("Both keyboards", rows = listOf(Tip.SWITCH_LANGUAGE, Tip.LONG_PRESS, Tip.SPACE_SLIDE, Tip.SWIPE).map { tip -> { TipRow(tip, it) } })
    section("Khmer keyboard", rows = listOf(Tip.FLICK, Tip.FLICK_DOWN, Tip.DIACRITIC, Tip.DOUBLE_VOWEL, Tip.KHNHOM, Tip.DOUBLE_STOP)
        .map { tip -> { TipRow(tip, it) } })
    section("Latin keyboard", rows = listOf<@Composable (Shape) -> Unit>({ TipRow(Tip.ROMAN, it) }))
    section("Suggestion bar", rows = listOf<@Composable (Shape) -> Unit>({ TipRow(Tip.LOGO, it) }, { TipRow(Tip.EMOJI_SEARCH, it) }))
}

/** Dictation: the mic on the keyboard, the microphone, and the voice model it needs (iOS: VoiceModelCard). */
fun LazyListScope.dictationPage(app: SettingsActivity) {
    section(
        footer = "Shows the mic on the keyboard. Tap it, speak Khmer, then tap ✓ to type what you said. It runs on this device and works offline; nothing you say is sent anywhere.",
        rows = listOf(toggle(app, Settings.DICTATION, "Dictation")),
    )
    section("Microphone", rows = listOf({ shape ->
        if (app.micAllowed) LinkRow(R.drawable.ic_check, "Microphone allowed", shape)
        else ActionRow("Allow microphone", shape) { app.askForMic() }
    }))
    section(
        "Voice model",
        footer = "Download the Khmer voice model once. Dictation works offline after that.",
        rows = listOf({ shape ->
            Cell(shape) {
                @Suppress("UNUSED_EXPRESSION") Dictation.installs
                val installed = Dictation.installed(app) != null
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(t("Khmer voice model"), style = MaterialTheme.typography.titleMedium)
                    val progress = Dictation.progress
                    when {
                        progress != null -> {
                            androidx.compose.material3.LinearWavyProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
                            Text("${(progress * 100).toInt()}%", color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        installed -> {
                            Text(t("Ready") + " · " + "%.0f MB".format(Dictation.installedSize(app) / 1e6), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            TextButton({ Dictation.delete(app) }) { Text(t("Delete"), color = MaterialTheme.colorScheme.error) }
                        }
                        else -> {
                            Text(t("About 380 MB. Use Wi-Fi."), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Button({ Dictation.download(app) }) { Text(t("Download")) }
                        }
                    }
                    Dictation.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                }
            }
        }),
    )
}
