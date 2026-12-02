package com.forcefidele.akkhara

import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver

/** The same record/edit/copy workflow as the iOS host app. */
@Composable
fun StandaloneDictation(app: SettingsActivity) {
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    var text by rememberSaveable { mutableStateOf("") }
    var recording by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var level by remember { mutableStateOf(0f) }
    var error by remember { mutableStateOf<String?>(null) }
    var copied by remember { mutableStateOf(false) }
    var session by remember { mutableStateOf<LiveDictationSession?>(null) }
    DisposableEffect(app) {
        fun cancel() { session?.cancel(); session = null; recording = false; busy = false }
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_STOP) cancel() }
        app.lifecycle.addObserver(observer)
        onDispose { app.lifecycle.removeObserver(observer); cancel() }
    }
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(t(when (Dictation.language) { "en" -> "Speak in English"; "fr" -> "Speak in French"; else -> "Speak in Khmer" }), style = MaterialTheme.typography.titleMedium)
        Text(t(if (app.flags[Settings.DONATE_DICTATIONS] == true && DictationDonation.isAvailable(app)) "Phrases you correct are sent to help train the voice model."
            else "Your voice stays on this device."), style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (recording) LinearProgressIndicator(progress = { Dictation.meter(level) }, modifier = Modifier.fillMaxWidth())
        if (busy) LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
        OutlinedTextField(text, { text = it; copied = false }, modifier = Modifier.fillMaxWidth(),
            label = { Text(t("Dictation transcript")) }, minLines = 4, maxLines = 8, readOnly = recording || busy)
        error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button({
                copied = false
                error = null
                if (recording) {
                    recording = false; busy = true
                    session?.finish { result -> text = result.text; busy = false; session = null }
                } else {
                    focus.clearFocus()
                    keyboard?.hide()
                    text = ""
                    val next = LiveDictationSession(app, { text = it }, { level = it }, { error = it })
                    if (next.start()) { session = next; recording = true }
                    else error = t("Couldn’t start the microphone. Try again.")
                }
            }, enabled = !busy && app.micAllowed) {
                Text(t(if (recording) "Finish dictation" else "Start recording"))
            }
            TextButton({
                app.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Dictation", text))
                copied = true
            }, enabled = text.isNotBlank() && !recording && !busy) { Text(t(if (copied) "Copied" else "Copy text")) }
        }
        Text(t("Text updates as you speak. Finish dictation to edit, then copy your text."),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
