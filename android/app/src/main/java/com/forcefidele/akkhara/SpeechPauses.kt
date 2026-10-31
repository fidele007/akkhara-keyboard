package com.forcefidele.akkhara

import kotlin.math.sqrt

/** Where speech stops, from loudness alone. iOS asks Silero for this; Android has no such model bundled.
 * ponytail: a steady loud background reads as speech, so a phrase is never cut there; swap in Silero over ONNX Runtime if that bites. */
object SpeechPauses {
    /** [speech]: the audio holds a voice. [cut]: sample to end a finished phrase at, if a pause followed one. */
    data class Found(val speech: Boolean, val cut: Int?)

    private const val FRAME = 320            // 20 ms at 16 kHz
    private const val MIN_VOICE_FRAMES = 3   // 60 ms: shorter blips are clicks
    private const val PAUSE = 9_600          // 0.6 s of silence ends a phrase
    private const val MARGIN = 4_800         // cut 0.3 s into that silence

    fun analyze(samples: FloatArray): Found {
        val frames = samples.size / FRAME
        if (frames < MIN_VOICE_FRAMES) return Found(false, null)
        val rms = FloatArray(frames) { f ->
            var sum = 0f
            for (i in f * FRAME until (f + 1) * FRAME) sum += samples[i] * samples[i]
            sqrt(sum / FRAME)
        }
        val floor = rms.sortedArray()[frames / 10]
        val threshold = (floor * 4).coerceIn(0.01f, 0.03f)
        val runs = ArrayList<IntArray>()   // voiced stretches as [first, end) frames
        var start = -1
        for (f in 0..frames) {
            val voiced = f < frames && rms[f] > threshold
            if (voiced && start < 0) start = f
            if (!voiced && start >= 0) { if (f - start >= MIN_VOICE_FRAMES) runs += intArrayOf(start, f); start = -1 }
        }
        var cut: Int? = null
        for ((i, run) in runs.withIndex()) {
            val end = run[1] * FRAME
            val next = if (i + 1 < runs.size) runs[i + 1][0] * FRAME else samples.size
            if (next - end >= PAUSE) cut = minOf(end + MARGIN, next)
        }
        val speech = runs.isNotEmpty()
        return Found(speech, cut)
    }
}
