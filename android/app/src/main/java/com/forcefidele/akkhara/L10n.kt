package com.forcefidele.akkhara

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject

/**
 * The app's language, English or Khmer, as the iOS app chooses it: the Khmer
 * is the iOS app's own translations (km.json, from l10n.py), looked up by
 * the English text.
 */
object L10n {
    /** Khmer unless the user picked English, as on iOS. Compose redraws when it changes. */
    var khmer by mutableStateOf(true)
    private var table: Map<String, String> = emptyMap()

    fun load(context: Context) {
        if (table.isEmpty()) table = runCatching {
            val json = JSONObject(context.assets.open("km.json").bufferedReader().readText())
            json.keys().asSequence().associateWith { json.getString(it) }
        }.getOrDefault(emptyMap())
        khmer = Settings.prefs(context).getString(Settings.APP_LANGUAGE, "km") == "km"
    }

    fun set(context: Context, khmer: Boolean) {
        this.khmer = khmer
        Settings.prefs(context).edit().putString(Settings.APP_LANGUAGE, if (khmer) "km" else "en").apply()
    }

    fun t(english: String): String = if (khmer) table[english.lowercase()] ?: english else english
}

/** `english` in the app's language. */
fun t(english: String) = L10n.t(english)
