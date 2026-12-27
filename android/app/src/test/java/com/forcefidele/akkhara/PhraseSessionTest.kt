package com.forcefidele.akkhara

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.sin

class PhraseSessionTest {
    @Test fun cleanTranscription() {
        assertEquals("I think we should go tomorrow.", Transcript("Umm, I think, haha, we should go tomorrow.").removingSounds().text)
        assertEquals("", Transcript("Hmmm... [laughter] (background noise)").removingSounds().text)
        assertEquals("Hmm, mm-hmm. Hmmm? Very very good. I love laughter.", Transcript("Hmm, mm-hmm. Hmmm? Very very good. I love laughter.").removingSounds().text)
        assertEquals("je pense que oui.", Transcript("Euh, je je pense (rires) que oui.").removingSounds().text)
        assertEquals("I saw the hummingbird.", Transcript("I I saw the the hummingbird, uh.").removingSounds().text)
        assertEquals("Umberto laughed at the noise.", Transcript("Umberto laughed at the noise.").removingSounds().text)

        val raw = Transcript("🙂 អឺ ទៅ", listOf(Transcript.Spot(3, 2), Transcript.Spot(6, 2)))
        assertEquals(Transcript("🙂 ទៅ", listOf(Transcript.Spot(3, 2))), raw.removingSounds())
    }

    private fun tone(seconds: Double) = FloatArray((seconds * 16_000).toInt()) { 0.2f * sin(it * 0.3f) }
    private fun quiet(seconds: Double) = FloatArray((seconds * 16_000).toInt())

    @Test fun findsAPauseAndNoSpeechInSilence() {
        val found = SpeechPauses.analyze(tone(2.0) + quiet(1.5) + tone(2.0))
        assertTrue(found.speech)
        assertTrue("cut ${found.cut}", found.cut!! in 32_000..56_000)
        assertFalse(SpeechPauses.analyze(quiet(3.0)).speech)
        assertNull(SpeechPauses.analyze(tone(3.0)).cut)
    }

    /** A recording that grows as the test "speaks", decoded by a fake that reports how much audio it got. */
    private class Rig {
        var recording = FloatArray(0)
        val decoded = mutableListOf<Int>()
        val shown = mutableListOf<String>()
        val committed = mutableListOf<String>()
        val session = PhraseSession({ from -> recording.copyOfRange(minOf(from, recording.size), recording.size) },
            SpeechPauses::analyze, { audio, done -> decoded += audio.size; done(Transcript("p${decoded.size}")) }, { shown += it }, keepPhrases = true, onCommitted = { committed += it })
        fun hear(audio: FloatArray) { recording += audio; session.tick() }
    }

    @Test fun commitsAtAPauseSoLaterDecodesCoverOnlyTheNewPhrase() {
        val rig = Rig()
        rig.hear(tone(2.0))                 // preview of phrase one
        rig.hear(quiet(1.5))                // pause: phrase one decoded again and kept
        val kept = rig.decoded.last()
        assertTrue("phrase decoded as ${rig.decoded}", kept in 32_000..56_000)
        assertEquals("p2", rig.shown.last())
        rig.hear(tone(2.0))                 // preview covers the new phrase only
        assertTrue(rig.decoded.last() < 56_000)
        assertEquals("p2 p3", rig.shown.last())
        var result = ""
        rig.session.finish { result = it.text }
        assertEquals("p2 p3", result)       // nothing new since the last preview: no extra decode
    }

    @Test fun reportsOnlyFinishedPhrasesAsCommitted() {
        val rig = Rig()
        rig.hear(tone(2.0))
        assertTrue(rig.committed.isEmpty())  // a preview is not final
        rig.hear(quiet(1.5))
        assertEquals(listOf("p2"), rig.committed)
    }

    @Test fun silenceIsNeverDecoded() {
        val rig = Rig()
        rig.hear(quiet(3.0))
        rig.hear(quiet(3.0))
        var result: String? = null
        rig.session.finish { result = it.text }
        assertTrue(rig.decoded.isEmpty())
        assertEquals("", result)
    }

    @Test fun finishDecodesAudioTheLastPreviewMissed() {
        val rig = Rig()
        rig.hear(tone(2.0))
        rig.recording += tone(1.0)          // spoken after the last tick
        var result = ""
        rig.session.finish { result = it.text }
        assertEquals("p2", result)
        assertEquals(48_000, rig.decoded.last())
    }

    @Test fun transcriptMarksUnsureCharactersAndShiftsWhenJoined() {
        val first = Dictation.transcript(listOf("ក" to 0.9f, " " to 1f, " " to 1f, "ខ" to 0.2f, " " to 1f))
        assertEquals("ក ខ", first.text)
        assertEquals(listOf(Transcript.Spot(2, 1)), first.unsure)
        val both = first + Dictation.transcript(listOf("គ" to 0.1f))
        assertEquals("ក ខ គ", both.text)
        assertEquals(listOf(Transcript.Spot(2, 1), Transcript.Spot(4, 1)), both.unsure)
    }

    @Test fun keepsEachPhrasesAudioAndTextInOrder() {
        val rig = Rig()
        rig.hear(tone(2.0)); rig.hear(quiet(1.5)); rig.hear(tone(2.0))
        rig.session.finish { }
        val phrases = rig.session.phrases
        assertEquals(listOf("p2", "p3"), phrases.map { it.text })
        assertTrue("first phrase is the committed one: ${phrases[0].audio.size}", phrases[0].audio.size in 32_000..56_000)
        assertTrue(phrases[1].audio.size > 16_000)
    }

    @Test fun editedFindsAFixedPhraseAndIgnoresARewrittenOne() {
        val heard = listOf("តើបងនៅទំនេរទេ", "ខ្ញុំចង់សួរបងរឹងមួយ")
        val fixed = DictationDonation.edited(heard, "តើបងនៅទំនេរទេ ខ្ញុំចង់សួរបងរឿងមួយ")
        assertEquals("តើបងនៅទំនេរទេ", fixed[0])          // unchanged
        assertEquals("ខ្ញុំចង់សួរបងរឿងមួយ", fixed[1])      // one sign fixed
        assertNull(DictationDonation.edited(listOf("ខ្ញុំចង់សួរបងរឹងមួយ"), "សូមអរគុណច្រើនណាស់")[0])   // a change of mind
        assertEquals(44 + 6, DictationDonation.wav(FloatArray(3)).size)
    }
}
