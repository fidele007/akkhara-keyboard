package com.forcefidele.akkhara

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/** The user's choices, kept in SharedPreferences and pushed to the engine (SharedStore.Settings). */
object Settings {
    const val AUTO_CORRECTION = "autoCorrection"
    const val WORD_LEARNING = "wordLearning"
    const val ROMAN_CORRECTION = "romanCorrection"
    const val KHMER_REPEAT = "khmerRepeat"
    const val AUTO_CAPS = "autoCapitalization"
    const val SUBSCRIPT_FLICKS = "subscriptFlicks"
    const val PERIOD_SHORTCUT = "periodShortcut"
    const val KHAN_SHORTCUT = "khanShortcut"
    const val SMART_PUNCTUATION = "smartPunctuation"
    const val SWIPE = "swipe"
    /** Backspace swipe removes a word per step instead of a character. */
    const val DRAG_DELETE_BY_WORD = "dragDeleteByWord"
    const val CLIPBOARD = "clipboardHistory"
    const val LAYOUT = "layout"
    const val LATIN_LAYOUT = "latinLayout"
    /** The enabled Latin languages, in the user's order, comma-separated ("en,fr"). */
    const val LATIN_LANGUAGES = "latinLanguages"
    const val FONT = "font"
    /** What judges a correctly spelled English word against its sentence: "neural" or "ngram". */
    const val REAL_WORD_MODEL = "realWordModel"
    const val LANGUAGE = "language"
    /** The app's own language: "km" or "en". */
    const val APP_LANGUAGE = "appLanguage"
    /** The clipboard panel's items, as the engine's ClipboardHistory JSON. */
    const val CLIPBOARD_ITEMS = "clipboardItems"
    /** The user's roman spellings for Khmer words, [{"khmer", "roman"}] (CustomMapping). */
    const val CUSTOM_MAPPINGS = "customMappings"
    /** The user's own Khmer layouts, as the engine's KhmerLayout JSON. */
    const val CUSTOM_LAYOUTS = "customLayouts"
    const val HOLD_DOTS = "holdDots"
    /** The mic on the keyboard. */
    const val DICTATION = "dictation"
    /** Offer names from the contacts; off until the user allows it. */
    const val CONTACT_NAMES = "contactNames"
    /** Send the phrases you correct after dictating to train the voice model; off until the user allows it. */
    const val DONATE_DICTATIONS = "donateDictations"
    /** Developer: record what you do with corrections (TypingLog) and the typing path's timing (TimingLog); off. */
    const val RECORD_CORRECTIONS = "recordCorrections"
    const val RECORD_TIMING = "recordTiming"

    val defaults = mapOf(
        AUTO_CORRECTION to true, WORD_LEARNING to true, ROMAN_CORRECTION to false, KHMER_REPEAT to true,
        AUTO_CAPS to true, SUBSCRIPT_FLICKS to true, PERIOD_SHORTCUT to true, KHAN_SHORTCUT to true,
        SMART_PUNCTUATION to true, SWIPE to false, DRAG_DELETE_BY_WORD to false, CLIPBOARD to false, HOLD_DOTS to true, DICTATION to true,
        CONTACT_NAMES to false, DONATE_DICTATIONS to false,
        RECORD_CORRECTIONS to false, RECORD_TIMING to false,
    )

    /** The Latin languages the engine knows, by code, with their own names. */
    val latinLanguageNames = linkedMapOf("en" to "English", "fr" to "Français")

    fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    fun flag(context: Context, key: String) = prefs(context).getBoolean(key, defaults[key] ?: false)
    /** The key colour the user picked, 0xRRGGBB; null keeps the wallpaper-derived one. */
    const val KEY_COLOR = "keyColor"
    fun keyColor(context: Context): Int? = prefs(context).takeIf { it.contains(KEY_COLOR) }?.getInt(KEY_COLOR, 0)

    /** The keyboard background colour the user picked, 0xRRGGBB; null keeps the wallpaper-derived one. */
    const val PLATE_COLOR = "plateColor"
    fun plateColor(context: Context): Int? = prefs(context).takeIf { it.contains(PLATE_COLOR) }?.getInt(PLATE_COLOR, 0)


    fun latinLanguages(context: Context): List<String> =
        prefs(context).getString(LATIN_LANGUAGES, "en")!!.split(",").filter { it.isNotEmpty() }

    fun json(context: Context): JSONObject {
        val prefs = prefs(context)
        return JSONObject()
            .put("latinLanguages", JSONArray(latinLanguages(context)))
            .put("autoCorrection", flag(context, AUTO_CORRECTION))
            .put("wordLearning", flag(context, WORD_LEARNING))
            .put("romanCorrection", flag(context, ROMAN_CORRECTION))
            .put("khmerRepeat", flag(context, KHMER_REPEAT))
            .put("layout", prefs.getString(LAYOUT, null) ?: "NiDA")
            .put("latinLayout", prefs.getString(LATIN_LAYOUT, null) ?: "qwerty")
            .put("realWordModel", prefs.getString(REAL_WORD_MODEL, null) ?: "neural")
            .put("customMappings", JSONArray(prefs.getString(CUSTOM_MAPPINGS, null) ?: "[]"))
            .put("customLayouts", JSONArray(prefs.getString(CUSTOM_LAYOUTS, null) ?: "[]"))
    }
}
