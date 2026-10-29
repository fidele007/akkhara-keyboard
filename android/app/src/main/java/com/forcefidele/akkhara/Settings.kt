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
    const val LAYOUT = "layout"
    const val LANGUAGE = "language"

    val defaults = mapOf(
        AUTO_CORRECTION to true, WORD_LEARNING to true, ROMAN_CORRECTION to false, KHMER_REPEAT to true,
        AUTO_CAPS to true, SUBSCRIPT_FLICKS to true,
    )

    fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    fun flag(context: Context, key: String) = prefs(context).getBoolean(key, defaults[key] ?: false)

    fun json(context: Context): JSONObject {
        val prefs = prefs(context)
        return JSONObject()
            .put("latinLanguages", JSONArray(listOf("en")))
            .put("autoCorrection", flag(context, AUTO_CORRECTION))
            .put("wordLearning", flag(context, WORD_LEARNING))
            .put("romanCorrection", flag(context, ROMAN_CORRECTION))
            .put("khmerRepeat", flag(context, KHMER_REPEAT))
            .put("layout", prefs.getString(LAYOUT, null) ?: "NiDA")
            .put("customMappings", JSONArray())
    }
}
