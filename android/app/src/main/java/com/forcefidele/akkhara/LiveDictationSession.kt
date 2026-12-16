package com.forcefidele.akkhara

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/** The phrase logic of live dictation, free of Android so it can be tested. Mirrors iOS's LiveDictationSession.
 * Each decode is the audio since the last finished phrase: while speaking, a revisable preview of the phrase
 * being spoken; at a pause, that phrase is decoded once more and kept, so later decodes stay short however long
 * you dictate. Silence is never decoded. All calls and callbacks on one thread (main). */
class PhraseSession(
    private val audio: (from: Int) -> FloatArray,
    private val analyze: (FloatArray) -> SpeechPauses.Found,
    private val decode: (FloatArray, (Transcript) -> Unit) -> Unit,
    private val onText: (String) -> Unit,
    /** Keep each phrase's audio and text (for donation), in the order joined. */
    private val keepPhrases: Boolean = false,
    /** The text of the finished phrases, each time one ends (just before [onText]). */
    private val onCommitted: (String) -> Unit = {},
) {
    private var committed = Transcript()
    private var preview = Transcript()
    private var consumed = 0       // recorder samples already in `committed`
    private var decodedSamples = 0 // samples of the current phrase `preview` covers
    private var analyzedAt = 0
    private var hearsSpeech = true
    private var decoding = false
    private var finish: ((Transcript) -> Unit)? = null
    private val kept = ArrayList<HeardPhrase>()
    private var tail: HeardPhrase? = null

    /** The phrases heard, once finished: those committed at pauses, then the last. Empty unless [keepPhrases]. */
    val phrases: List<HeardPhrase> get() = kept + listOfNotNull(tail)

    private fun joined(extra: Transcript) = committed + extra

    fun tick() {
        if (decoding || finish != null) return
        val phrase = audio(consumed)
        var commit = 0
        if (phrase.size - analyzedAt >= ANALYZE_STEP) {
            analyzedAt = phrase.size
            val found = analyze(phrase)
            hearsSpeech = found.speech
            found.cut?.let { if (it in MIN_PHRASE..phrase.size) commit = it }
        }
        if (commit == 0 && phrase.size >= CHUNK_LIMIT) commit = phrase.size   // ponytail: a cut with no pause can land mid-word
        if (commit == 0 && !(hearsSpeech && phrase.size - decodedSamples >= PREVIEW_STEP && phrase.size >= PREVIEW_STEP)) return
        val piece = if (commit > 0) phrase.copyOf(commit) else phrase
        decoding = true
        decode(piece) { text ->
            decoding = false
            if (commit > 0) {
                if (keepPhrases && text.text.isNotEmpty()) kept += HeardPhrase(piece, text.text)
                committed = joined(text)
                preview = Transcript()
                consumed += commit
                decodedSamples = 0
                analyzedAt = 0
                onCommitted(committed.text)
            } else {
                preview = text
                decodedSamples = piece.size
            }
            onText(joined(preview).text)
            finish?.let { conclude(it) }
        }
    }

    /** The recording has stopped: decode what the last preview missed and report everything. */
    fun finish(then: (Transcript) -> Unit) {
        finish = then
        if (!decoding) conclude(then)
    }

    private fun conclude(then: (Transcript) -> Unit) {
        finish = null
        val phrase = audio(consumed)
        val fresh = phrase.size - decodedSamples
        if (fresh < 3_200 || phrase.size < MINIMUM || !analyze(phrase).speech) {
            if (keepPhrases && preview.text.isNotEmpty()) tail = HeardPhrase(phrase, preview.text)
            return then(joined(preview))
        }
        decode(phrase) {
            if (keepPhrases && it.text.isNotEmpty()) tail = HeardPhrase(phrase, it.text)
            then(joined(it))
        }
    }

    private companion object {
        const val PREVIEW_STEP = 16_000   // 1 s of new audio per preview
        const val ANALYZE_STEP = 8_000
        const val CHUNK_LIMIT = 400_000   // 25 s
        const val MINIMUM = 8_000
        const val MIN_PHRASE = 24_000
    }
}

/** One recording, with a revisable preview and an authoritative final decode.
 * Cancelling discards late callbacks; finishing waits for the complete audio. */
class LiveDictationSession(
    private val context: Context,
    private val onText: (String) -> Unit,
    private val onLevel: (Float) -> Unit,
    private val onError: (String) -> Unit,
    private val keepPhrases: Boolean = false,
    /** Who is dictating, for the dictation trace: "app" or "keyboard". */
    private val source: String = "app",
    private val onCommitted: (String) -> Unit = {},
) {
    private val handler = Handler(Looper.getMainLooper())
    private var recorder: Dictation.Recorder? = null
    private var core: PhraseSession? = null
    private var cancelled = false
    private var began = 0L
    private val tick = object : Runnable {
        override fun run() {
            core?.tick()
            handler.postDelayed(this, 500)
        }
    }

    fun start(): Boolean {
        val input = Dictation.Recorder(context, onLevel)
        if (!input.start()) return false.also { Diagnostics.dictation(context, source, "microphone failed to start") }
        Diagnostics.dictation(context, source, "listening (donation ${if (keepPhrases) "on" else "off"})")
        began = SystemClock.uptimeMillis()
        Dictation.preload(context)
        recorder = input
        core = PhraseSession(input::snapshot, SpeechPauses::analyze,
            { audio, done ->
                val started = SystemClock.uptimeMillis()
                Dictation.transcribe(context, audio, { error ->
                    Diagnostics.dictation(context, source, "decode failed: $error")
                    onError(error)
                }) { heard ->
                    Diagnostics.dictation(context, source, "decoded ${audio.size / 16_000.0} s in ${SystemClock.uptimeMillis() - started} ms: ${heard.text.length} characters, ${heard.unsure.size} unsure")
                    done(heard)
                }
            },
            { if (!cancelled) onText(it) }, keepPhrases, { if (!cancelled) onCommitted(it) })
        handler.postDelayed(tick, 500)
        return true
    }

    fun finish(then: (Transcript) -> Unit) {
        val input = recorder ?: return
        handler.removeCallbacks(tick)
        val samples = input.stop()
        recorder = null
        Diagnostics.dictation(context, source, "finished: ${samples.size / 16_000.0} s recorded")
        core?.finish {
            Diagnostics.dictation(context, source, "result: ${it.text.length} characters, ${it.unsure.size} unsure, ${SystemClock.uptimeMillis() - began} ms in all")
            if (!cancelled) then(it)
        }
    }

    /** The phrases of the finished recording, when kept. */
    fun heardPhrases(): List<HeardPhrase> = core?.phrases.orEmpty()

    fun cancel() {
        if (!cancelled && recorder != null) Diagnostics.dictation(context, source, "cancelled")
        cancelled = true
        handler.removeCallbacks(tick)
        recorder?.stop()
        recorder = null
    }
}
