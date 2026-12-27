package com.forcefidele.akkhara

import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class KhmerCleanupTest {
    @Test fun cleanUsingBundledDictionaryAndNativeModel() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val ready = CountDownLatch(1)
        inst.runOnMainSync { Engine.start(inst.targetContext) { ready.countDown() } }
        assertTrue(ready.await(30, TimeUnit.SECONDS))
        assertEquals("ខ្ញុំចង់ទៅផ្សារថ្ងៃនេះ", Transcript("អឺខ្ញុំចង់ទៅផ្សារថ្ងៃនេះ").cleaned().text)
        assertEquals("ខ្ញុំចង់ទៅ", Transcript("ខ្ញុំអឺចង់ទៅ").cleaned().text)
        assertEquals("ខ្ញុំចង់ទៅ", Transcript("អឺមខ្ញុំចង់ទៅ").cleaned().text)
        assertEquals("មនុស្ស", Transcript("អឺមនុស្ស").cleaned().text)
        assertEquals("ខ្ញុំចង់ទៅ", Transcript("ហាហាខ្ញុំចង់ទៅ").cleaned().text)
        assertEquals("ខ្ញុំចង់ទៅ", Transcript("ខ្ញុំខ្ញុំចង់ទៅ").cleaned().text)
        assertEquals("ខ្ញុំ ទៅ។", Transcript("អឺ ខ្ញុំ ខ្ញុំ ហាហា ទៅ។").cleaned().text)
        for ((text, clean) in listOf(
            "វា វា វាដូច" to "វាដូច",
            "វាមានអារម្មណ៍ថាវា វា ខូច" to "វាមានអារម្មណ៍ថាវា ខូច",
            "ហ្នឹងក៏ខ្ញុំខ្ញុំអត់សូវមានគំនិត" to "ហ្នឹងក៏ខ្ញុំអត់សូវមានគំនិត",
            "ហើយគាត់គាត់ធ្លាប់សួរ" to "ហើយគាត់ធ្លាប់សួរ",
        )) {
            assertEquals(clean, Transcript(text).cleaned().text)
        }
        for (text in listOf(
            "បើខ្ញុំខ្ញុំធ្វើបានប្រាំបី",
            "គាត់ឲ្យយើងជួយបង្រៀនគាត់គាត់ជួយបង្រៀន",
            "អរគុណដល់ម៉ាក់ខ្ញុំ ខ្ញុំអរគុណម៉ាក់",
            "ចំពោះវាវាអត់ដឹងទេ",
            "យើង respect គេ គេចូលចិត្តយើង",
            "គេគេចម៉ោង",
            "ខ្ញុំទៅអឺរ៉ុប",
            "អឺនធឺណិត",
            "ហាហាការ",
            "លោកអ៊ឹម",
            "សម្រាប់ខ្ញុំ ខ្ញុំចង់ទៅ",
            "សូមផ្ញើទីតាំងមកខ្ញុំខ្ញុំនឹងជិះម៉ូតូទៅ",
            "បាទចាសអូអាល្អណាស់ណាស់",
        )) {
            assertEquals(text, Transcript(text).cleaned().text)
        }
        val pieces = listOf("", "ខ្ញុំ", " ")
        val frames = listOf(2, 1, 2, 0, 2, 1, 2).map { label ->
            FloatArray(pieces.size) { if (it == label) 8f else -8f }
        }.toTypedArray()
        val alignment = checkNotNull(Engine.ctcBeam(frames, pieces))
        assertEquals(List(5) { 20 } + List(6) { 100 }, alignment.emissionMs)

        val voiced = FloatArray(12_800) { 0.1f }
        val paused = FloatArray(12_800) { if (it < 1_600) 0.1f else 0f }
        val duplicate = "ខ្ញុំខ្ញុំចង់ទៅ"
        val timed = Transcript(duplicate, emissionMs = List(duplicate.length) { if (it < 5) 0 else 600 })
        assertEquals("ខ្ញុំចង់ទៅ", timed.cleaned(voiced).text)
        assertEquals("ខ្ញុំចង់ទៅ", timed.cleaned(paused).text)  // people pause before restarting
        assertEquals("ខ្ញុំចង់ទៅ", timed.cleaned().text)
        val filler = "អឺគេនិយាយកាត់ទៅវិញ"
        val held = Transcript(filler, emissionMs = List(filler.length) { if (it < 2) 0 else 480 })
        assertEquals(filler, held.cleaned().text)
        assertEquals("គេនិយាយកាត់ទៅវិញ", held.cleaned(voiced).text)
        assertEquals(filler, held.cleaned(paused).text)
        val raw = Transcript("🙂អឺខ្ញុំចង់ទៅ", listOf(Transcript.Spot(4, 5)))
        assertEquals(listOf(Transcript.Spot(2, 5)), raw.cleaned().unsure)
    }
}
