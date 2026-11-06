package com.forcefidele.akkhara

import android.content.Context
import java.io.File
import java.io.OutputStream
import java.time.Instant

/** What iOS's Developer page offers, for finding problems: the corrections you let the keyboard record (TypingLog),
 * the typing path's timing (TimingLog), a trace of dictation, and a swipe log. All stay on the device in
 * filesDir/diagnostics (the engine writes the first two there too) until you export or delete them. None holds
 * more than it must: the dictation and swipe traces carry counts and times, never the words. */
object Diagnostics {
    const val TYPING = "typing-log.jsonl"
    const val TIMING = "timing-log.txt"
    const val DICTATION = "dictation-log.txt"
    const val SWIPE = "swipe-log.txt"
    /** Multi-finger swipes (SwipeLog): every finger's stroke, the words returned, the pick. Holds the swiped words. */
    const val SWIPE_FINGERS = "swipe-fingers.jsonl"
    private const val DICTATION_LIMIT = 200_000
    private const val SWIPE_LINES = 200

    private fun dir(context: Context) = File(context.filesDir, "diagnostics").apply { mkdirs() }
    fun file(context: Context, name: String) = File(dir(context), name)
    fun exists(context: Context, name: String) = file(context, name).length() > 0

    /** The corrections recorded so far: one JSON object per line. */
    fun recordedCorrections(context: Context) = file(context, TYPING).takeIf { it.exists() }?.useLines { it.count { l -> l.isNotBlank() } } ?: 0

    fun recordedSwipes(context: Context) = file(context, SWIPE_FINGERS).takeIf { it.exists() }?.useLines { it.count { l -> l.isNotBlank() } } ?: 0

    /** Newest first. */
    fun lines(context: Context, name: String): List<String> = file(context, name).takeIf { it.exists() }?.readLines()?.asReversed().orEmpty()

    fun export(context: Context, name: String, out: OutputStream) = file(context, name).takeIf { it.exists() }?.inputStream()?.use { it.copyTo(out) }

    fun clear(context: Context, name: String) { synchronized(this) { file(context, name).delete() } }

    /** "Record timing": the engine appends its timing lines while this is on. */
    fun applyTiming(context: Context) {
        if (Engine.isReady) Engine.call("timing", "on" to Settings.flag(context, Settings.RECORD_TIMING))
    }

    /** A line of the dictation trace: [side] is "keyboard" or "app". Counts and times only. */
    fun dictation(context: Context, side: String, message: String) = append(context, DICTATION, "${Instant.now()} $side $message", DICTATION_LIMIT)

    /** A swipe: how many points, how long the decode took, how many candidates. Never the word. */
    fun swipe(context: Context, message: String) = append(context, SWIPE, "${Instant.now()} $message", SWIPE_LINES * 100, SWIPE_LINES)

    private fun append(context: Context, name: String, line: String, maxBytes: Int, maxLines: Int = Int.MAX_VALUE) {
        runCatching {
            synchronized(this) {
                val log = file(context, name)
                log.appendText(line + "\n")
                if (log.length() > maxBytes) log.writeText(log.readLines().takeLast(maxOf(1, minOf(maxLines, 1_000))).joinToString("\n", postfix = "\n"))
                else if (maxLines != Int.MAX_VALUE) {
                    val all = log.readLines()
                    if (all.size > maxLines) log.writeText(all.takeLast(maxLines).joinToString("\n", postfix = "\n"))
                }
            }
        }
    }
}
