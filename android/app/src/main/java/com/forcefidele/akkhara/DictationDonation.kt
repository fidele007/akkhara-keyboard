package com.forcefidele.akkhara

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.net.URL
import java.net.URLEncoder
import java.util.UUID

/** A phrase of a dictation: the audio it was decoded from (16 kHz mono) and the text the model gave. */
class HeardPhrase(val audio: FloatArray, val text: String)

/** Legacy cleanup. Only tests can supply an in-memory transport and a fake key.
 * Never load credentials from resources or make an upload request. */
object DictationDonation {
    private const val SPEAKER = "donationSpeaker"
    private const val CONSENT = "akkhara-app-1"
    private const val endpoint = "https://example.invalid/"
    internal var transport: (URL, String, String, ByteArray) -> Int = { _, _, _, _ -> 403 }
    internal var keyOverride: String? = null
    private val sending = Any()

    fun retire(context: Context) {
        Settings.prefs(context).edit().remove(Settings.DONATE_DICTATIONS).apply()
        File(context.noBackupFilesDir, "donations").deleteRecursively()
    }

    fun deletionCode(context: Context) = Settings.prefs(context).getString(SPEAKER, null)?.take(8)
    fun isAvailable(@Suppress("UNUSED_PARAMETER") context: Context) = !keyOverride.isNullOrEmpty()
    fun isOn(context: Context) = isAvailable(context) && Settings.flag(context, Settings.DONATE_DICTATIONS)

    /** The random id the clips go under; its start is the code to ask for their deletion. */
    fun speaker(context: Context): String {
        val prefs = Settings.prefs(context)
        return prefs.getString(SPEAKER, null) ?: UUID.randomUUID().toString().also { prefs.edit().putString(SPEAKER, it).apply() }
    }

    private fun folder(context: Context) = File(context.noBackupFilesDir, "donations").apply { mkdirs() }

    /** After the review: queue each phrase that came out changed (the fixes, up to a third of its characters)
     * with its corrected text, and send what's queued. [inserted] is the review's text as inserted. */
    fun donate(context: Context, phrases: List<HeardPhrase>, inserted: String) {
        if (!isOn(context) || phrases.isEmpty()) return
        val corrected = edited(phrases.map { it.text }, inserted)
        val id = UUID.randomUUID().toString().lowercase()
        var queued = 0
        for ((n, phrase) in phrases.withIndex()) {
            val said = corrected[n]?.trim().orEmpty()
            if (said.isEmpty() || said == phrase.text) continue
            val clip = File(folder(context), "$id-$n.wav")
            clip.writeBytes(wav(phrase.audio))
            File(folder(context), "$id-$n.txt").writeText(said)
            queued++
        }
        Diagnostics.dictation(context, "keyboard", "donating $queued of ${phrases.size} phrases (confirmed review text)")
        send(context)
    }

    /** Uploads the queued clips, off the main thread. A clip is dropped once sent or refused for good (4xx),
     * or when donation has been turned off. ponytail: no retry timer; what fails goes next time the keyboard opens. */
    fun send(context: Context) {
        val app = context.applicationContext
        Thread {
            synchronized(sending) {
                val key = keyOverride ?: return@Thread
                for (clip in folder(app).listFiles { f -> f.extension == "wav" }.orEmpty()) {
                    val label = File(clip.parentFile, clip.nameWithoutExtension + ".txt")
                    if (!isOn(app)) { clip.delete(); label.delete(); continue }
                    if (!label.exists()) { if (System.currentTimeMillis() - clip.lastModified() > 86_400_000) clip.delete(); continue }
                    val audio = clip.readBytes()
                    val meta = JSONObject().put("speaker", speaker(app)).put("id", clip.nameWithoutExtension).put("text", label.readText())
                        .put("dur", (audio.size - 44) / 32_000.0).put("consent", CONSENT).toString()
                    val status = runCatching { transport(URL(endpoint), key, URLEncoder.encode(meta, "UTF-8").replace("+", "%20"), audio) }.getOrDefault(0)
                    Diagnostics.dictation(app, "app", "donated ${clip.name}: HTTP $status")
                    // Sent, or refused for good: either way not tried again.
                    if (status in 200..499) { clip.delete(); label.delete() }
                }
            }
        }.start()
    }

    /** What became of each phrase in [context]: its text there, unchanged or fixed in up to a third of its
     * characters, or null when it's gone or reworded beyond that (a change of mind, not a correction of what
     * was heard). As iOS's DictationLink.edited, over code points. */
    fun edited(phrases: List<String>, context: String): List<String?> {
        val text = context.codePoints().toArray()
        return phrases.map { phrase ->
            val pattern = phrase.codePoints().toArray()
            if (pattern.isEmpty() || text.isEmpty()) return@map null
            // Approximate substring match: cost[j] is the edit distance from the phrase so far to the best span
            // of the context ending at j, which starts at start[j].
            val cost = IntArray(text.size + 1)
            val start = IntArray(text.size + 1) { it }
            for (p in pattern) {
                var diagCost = cost[0]
                var diagStart = start[0]
                cost[0] += 1
                for (j in 1..text.size) {
                    var bestCost = diagCost + if (text[j - 1] == p) 0 else 1
                    var bestStart = diagStart
                    diagCost = cost[j]; diagStart = start[j]
                    if (cost[j] + 1 < bestCost) { bestCost = cost[j] + 1; bestStart = start[j] }
                    if (cost[j - 1] + 1 < bestCost) { bestCost = cost[j - 1] + 1; bestStart = start[j - 1] }
                    cost[j] = bestCost; start[j] = bestStart
                }
            }
            var end = cost.indices.minByOrNull { cost[it] }!!
            var from = start[end]
            var edits = cost[end]
            // A word typed on at either end (a name completed) still belongs to the phrase, which runs between
            // spaces or punctuation: the cheapest match stops short of it.
            fun gap(c: Int) = Character.isWhitespace(c) || when (Character.getType(c)) {
                Character.CONNECTOR_PUNCTUATION.toInt(), Character.DASH_PUNCTUATION.toInt(), Character.START_PUNCTUATION.toInt(),
                Character.END_PUNCTUATION.toInt(), Character.INITIAL_QUOTE_PUNCTUATION.toInt(), Character.FINAL_QUOTE_PUNCTUATION.toInt(),
                Character.OTHER_PUNCTUATION.toInt() -> true
                else -> false
            }
            while (end < text.size && !gap(text[end])) { end++; edits++ }
            while (from > 0 && !gap(text[from - 1])) { from--; edits++ }
            if (edits > pattern.size / 3) null else String(text, from, end - from)
        }
    }

    /** 16 kHz mono 16-bit WAV. */
    fun wav(samples: FloatArray): ByteArray {
        val bytes = samples.size * 2
        val out = java.nio.ByteBuffer.allocate(44 + bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        out.put("RIFF".toByteArray()).putInt(36 + bytes).put("WAVEfmt ".toByteArray()).putInt(16).putShort(1).putShort(1)
            .putInt(16_000).putInt(32_000).putShort(2).putShort(16).put("data".toByteArray()).putInt(bytes)
        for (s in samples) out.putShort((s.coerceIn(-1f, 1f) * 32_767).toInt().toShort())
        return out.array()
    }
}
