package com.forcefidele.akkhara

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** The Swift port of the word-segmentation network against the words Core ML (the iOS model) cuts. */
@RunWith(AndroidJUnit4::class)
class WordSegmentationEmulatorTest {
    // Expected words: the shipped WordSegModel.mlmodelc run on the Mac (see tools/export_wordseg_for_android.py).
    private val cases = listOf(
            "ខ្ញុំទៅសាលារៀនហើយ" to listOf("ខ្ញុំ", "ទៅ", "សាលា", "រៀន", "ហើយ"),
            "តើបងនៅទំនេរទេខ្ញុំចង់សួរបងរឿងមួយ" to listOf("តើ", "បង", "នៅ", "ទំនេរ", "ទេ", "ខ្ញុំ", "ចង់", "សួរ", "បង", "រឿង", "មួយ"),
            "ជូនកើលខ្ញុំទៅផ្សារ" to listOf("ជូន", "កើល", "ខ្ញុំ", "ទៅ", "ផ្សារ"),
            "សូមអរគុណច្រើនណាស់សម្រាប់ការជួយ" to listOf("សូម", "អរ", "គុណ", "ច្រើន", "ណាស់", "សម្រាប់", "ការ", "ជួយ"),
            "ថ្ងៃនេះខ្ញុំទៅធ្វើការនៅភ្នំពេញហើយបងប្អូនទាំងអស់គ្នាមកពីណាដែរថ្ងៃនេះខ្ញុំទៅធ្វើការនៅភ្នំពេញហើយបងប្អូនទាំងអស់គ្នាមកពីណាដែរថ្ងៃនេះខ្ញុំទៅធ្វើការនៅភ្នំពេញហើយបងប្អូនទាំងអស់គ្នាមកពីណាដែរ" to listOf("ថ្ងៃ", "នេះ", "ខ្ញុំ", "ទៅ", "ធ្វើ", "ការ", "នៅ", "ភ្នំពេញ", "ហើយ", "បង", "ប្អូន", "ទាំង", "អស់", "គ្នា", "មក", "ពី", "ណា", "ដែរ", "ថ្ងៃ", "នេះ", "ខ្ញុំ", "ទៅ", "ធ្វើ", "ការ", "នៅ", "ភ្នំពេញ", "ហើយ", "បង", "ប្អូន", "ទាំង", "អស់", "គ្នា", "មក", "ពី", "ណា", "ដែរ", "ថ្ងៃ", "នេះ", "ខ្ញុំ", "ទៅ", "ធ្វើ", "ការ", "នៅ", "ភ្នំពេញ", "ហើយ", "បង", "ប្អូន", "ទាំង", "អស់", "គ្នា", "មក", "ពី", "ណា", "ដែរ"))

    @Test fun cutsTheSameWordsAsCoreML() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val ready = CountDownLatch(1)
        inst.runOnMainSync { Engine.start(inst.targetContext) { ready.countDown() } }
        assertTrue("engine starts", ready.await(120, TimeUnit.SECONDS))
        var reply = org.json.JSONObject()
        inst.runOnMainSync { reply = Engine.call("mlSegment", "words" to JSONArray(cases.map { it.first })) }
        println("SEGMENTATION loaded=${reply.getBoolean("loaded")} loadMs=${reply.getInt("loadMs")} totalMs=${reply.getInt("ms")}")
        assertTrue("WordSegModel.akws must load", reply.getBoolean("loaded"))
        val got = reply.getJSONArray("segments")
        for ((i, case) in cases.withIndex()) assertEquals(case.first, case.second, got.getJSONArray(i).strings())
    }
}
