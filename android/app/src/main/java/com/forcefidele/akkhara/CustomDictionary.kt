package com.forcefidele.akkhara

import org.json.JSONArray
import org.json.JSONObject

/** The user's roman spellings of Khmer words, in the JSON iOS exports too (CustomMappingsView): [{"khmer", "roman"}]. */
object CustomDictionary {
    data class Mapping(val khmer: String, val roman: String)

    /** Khmer block characters only, with ?, ! and the zero-width space. */
    fun isKhmer(text: String) = text.isNotEmpty() && text.all { it in '\u1780'..'\u17FF' || it == '?' || it == '!' || it == '\u200B' }
    fun isRoman(text: String) = text.isNotEmpty() && text.all { it in 'a'..'z' || it in 'A'..'Z' }

    fun parse(json: String): List<Mapping> = JSONArray(json).let { list ->
        List(list.length()) { i -> list.getJSONObject(i).let { Mapping(it.getString("khmer"), it.getString("roman")) } }
    }

    fun json(list: List<Mapping>) = JSONArray(list.map { JSONObject().put("khmer", it.khmer).put("roman", it.roman) })

    /** `existing` with the valid, new pairs of an exported file after it. Throws when it isn't one. */
    fun merged(existing: List<Mapping>, file: String): List<Mapping> =
        (existing + parse(file).map { it.copy(roman = it.roman.lowercase()) }.filter { isKhmer(it.khmer) && isRoman(it.roman) }).distinct()
}
