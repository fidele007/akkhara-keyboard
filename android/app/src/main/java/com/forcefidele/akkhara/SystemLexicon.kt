package com.forcefidele.akkhara

import android.content.Context
import android.provider.ContactsContract.CommonDataKinds.StructuredName
import android.provider.UserDictionary
import android.view.textservice.SentenceSuggestionsInfo
import android.view.textservice.SpellCheckerSession
import android.view.textservice.SuggestionsInfo
import android.view.textservice.TextInfo
import android.view.textservice.TextServicesManager
import org.json.JSONArray
import java.util.Locale

/** What iOS's supplementary lexicon is: the user's own words and shortcuts, from Android's user dictionary
 * (a keyboard may read it without a permission). A word with a shortcut types as that shortcut and becomes
 * the word; a word without one is a name to offer and keep as written. */
object SystemLexicon {
    private const val LIMIT = 5000

    fun userDictionary(context: Context): List<Pair<String, String>> = runCatching {
        context.contentResolver.query(UserDictionary.Words.CONTENT_URI,
            arrayOf(UserDictionary.Words.WORD, UserDictionary.Words.SHORTCUT), null, null, null)?.use { cursor ->
            val out = ArrayList<Pair<String, String>>()
            while (cursor.moveToNext() && out.size < LIMIT) {
                val word = cursor.getString(0).orEmpty().trim()
                if (word.isNotEmpty()) out += (cursor.getString(1)?.trim()?.takeIf { it.isNotEmpty() } ?: word) to word
            }
            out
        }
    }.getOrNull().orEmpty()

    /** First and last names from the contacts, only if the user turned "Contact names" on and the system agrees.
     * Each is a name to offer and keep as written. */
    fun contactNames(context: Context): List<Pair<String, String>> {
        if (!Settings.flag(context, Settings.CONTACT_NAMES) ||
            context.checkSelfPermission(android.Manifest.permission.READ_CONTACTS) != android.content.pm.PackageManager.PERMISSION_GRANTED) return emptyList()
        return runCatching {
            val names = LinkedHashSet<String>()
            context.contentResolver.query(android.provider.ContactsContract.Data.CONTENT_URI,
                arrayOf(StructuredName.GIVEN_NAME, StructuredName.FAMILY_NAME), "${android.provider.ContactsContract.Data.MIMETYPE} = ?",
                arrayOf(StructuredName.CONTENT_ITEM_TYPE), null)?.use { cursor ->
                while (cursor.moveToNext() && names.size < LIMIT) for (i in 0..1) cursor.getString(i)?.trim()?.takeIf { it.length > 1 }?.let { names += it }
            }
            names.map { it to it }
        }.getOrNull().orEmpty()
    }

    /** Hand the entries to the engine, on its suggestion thread as iOS sets its lexicon on the suggestion queue. */
    fun send(context: Context) {
        val entries = userDictionary(context) + contactNames(context)
        Engine.background.execute {
            Engine.call(org.json.JSONObject().put("op", "lexicon")
                .put("pairs", JSONArray().apply { entries.forEach { put(JSONArray().put(it.first).put(it.second)) } }))
        }
    }
}

/** The system spell checker's guesses for a typed word, the role UITextChecker plays on iOS.
 * One question at a time; a newer one drops the older answer. Callbacks on the main thread. */
class SystemSpellChecker(private val context: Context) {
    private var session: SpellCheckerSession? = null
    private var locale: Locale? = null
    private var waiting: ((List<String>) -> Unit)? = null

    private val listener = object : SpellCheckerSession.SpellCheckerSessionListener {
        override fun onGetSuggestions(results: Array<SuggestionsInfo>?) {}
        override fun onGetSentenceSuggestions(results: Array<SentenceSuggestionsInfo>?) {
            val answer = waiting ?: return
            waiting = null
            val words = ArrayList<String>()
            results?.forEach { sentence ->
                for (i in 0 until sentence.suggestionsCount) {
                    val info = sentence.getSuggestionsInfoAt(i)
                    // Only what the checker thinks is a typo is worth correcting; a real word's list is its variants.
                    if (info.suggestionsAttributes and SuggestionsInfo.RESULT_ATTR_LOOKS_LIKE_TYPO == 0) continue
                    // Gboard's checker also offers phrases (recieve → recipe vegan); the bar holds single words.
                    for (j in 0 until info.suggestionsCount) info.getSuggestionAt(j).takeIf { ' ' !in it }?.let { words += it }
                }
            }
            Engine.main.post { answer(words) }
        }
    }

    fun guesses(word: String, locale: Locale, then: (List<String>) -> Unit) {
        if (this.locale != locale) { close(); this.locale = locale }
        val checker = session ?: runCatching {
            context.getSystemService(TextServicesManager::class.java)?.newSpellCheckerSession(null, locale, listener, false)
        }.getOrNull()?.also { session = it } ?: return then(emptyList())
        waiting = then
        runCatching { checker.getSentenceSuggestions(arrayOf(TextInfo(word)), 5) }.onFailure { waiting = null; then(emptyList()) }
    }

    fun close() {
        session?.close()
        session = null
        waiting = null
    }
}
