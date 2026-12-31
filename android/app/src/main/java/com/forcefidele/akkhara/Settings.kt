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
    /** Swipe typing's trail in changing colours instead of one. */
    const val COLOURFUL_TRAIL = "colourfulTrail"
    /** A space after each swiped Latin word. */
    const val SWIPE_AUTOSPACE = "swipeAutospace"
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
    /** What dictation listens for: "km", "en" or "fr" (Dictation.language). */
    const val DICTATION_LANGUAGE = "dictationLanguage"
    /** The clipboard panel's items, as the engine's ClipboardHistory JSON. */
    const val CLIPBOARD_ITEMS = "clipboardItems"
    /** The user's roman spellings for Khmer words, [{"khmer", "roman"}] (CustomMapping). */
    const val CUSTOM_MAPPINGS = "customMappings"
    /** The user's own Khmer layouts, as the engine's KhmerLayout JSON. */
    const val CUSTOM_LAYOUTS = "customLayouts"
    const val HOLD_DOTS = "holdDots"
    /** The keys vibrate / click as they are pressed. */
    const val KEY_VIBRATION = "keyVibration"
    const val KEY_SOUND = "keySound"
    const val SPLIT_KEYBOARD = "splitKeyboard"
    /** The mic on the keyboard. */
    const val DICTATION = "dictation"
    /** Offer names from the contacts; off until the user allows it. */
    const val SYSTEM_SPELLING = "systemSpelling"
    const val CONTACT_NAMES = "contactNames"
    /** Send the phrases you correct after dictating to train the voice model; off until the user allows it. */
    const val DONATE_DICTATIONS = "donateDictations"
    /** Review dictated text for possible typos before inserting it; off, it goes straight in. */
    const val DICTATION_TYPO_CORRECTION = "dictationTypoCorrection"
    const val EXPERIMENTAL_DICTATION_SUGGESTIONS = "experimentalDictationSuggestions"
    /** Developer: record what you do with corrections (TypingLog) and the typing path's timing (TimingLog); off. */
    const val RECORD_CORRECTIONS = "recordCorrections"
    const val RECORD_TIMING = "recordTiming"
    /** Developer: record each multi-finger swipe, every finger's path and timing, for tuning (SwipeLog); off. */
    const val RECORD_SWIPES = "recordSwipes"
    /** Developer: decode swipes with the Nintype-style engine (every touch on one timeline); off, the Current decoder. */
    const val NINTYPE_SWIPES = "nintypeSwipes"
    /** With the Nintype-style engine: any touch that is not Nintype's simple tap is a stroke (KeyboardView.nintypeTouches). */
    const val NINTYPE_TOUCHES = "nintypeTouches"

    val defaults = mapOf(
        AUTO_CORRECTION to true, WORD_LEARNING to true, ROMAN_CORRECTION to true, KHMER_REPEAT to true,
        AUTO_CAPS to true, SUBSCRIPT_FLICKS to true, PERIOD_SHORTCUT to true, KHAN_SHORTCUT to true,
        SMART_PUNCTUATION to true, SWIPE to false, COLOURFUL_TRAIL to false, SWIPE_AUTOSPACE to true, DRAG_DELETE_BY_WORD to false, CLIPBOARD to false, HOLD_DOTS to true, KEY_VIBRATION to true, KEY_SOUND to false, DICTATION to true,
        SYSTEM_SPELLING to false, CONTACT_NAMES to false, DONATE_DICTATIONS to false, DICTATION_TYPO_CORRECTION to false, EXPERIMENTAL_DICTATION_SUGGESTIONS to false,
        RECORD_CORRECTIONS to false, RECORD_TIMING to false, RECORD_SWIPES to false, NINTYPE_SWIPES to false, NINTYPE_TOUCHES to false,
    )

    /** The settings a backup keeps. Of the clipboard only the pinned snippets, as on iOS: the rest is
     *  whatever was copied lately, passwords included. */
    fun backup(context: Context): JSONObject = JSONObject(prefs(context).all).apply {
        val items = JSONArray(optString(CLIPBOARD_ITEMS, "[]"))
        put(CLIPBOARD_ITEMS, JSONArray(List(items.length(), items::getJSONObject).filter { it.optBoolean("pinned") }).toString())
    }

    /** The Latin languages the engine knows, by code, with their own names. */
    val latinLanguageNames = linkedMapOf("en" to "English", "fr" to "Français")

    fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    /** The key colour the user picked, 0xRRGGBB; null keeps the wallpaper-derived one. */
    const val THEME_KEY_COLOR = "themeKeyColor"
    fun themeKeyColor(context: Context): Int? = prefs(context).takeIf { it.contains(THEME_KEY_COLOR) }?.getInt(THEME_KEY_COLOR, 0)

    /** The keyboard background colour the user picked, 0xRRGGBB; null keeps the wallpaper-derived one. */
    const val PLATE_COLOR = "plateColor"
    fun plateColor(context: Context): Int? = prefs(context).takeIf { it.contains(PLATE_COLOR) }?.getInt(PLATE_COLOR, 0)

    /** The photo behind the keys: a JPEG in app files, with its average colour (0xRRGGBB, also the "has a photo" flag). */
    const val PHOTO_COLOR = "photoColor"
    const val PHOTO_STAMP = "photoStamp"
    /** A second background colour (0xRRGGBB): the plate colour fades into it from top to bottom. */
    const val PLATE_COLOR_2 = "plateColor2"
    fun plateColor2(context: Context): Int? = prefs(context).takeIf { it.contains(PLATE_COLOR_2) }?.getInt(PLATE_COLOR_2, 0)
    /** How the keys are drawn: filled, letting the background through, or outlined. */
    const val KEY_STYLE = "keyStyle"
    const val STYLE_SOLID = 0
    const val STYLE_TRANSLUCENT = 1
    const val STYLE_OUTLINE = 2
    fun keyStyle(context: Context) = prefs(context).getInt(KEY_STYLE, STYLE_SOLID)
    fun photoColor(context: Context): Int? = prefs(context).takeIf { it.contains(PHOTO_COLOR) }?.getInt(PHOTO_COLOR, 0)
    fun photoFile(context: Context) = java.io.File(context.filesDir, "keyboard-background.jpg")

    /** What decides how the colours and the photo look; a change rebuilds the keyboard views. */
    fun looks(context: Context): List<Int?> = listOf(
        themeKeyColor(context), plateColor(context), plateColor2(context), photoColor(context),
        prefs(context).getInt(PHOTO_STAMP, 0), keyStyle(context),
    )

    /** Keep `bitmap` (or none) behind the keys: shrunk to keyboard size and saved, with its average colour. */
    fun setPhoto(context: Context, bitmap: android.graphics.Bitmap?) {
        val edit = prefs(context).edit()
        val file = photoFile(context)
        if (bitmap == null) {
            file.delete(); edit.remove(PHOTO_COLOR)
        } else {
            val scale = minOf(1f, 1200f / maxOf(bitmap.width, bitmap.height))
            val small = android.graphics.Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).toInt().coerceAtLeast(1), (bitmap.height * scale).toInt().coerceAtLeast(1), true)
            file.outputStream().use { small.compress(android.graphics.Bitmap.CompressFormat.JPEG, 80, it) }
            val average = android.graphics.Bitmap.createScaledBitmap(small, 1, 1, true).getPixel(0, 0) and 0xFFFFFF
            edit.putInt(PHOTO_COLOR, average).putInt(PHOTO_STAMP, System.currentTimeMillis().toInt())
        }
        edit.apply()
    }

    fun flag(context: Context, key: String) = prefs(context).getBoolean(key, defaults[key] ?: false)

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
            .put("experimentalDictationSuggestions", flag(context, EXPERIMENTAL_DICTATION_SUGGESTIONS))
            .put("customMappings", JSONArray(prefs.getString(CUSTOM_MAPPINGS, null) ?: "[]"))
            .put("customLayouts", JSONArray(prefs.getString(CUSTOM_LAYOUTS, null) ?: "[]"))
    }
}
