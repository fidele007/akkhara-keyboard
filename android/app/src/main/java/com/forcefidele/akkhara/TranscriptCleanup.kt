package com.forcefidele.akkhara

// Match iOS TranscriptCleanup. Keep "hmm", "mm-hmm", ordinary words like
// "laughter", and emphatic repeats like "very very".
private val distractions = run {
    val cue = """(?:laughter|laughs?|laughing|chuckles?|background noise|noise|music|applause|rires?|bruit|សំណើច|សើច|សំឡេងរំខាន)"""
    val sound = """(?:u+h+|u+m+|e+u+h+|hm{3,}(?![?])|(?:ha){2,}|(?:hé){2,}|អឺ+|(?:ហា){2,})"""
    val stumble = listOf("i", "the", "a", "we", "je", "le", "la")
        .joinToString("|") { """$it(?=\s+$it(?=[\s,.!?។]|$))""" }
    val item = """(?:\[\s*$cue\s*\]|\(\s*$cue\s*\)|$sound|$stumble)(?=[\s,.!?…។]|$)"""
    Regex("""(?:^|,?\s+)$item(?:[,.?!…។]*\s+$item)*""", RegexOption.IGNORE_CASE)
}

/** Clean one decode before joining phrases. Acoustic alternatives cover the whole original phrase. */
internal fun Transcript.cleaned(audio: FloatArray? = null): Transcript {
    val basic = removingSounds()
    // Match DictationTiming.power: sum of squares per 20 ms of 16 kHz audio.
    val power = if (audio == null || basic.emissionMs.isEmpty()) emptyList() else {
        (audio.indices step 320).map { start ->
            var energy = 0f
            for (i in start until minOf(start + 320, audio.size)) energy += audio[i] * audio[i]
            energy
        }
    }
    val cuts = Engine.khmerCuts(basic.text, basic.emissionMs, power)
    // Timing is local to this decode. Never carry it into review or the next phrase.
    return (if (basic.emissionMs.isEmpty()) basic else basic.copy(emissionMs = emptyList())).removing(cuts)
}

internal fun Transcript.removingSounds(): Transcript = removing(
    distractions.findAll(text).map { match ->
        val start = match.range.first
        var end = match.range.last + 1
        val separators = if (start == 0) " ,.!?…។\t\r\n" else ","
        while (end < text.length && text[end] in separators) end++
        start until end
    }.toList()
)

internal fun Transcript.removing(cuts: List<IntRange>): Transcript {
    if (cuts.isEmpty()) return this
    val output = StringBuilder(text)
    var spots = unsure
    val times = emissionMs.takeIf { it.size == text.length }?.toMutableList()
    // Delete backwards to keep the original UTF-16 offsets valid.
    for (cut in cuts.asReversed()) {
        val start = cut.first
        val end = cut.last + 1
        output.delete(start, end)
        times?.subList(start, end)?.clear()
        spots = spots.mapNotNull {
            when {
                it.location + it.length <= start -> it
                it.location >= end -> it.copy(location = it.location - (end - start))
                else -> null
            }
        }
    }
    return Transcript(output.toString(), spots, emissionMs = times.orEmpty())
}
