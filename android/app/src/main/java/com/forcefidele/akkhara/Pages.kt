package com.forcefidele.akkhara

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.fillMaxWidth as fillWidth
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Slider
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.unit.dp
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.runtime.mutableIntStateOf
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
import androidx.compose.ui.draw.rotate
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
        rows = listOf(
            toggle(app, Settings.AUTO_CORRECTION, "Auto-correction"),
            toggle(app, Settings.AUTO_CAPS, "Auto-capitalization"),
            toggle(app, Settings.PERIOD_SHORTCUT, "“.” Shortcut"),
            toggle(app, Settings.KHAN_SHORTCUT, "“។” Shortcut"),
            toggle(app, Settings.SMART_PUNCTUATION, "Smart Punctuation"),
        ),
    )
    section(
        "Key presses",
        rows = listOf(toggle(app, Settings.KEY_VIBRATION, "Vibration"), toggle(app, Settings.KEY_SOUND, "Sound")),
    )
    val model = app.string(Settings.REAL_WORD_MODEL, "neural")
    section(
        "Real-word correction",
        footer = "Corrects words used by mistake, such as “form” for “from”. Word statistics corrects on space; the neural model waits for the next word.",
        rows = listOf("ngram" to "Word statistics", "neural" to "Neural model").map { (id, name) ->
            { shape -> RadioRow(t(name), id == model, shape) { app.setString(Settings.REAL_WORD_MODEL, id) } }
        },
    )
    val roman = app.flags[Settings.ROMAN_CORRECTION] == true
    section(
        "Khmer",
        footer = "With auto-correction on, space converts Latin spellings to Khmer and repeated words to ៗ. Reopen the keyboard to apply changes.",
        rows = listOfNotNull(
            { SwitchRow("Roman → Khmer suggestions", roman, it) { on -> app.setFlag(Settings.ROMAN_CORRECTION, on) } },
            if (roman) { { TipRow(Tip.ROMAN, it) } } else null,
            { SwitchRow("Repeat sign ៗ", app.flags[Settings.KHMER_REPEAT] == true, it) { on -> app.setFlag(Settings.KHMER_REPEAT, on) } },
        ),
    )
    section(
        rows = listOfNotNull(
            toggle(app, Settings.SWIPE, "Swipe typing"),
            if (app.flags[Settings.SWIPE] == true) toggle(app, Settings.COLOURFUL_TRAIL, "Colorful trail") else null,
            if (app.flags[Settings.SWIPE] == true) toggle(app, Settings.SWIPE_AUTOSPACE, "Autospace") else null,
            if (app.flags[Settings.SWIPE] == true) { { TipRow(Tip.SWIPE, it) } } else null,
        ),
    )
    section(
        footer = "Drag left from the backspace key to delete a word at a time instead of a character; drag back to restore.",
        rows = listOf(toggle(app, Settings.DRAG_DELETE_BY_WORD, "Backspace swipe deletes words")),
    )
    section(
        footer = "Send eligible English words to your selected Android spell checker for extra suggestions. Its privacy policy applies.",
        rows = listOf(toggle(app, Settings.SYSTEM_SPELLING, "Android spell checker")),
    )
    section(
        footer = "Suggests the names in your contacts. They stay on this device. Reopen the keyboard to apply changes.",
        rows = listOf({ SwitchRow("Contact names", app.flags[Settings.CONTACT_NAMES] == true, it) { on -> app.setContactNames(on) } }),
    )
}

/** The Latin layout, and the languages it suggests and corrects in. */
fun LazyListScope.latinKeyboardPage(app: SettingsActivity) {
    val chosen = app.string(Settings.LATIN_LAYOUT, "qwerty")
    section("Layout", rows = app.latinLayouts.map { (id, name) -> { RadioRow(name, id == chosen, it) { app.setString(Settings.LATIN_LAYOUT, id) } } })
    val enabled = app.string(Settings.LATIN_LANGUAGES, "en").split(",").filter { it.isNotEmpty() }
    section(
        "Languages",
        footer = "Suggestions use the languages you enable. Drag to choose which leads at first. With none enabled, only Khmer is suggested.",
        rows = (enabled + Settings.latinLanguageNames.keys.filter { it !in enabled }).map { code ->
            { shape ->
                var height by remember { mutableIntStateOf(0) }
                val index = enabled.indexOf(code)
                Box(Modifier.onSizeChanged { height = it.height }) {
                    SwitchRow(Settings.latinLanguageNames[code] ?: code, index >= 0, shape,
                        leading = if (index >= 0 && enabled.size > 1) ({
                            DragHandle(index, enabled.size, { height }) { from, to ->
                                val order = app.string(Settings.LATIN_LANGUAGES, "en").split(",").toMutableList()
                                order.add(to, order.removeAt(from))
                                app.setString(Settings.LATIN_LANGUAGES, order.joinToString(","))
                            }
                        }) else null) { on ->
                        app.setString(Settings.LATIN_LANGUAGES, (if (on) enabled + code else enabled - code).joinToString(","))
                    }
                }
            }
        },
    )
}

fun LazyListScope.fontPage(app: SettingsActivity) {
    val chosen = app.string(Settings.FONT, "system")
    section(
        footer = "Used for Khmer keys and suggestions. Reopen the keyboard to apply.",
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
        footer = "Keeps up to 20 copied items for 24 hours on this device. Open from the Akkhara logo.",
        rows = listOf(toggle(app, Settings.CLIPBOARD, "Clipboard history")),
    )
    section(
        "Snippets",
        footer = "Pin copied text to keep it as a snippet.",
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
        footer = "Remembers your words and corrections on this device.",
        rows = listOf(
            { SwitchRow("Learn from my typing", app.flags[Settings.WORD_LEARNING] == true, it) { on -> app.setFlag(Settings.WORD_LEARNING, on) } },
            { shape ->
                var confirm by rememberSaveable { mutableStateOf(false) }
                ActionRow("Forget learned words", shape, destructive = true) { confirm = true }
                if (confirm) AlertDialog(
                    onDismissRequest = { confirm = false },
                    title = { Text(t("Forget learned words?")) },
                    text = { Text(t("This clears all learned words and corrections.")) },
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
        footer = "Backs up settings, dictionaries, snippets and learned words.",
        rows = listOf(
            { ActionRow("Back up all data", it) { app.backUp() } },
            { shape ->
                ActionRow("Restore from backup", shape) { app.pickBackup() }
                app.pendingRestore?.let { uri ->
                    AlertDialog(
                        onDismissRequest = { app.pendingRestore = null },
                        title = { Text(t("Replace all data with this backup?")) },
                        text = { Text(t("This replaces your settings, dictionaries, snippets and learned words.")) },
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
                val fixes = Engine.call("learnedCorrections").optJSONArray("list") ?: JSONArray()
                app.learnedCorrections.clear()
                app.learnedCorrections += (0 until fixes.length()).map { fixes.getJSONObject(it) }
                    .map { it.getString("typed") to it.getString("correction") }
            }
        }
        OutlinedTextField(app.learnedQuery, { app.learnedQuery = it }, Modifier.fillMaxWidth().padding(top = 8.dp),
            placeholder = { Text(t("Search learned words")) }, singleLine = true, shape = MaterialTheme.shapes.extraLarge,
            leadingIcon = { Icon(painterResource(R.drawable.ic_search), null) })
    }
    val fixes = app.learnedCorrections.filter { (typed, word) -> "$typed → $word".contains(app.learnedQuery, ignoreCase = true) }
    if (fixes.isNotEmpty()) section(
        "Learned corrections",
        footer = "Corrections you taught by picking a word from the bar. Undoing one while typing removes it too.",
        rows = fixes.map<Pair<String, String>, @Composable (Shape) -> Unit> { fix ->
            { shape ->
                Cell(shape) {
                    ListItem(
                        headlineContent = { Text("${fix.first} → ${fix.second}") },
                        trailingContent = {
                            IconButton({
                                Engine.call("removeCorrection", "words" to JSONArray(listOf(fix.first)))
                                app.learnedCorrections.remove(fix)
                            }) { Icon(painterResource(R.drawable.ic_close), "Remove") }
                        },
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    )
                }
            }
        },
    )
    val shown = app.learned.filter { it.contains(app.learnedQuery, ignoreCase = true) }
    section(
        footer = if (app.learned.isEmpty()) "Nothing learned yet. Words you type that aren't in the dictionary appear here."
            else "Latin spellings are in Custom dictionary.",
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

/** Roman spellings of the user's own for Khmer words (iOS: CustomMappingsView). Tapping one edits it. */
fun LazyListScope.customDictionaryPage(app: SettingsActivity) {
    val list = app.mappings()
    val editing = app.editingMapping
    val mapping = CustomDictionary.Mapping(app.mappingKhmer.trim(), app.mappingRoman.trim().lowercase())
    val valid = CustomDictionary.isKhmer(mapping.khmer) && CustomDictionary.isRoman(mapping.roman) &&
        list.withIndex().none { (i, other) -> i != editing && other == mapping }
    section(
        if (editing == null) "New mapping" else "Edit mapping",
        footer = "Add a Latin spelling for a Khmer suggestion. Reopen the keyboard to apply.",
        rows = listOf({ shape ->
            Cell(shape) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(app.mappingKhmer, { app.mappingKhmer = it }, Modifier.fillMaxWidth(), placeholder = { Text(t("ពាក្យខ្មែរ (Khmer word)")) }, singleLine = true)
                    OutlinedTextField(app.mappingRoman, { app.mappingRoman = it }, Modifier.fillMaxWidth(), placeholder = { Text(t("Romanization (e.g. songsa)")) }, singleLine = true)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button({
                            app.saveMappings(if (editing in list.indices) list.toMutableList().apply { set(editing!!, mapping) } else list + mapping)
                            app.editMapping(null)
                        }, enabled = valid) { Text(t(if (editing == null) "Add" else "Save changes")) }
                        if (editing != null) TextButton({ app.editMapping(null) }) { Text(t("Cancel")) }
                    }
                }
            }
        }),
    )
    if (list.isNotEmpty()) section("My mappings", rows = list.withIndex().reversed().map<IndexedValue<CustomDictionary.Mapping>, @Composable (Shape) -> Unit> { (i, item) ->
        { shape ->
            Cell(shape, i == editing) {
                ListItem(
                    headlineContent = { Text(item.khmer) },
                    supportingContent = { Text(item.roman) },
                    trailingContent = {
                        IconButton({
                            app.saveMappings(list - item)
                            // The places after it move up one.
                            if (editing == i) app.editMapping(null) else if (editing != null && editing > i) app.editingMapping = editing - 1
                        }) { Icon(painterResource(R.drawable.ic_delete), t("Delete")) }
                    },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = Modifier.clickable { app.editMapping(i, item) },
                )
            }
        }
    })
    section(rows = listOfNotNull(
        { LinkRow(R.drawable.ic_download, "Import from file", it) { app.importDictionary() } },
        if (list.isNotEmpty()) { { LinkRow(R.drawable.ic_upload, "Export", it) { app.exportDictionary() } } } else null,
    ))
}

fun LazyListScope.tipsPage() {
    section("Both keyboards", rows = listOf(Tip.SWITCH_LANGUAGE, Tip.LONG_PRESS, Tip.SPACE_SLIDE, Tip.SWIPE).map { tip -> { TipRow(tip, it) } })
    section("Khmer keyboard", rows = listOf(Tip.FLICK, Tip.FLICK_DOWN, Tip.DIACRITIC, Tip.DOUBLE_VOWEL, Tip.KHNHOM, Tip.DOUBLE_STOP)
        .map { tip -> { TipRow(tip, it) } })
    section("Khmerism layout", rows = listOf(Tip.KHMERISM_STOP, Tip.KHMERISM_DIGIT, Tip.KHMERISM_DIACRITIC).map { tip -> { TipRow(tip, it) } })
    section("Latin keyboard", rows = listOf<@Composable (Shape) -> Unit>({ TipRow(Tip.ROMAN, it) }, { TipRow(Tip.TEACH, it) }))
    section("Suggestion bar", rows = listOf<@Composable (Shape) -> Unit>({ TipRow(Tip.LOGO, it) }, { TipRow(Tip.PASTE, it) },
        { TipRow(Tip.HIDE_KEYBOARD, it) }, { TipRow(Tip.EMOJI_SEARCH, it) }))
}

/** Dictation: the mic on the keyboard, the microphone, and the voice model it needs (iOS: VoiceModelCard). */
fun LazyListScope.dictationPage(app: SettingsActivity) {
    // Typo review, suggestions and donation are Khmer-only (iOS: DictationView).
    if (Dictation.isKhmer) {
        section(
            footer = "After dictating, review uncertain words before the text is inserted. Off, dictated text goes straight into the field.",
            rows = listOf(toggle(app, Settings.DICTATION_TYPO_CORRECTION, "Correct possible typos")),
        )
        section(
            footer = "Suggest alternatives for uncertain words in the keyboard review. Tap a suggestion to accept it, or Undo to restore your words.",
            rows = listOf(toggle(app, Settings.EXPERIMENTAL_DICTATION_SUGGESTIONS, "Experimental dictation suggestions")),
        )
    }
    section(
        footer = if (Dictation.isKhmer) "Speak Khmer to type. Audio stays on your device." else "Speak to type. Audio stays on your device.",
        rows = listOf(toggle(app, Settings.DICTATION, "Dictation")),
    )
    section("Dictation language", rows = listOf({ shape ->
        Cell(shape) {
            LaunchedEffect(Unit) { Dictation.loadLanguage(app) }
            Row(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf("km", "en", "fr").forEach { code ->
                    androidx.compose.material3.FilterChip(selected = Dictation.language == code, enabled = Dictation.progress == null,
                        onClick = { Dictation.setLanguage(app, code) }, label = { Text(Dictation.languageName(code)) })
                }
            }
        }
    }))
    if (run { @Suppress("UNUSED_EXPRESSION") Dictation.installs; Dictation.installed(app) != null }) section(rows = listOf({ shape ->
        Cell(shape) { StandaloneDictation(app) }
    }))
    DictationDonation.deletionCode(app)?.let { code ->
        section(footer = L10n.t("To delete past donations, email forcefidele@protonmail.com with code %s.").format(code))
    }
    section("Microphone", rows = listOf({ shape ->
        if (app.micAllowed) LinkRow(R.drawable.ic_check, "Microphone allowed", shape)
        else ActionRow("Allow microphone", shape) { app.askForMic() }
    }))
    section(
        "Voice model",
        footer = "Download once to dictate offline.",
        rows = listOf({ shape ->
            Cell(shape) {
                @Suppress("UNUSED_EXPRESSION") Dictation.installs
                val installed = Dictation.installed(app) != null
                LaunchedEffect(Dictation.installs) { Dictation.refreshModelInfo() }
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(t(if (Dictation.isKhmer) "Khmer voice model" else "English & French voice model"), style = MaterialTheme.typography.titleMedium)
                    val progress = Dictation.progress
                    when {
                        progress != null -> {
                            androidx.compose.material3.LinearWavyProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
                            Text("${(progress * 100).toInt()}%", color = MaterialTheme.colorScheme.onSurfaceVariant)
                            TextButton({ Dictation.cancelDownload() }, enabled = progress < 1f) {
                                Text(t(if (progress < 1f) "Cancel download" else "Verifying download…"))
                            }
                        }
                        installed -> {
                            Text(t("Ready") + " · " + "%.0f MB".format(Dictation.installedSize(app) / 1e6), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            if (Dictation.updateAvailable(app)) {
                                Button({ Dictation.download(app) }) { Text(t("Update model")) }
                            }
                            TextButton({ Dictation.refreshModelInfo() }, enabled = !Dictation.checking) {
                                Text(t(if (Dictation.checking) "Checking for updates…" else "Check for updates"))
                            }
                            if (Dictation.checked && !Dictation.checking && !Dictation.updateAvailable(app)) {
                                Text(t("Voice model is up to date"), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            TextButton({ app.confirmDeleteModel = true }) { Text(t("Delete"), color = MaterialTheme.colorScheme.error) }
                            if (app.confirmDeleteModel) AlertDialog(onDismissRequest = { app.confirmDeleteModel = false },
                                title = { Text(t("Remove the voice model?")) },
                                text = { Text(t("Dictation won't work until you download it again.")) },
                                confirmButton = { TextButton({ app.confirmDeleteModel = false; Dictation.delete(app) }) { Text(t("Delete")) } },
                                dismissButton = { TextButton({ app.confirmDeleteModel = false }) { Text(t("Cancel")) } })
                        }
                        else -> {
                            val size = android.text.format.Formatter.formatShortFileSize(app, Dictation.availableModel.size)
                            Text(t("%s. Use Wi-Fi.").format(size), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Button({ Dictation.download(app) }) { Text(t("Download")) }
                        }
                    }
                    Dictation.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                }
            }
        }),
    )
}

/** Everything for finding problems, as iOS's Developer page: dictation trace, timing, recorded corrections, swipe log. */
fun LazyListScope.developerPage(app: SettingsActivity, go: (SettingsActivity.Screen) -> Unit) {
    @Suppress("UNUSED_EXPRESSION") app.diagnosticsVersion
    fun has(name: String) = Diagnostics.exists(app, name)
    fun clear(name: String) { Diagnostics.clear(app, name); app.diagnosticsVersion++ }
    // Each log opens on its own page, as on iOS.
    section(rows = listOf(
        { LinkRow(R.drawable.ic_menu_book, "Dictation log", it) { go(SettingsActivity.Screen.DICTATION_LOG) } },
        { LinkRow(R.drawable.ic_touch_app, "Touch log", it) { go(SettingsActivity.Screen.TOUCH_LOG) } },
    ))
    section(
        footer = "How long each lookup and neural-model step takes while you type, to find what makes suggestions slow. Type for a while, then export it.",
        rows = listOfNotNull(
            { shape -> SwitchRow("Record timing", app.flags[Settings.RECORD_TIMING] == true, shape) { on ->
                app.setFlag(Settings.RECORD_TIMING, on); Diagnostics.applyTiming(app) } },
            if (has(Diagnostics.TIMING)) { shape -> ActionRow("Export timing log", shape) { app.exportLog(Diagnostics.TIMING, "Akkhara-timing-log.txt") } } else null,
            if (has(Diagnostics.TIMING)) { shape -> ActionRow("Delete timing log", shape, destructive = true) { clear(Diagnostics.TIMING) } } else null,
        ),
    )
    val recorded = Diagnostics.recordedCorrections(app)
    section(
        footer = "Records the corrections the keyboard makes, the ones you undo, and the words you pick, each with only the few words around it. They stay on this device until you export them to help improve the keyboard.",
        rows = listOfNotNull(
            toggle(app, Settings.RECORD_CORRECTIONS, "Record corrections"),
            if (recorded > 0) { shape -> ActionRow(t("Export %d recorded corrections").format(recorded), shape) { app.exportLog(Diagnostics.TYPING, "Akkhara-corrections.jsonl") } } else null,
            if (recorded > 0) { shape -> ActionRow("Delete recorded corrections", shape, destructive = true) { app.confirmDeleteRecorded = true } } else null,
        ),
    )
    section(
        footer = "Nintype-style reads every touch, taps included, on one timeline and searches the dictionary like Nintype. Experimental: off, swipes use the Current decoder. Applies to the next swipe. Nintype touches: any touch that leaves its key or drifts (more the longer it is held) is read as a stroke, and swipes are measured in Nintype's own units, as in Nintype.",
        rows = listOf(toggle(app, Settings.NINTYPE_SWIPES, "Nintype-style swipe engine"), toggle(app, Settings.NINTYPE_TOUCHES, "Nintype touches")),
    )
    val swipes = Diagnostics.recordedSwipes(app)
    section(
        footer = "For tuning swipe typing: each swipe as every finger’s path and timing, the words the keyboard returned, and which one you picked. Contains the words you swiped; never recorded in password, address or number fields. Stays on this device until you export it.",
        rows = listOfNotNull(
            toggle(app, Settings.RECORD_SWIPES, "Record swipes"),
            if (swipes > 0) { shape -> ActionRow("Export $swipes swipe records", shape) { app.exportLog(Diagnostics.SWIPE_FINGERS, "Akkhara-two-finger-swipes.jsonl") } } else null,
            if (swipes > 0) { shape -> ActionRow("Delete swipe records", shape, destructive = true) { clear(Diagnostics.SWIPE_FINGERS) } } else null,
        ),
    )
    item { if (app.confirmDeleteRecorded) AlertDialog(onDismissRequest = { app.confirmDeleteRecorded = false },
            title = { Text(t("Delete recorded corrections?")) },
            confirmButton = { TextButton({ app.confirmDeleteRecorded = false; clear(Diagnostics.TYPING) }) { Text(t("Delete")) } },
            dismissButton = { TextButton({ app.confirmDeleteRecorded = false }) { Text(t("Cancel")) } }) }
}


/**
 * The keyboard's look: a live preview (over the photo, if there is one), ready-made themes, and a colour for the
 * keys and for the background, which is a colour or a photo. Applies the next time the keyboard opens.
 */
fun LazyListScope.themePage(app: SettingsActivity) {
    item {
        var keys by app::keyColour
        var plate by app::plateColour
        var plate2 by app::plateColour2
        var style by app::keyStyle
        LaunchedEffect(Unit) { app.hasPhoto = Settings.photoColor(app) != null }
        fun save(key: String, value: Int?) =
            Settings.prefs(app).edit().apply { if (value == null) remove(key) else putInt(key, value) }.apply()
        fun setKeys(value: Int?) { keys = value; save(Settings.THEME_KEY_COLOR, value) }
        fun setPlate(value: Int?) { plate = value; save(Settings.PLATE_COLOR, value) }
        fun setPlate2(value: Int?) { plate2 = value; save(Settings.PLATE_COLOR_2, value) }
        fun setStyle(value: Int) { style = value; Settings.prefs(app).edit().putInt(Settings.KEY_STYLE, value).apply() }
        val photo = rememberPhoto(app)
        val mode = if (app.hasPhoto) 2 else if (plate2 != null) 1 else 0
        Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(t("Themes"), style = MaterialTheme.typography.titleSmall)
            for (row in KEY_THEMES.chunked(3)) Row(Modifier.fillWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                for (theme in row) Column(
                    Modifier.weight(1f).clickable {
                        setKeys(theme.keys); setPlate(theme.plate); setPlate2(theme.plate2); setStyle(theme.style); app.removePhoto()
                    },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    val chosen = !app.hasPhoto && keys == theme.keys && plate == theme.plate && plate2 == theme.plate2 && style == theme.style
                    val shape = RoundedCornerShape(12.dp)
                    Box(
                        Modifier.fillMaxWidth().aspectRatio(1.5f).clip(shape).backdrop(theme.plate, theme.plate2)
                            .border(if (chosen) 3.dp else 1.5.dp, if (chosen) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline.copy(alpha = 0.5f), shape)
                            .padding(10.dp),
                    ) {
                        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                            repeat(2) { Row(Modifier.weight(1f).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                repeat(4) { Box(Modifier.weight(1f).fillMaxHeight().keyShape(theme.keys, theme.style, 4.dp)) }
                            } }
                        }
                        if (chosen) Box(
                            Modifier.align(Alignment.TopEnd).size(22.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary),
                            contentAlignment = Alignment.Center,
                        ) { Text("✓", color = Color.White, style = MaterialTheme.typography.labelMedium) }
                    }
                    Spacer(Modifier.height(4.dp))
                    Text(t(theme.name), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }

            Text(t("Keys"), style = MaterialTheme.typography.titleSmall)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for ((value, label) in listOf(Settings.STYLE_SOLID to "Solid", Settings.STYLE_TRANSLUCENT to "Translucent", Settings.STYLE_OUTLINE to "Outline"))
                    androidx.compose.material3.FilterChip(style == value, { setStyle(value) }, { Text(t(label)) })
            }
            ColourEditor(keys, 0xFFFFFF, ::setKeys)

            Text(t("Background"), style = MaterialTheme.typography.titleSmall)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                androidx.compose.material3.FilterChip(mode == 0, { app.removePhoto(); setPlate2(null) }, { Text(t("Color")) })
                androidx.compose.material3.FilterChip(mode == 1, { app.removePhoto(); if (plate2 == null) setPlate2(0x2F80ED) }, { Text(t("Gradient")) })
                androidx.compose.material3.FilterChip(mode == 2, { setPlate2(null); if (!app.hasPhoto) app.choosePhoto() }, { Text(t("Image")) })
            }
            if (photo != null) {
                Row(Modifier.fillWidth().clickable { app.choosePhoto() }, verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    androidx.compose.foundation.Image(photo, null, Modifier.size(width = 64.dp, height = 48.dp).clip(RoundedCornerShape(8.dp)),
                        contentScale = androidx.compose.ui.layout.ContentScale.Crop)
                    Text(t("Change image"), Modifier.weight(1f))
                }
            } else {
                ColourEditor(plate, 0xDFDFE5, ::setPlate, label = if (plate2 != null) "Top" else "Color")
                if (plate2 != null) ColourEditor(plate2, 0xDFDFE5, ::setPlate2, label = "Bottom")
            }

            if (keys != null || plate != null || plate2 != null || style != Settings.STYLE_SOLID || app.hasPhoto)
                TextButton({ setKeys(null); setPlate(null); setPlate2(null); setStyle(Settings.STYLE_SOLID); app.removePhoto() }) { Text(t("Reset")) }
        }
    }
}

/** A solid or top-to-bottom gradient background (0xRRGGBB; null is the system plate). */
private fun Modifier.backdrop(plate: Int?, plate2: Int?): Modifier {
    val top = Color(opaque(plate ?: 0xDFDFE5))
    return if (plate2 == null) background(top) else background(androidx.compose.ui.graphics.Brush.verticalGradient(listOf(top, Color(opaque(plate2)))))
}

/** A key as the keyboard draws it in `style`: solid, half see-through, or only an outline. */
private fun Modifier.keyShape(key: Int?, style: Int, radius: androidx.compose.ui.unit.Dp): Modifier {
    val color = Color(opaque(key ?: 0xFFFFFF))
    val shape = RoundedCornerShape(radius)
    return when (style) {
        Settings.STYLE_TRANSLUCENT -> background(color.copy(alpha = 0.5f), shape)
        Settings.STYLE_OUTLINE -> border(1.5.dp, color.copy(alpha = 0.7f), shape)
        else -> background(color, shape)
    }
}

/** One colour: a hex field and a row of presets. `current` null is the wallpaper-derived colour, shown as `fallback`. */
@Composable
private fun ColourEditor(current: Int?, fallback: Int, set: (Int?) -> Unit, label: String = "Color") {
    val shown = current ?: fallback
    var text by remember(current) { mutableStateOf("%06X".format(shown)) }
    androidx.compose.material3.OutlinedTextField(
        text, { input ->
            text = input.filter { it in "0123456789abcdefABCDEF" }.take(6).uppercase()
            if (text.length == 6) set(text.toInt(16))
        },
        Modifier.fillWidth(), label = { Text(t(label)) }, prefix = { Text("#") }, singleLine = true,
    )
    Row(Modifier.fillWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        for (preset in listOf(0xFFFFFF, 0xF2C94C, 0xF2994A, 0xEB5757, 0xBB6BD9, 0x2F80ED, 0x27AE60, 0x333333)) Box(
            Modifier.size(34.dp).clip(CircleShape).background(Color(opaque(preset))).clickable { set(preset) },
            contentAlignment = Alignment.Center,
        ) { if (current == preset) Text("✓", color = Color(textOn(preset))) }
    }
}

/** Ready-made looks (0xRRGGBB; null keeps the wallpaper-derived colour). Mirrors ThemePreset on iOS. */
private class KeyTheme(val name: String, val keys: Int?, val plate: Int?, val plate2: Int? = null, val style: Int = Settings.STYLE_SOLID)
private val KEY_THEMES = listOf(
    KeyTheme("Classic", null, null), KeyTheme("Midnight", 0x3A3F5C, 0x14161F), KeyTheme("Ocean", 0x2F80ED, 0xD6E8FF),
    KeyTheme("Forest", 0x27AE60, 0x16301F), KeyTheme("Sunset", 0xF2994A, 0x3A1C2B), KeyTheme("Rose", 0xFFFFFF, 0xF7C6D0),
    KeyTheme("Lavender", 0xBB6BD9, 0x2A1B3D), KeyTheme("Sand", 0xFFF6E0, 0xE8D9B5), KeyTheme("Slate", 0x4B5563, 0x1F2937),
    KeyTheme("Dusk", 0xFFFFFF, 0xF2994A, 0xEB5757, Settings.STYLE_TRANSLUCENT),
    KeyTheme("Lagoon", 0xFFFFFF, 0x2F5BEA, 0x6FD3F2, Settings.STYLE_TRANSLUCENT),
    KeyTheme("Noir", 0xFFFFFF, 0x000000, null, Settings.STYLE_OUTLINE),
)

@Composable
private fun rememberPhoto(app: SettingsActivity) = remember(app.hasPhoto, app.photoVersion) {
    if (app.hasPhoto) android.graphics.BitmapFactory.decodeFile(Settings.photoFile(app).path)?.asImageBitmap() else null
}

/** The keyboard's look as it will appear; pinned under the app bar while the page scrolls. */
@Composable
fun ThemePreview(app: SettingsActivity) {
    val photo = rememberPhoto(app)
    val style = app.keyStyle
    val behind = if (photo != null) Settings.photoColor(app) else app.plateColour2?.let { mix(app.plateColour ?: 0xDFDFE5, it) }
    val onKey = if (style == Settings.STYLE_OUTLINE) textOn(behind ?: app.plateColour ?: 0xDFDFE5) else textOn(app.keyColour ?: 0xFFFFFF)
    Column(Modifier.fillWidth().padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 4.dp)) {
        Box(Modifier.fillWidth().clip(RoundedCornerShape(12.dp))) {
            if (photo != null) androidx.compose.foundation.Image(
                photo, null, Modifier.matchParentSize(), contentScale = androidx.compose.ui.layout.ContentScale.Crop,
            ) else Box(Modifier.matchParentSize().backdrop(app.plateColour, app.plateColour2))
            Row(Modifier.fillWidth().padding(8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (letter in "qwerty") Box(
                    Modifier.weight(1f).height(40.dp).keyShape(app.keyColour, style, 8.dp),
                    contentAlignment = Alignment.Center,
                ) { Text(letter.toString(), color = Color(onKey), fontSize = 18.sp) }
            }
        }
        Text(t("Changes apply the next time the keyboard opens."), Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}


/** One diagnostic log on its own page: its lines, then export and clear. */
fun LazyListScope.diagnosticLogPage(app: SettingsActivity, title: String, name: String, file: String, footer: String) {
    @Suppress("UNUSED_EXPRESSION") app.diagnosticsVersion
    val lines = Diagnostics.lines(app, name).take(200)
    section(footer = footer, rows = listOf { shape ->
        Cell(shape) {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (lines.isEmpty()) Text(t("Nothing logged yet."), color = MaterialTheme.colorScheme.onSurfaceVariant)
                lines.forEach { Text(it.substringAfter('T').take(8) + " " + it.substringAfter(' ', it), fontFamily = FontFamily.Monospace, fontSize = 11.sp) }
            }
        }
    })
    if (lines.isNotEmpty()) section(rows = listOf(
        { shape -> ActionRow("Export $title", shape) { app.exportLog(name, file) } },
        { shape -> ActionRow("Clear $title", shape, destructive = true) { Diagnostics.clear(app, name); app.diagnosticsVersion++ } },
    ))
}
