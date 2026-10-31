package com.forcefidele.akkhara

import android.content.ContentValues
import android.provider.UserDictionary
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** The user dictionary and the system spell checker, as the keyboard uses them. */
@RunWith(AndroidJUnit4::class)
class SystemLexiconEmulatorTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context get() = inst.targetContext

    private fun startEngine() {
        val ready = CountDownLatch(1)
        inst.runOnMainSync { Engine.start(context) { ready.countDown() } }
        assertTrue("engine starts", ready.await(120, TimeUnit.SECONDS))
    }

    private fun call(request: JSONObject): JSONObject { var out = JSONObject(); inst.runOnMainSync { out = Engine.call(request) }; return out }

    @Test fun userShortcutsAndNamesReachTheBar() {
        startEngine()
        val set = call(JSONObject().put("op", "lexicon").put("pairs",
            JSONArray().put(JSONArray().put("zzq").put("Zzq Example")).put(JSONArray().put("Zorblax").put("Zorblax"))))
        assertEquals("lexicon op answered $set", 2, set.optInt("count"))
        var generation = 0L
        fun bar(before: String): List<String> {
            generation++
            inst.runOnMainSync { Engine.supersede(generation) }   // the engine drops a request that isn't the newest
            return call(JSONObject().put("op", "suggest").put("before", before).put("language", "english")
                .put("generation", generation).put("correctable", true).put("midWord", false)).getJSONArray("bar").strings()
        }
        assertTrue("shortcut offered: ${bar("zz")}", "Zzq Example" in bar("zz"))
        assertTrue("name offered: ${bar("Zorb")}", "Zorblax" in bar("Zorb"))
        call(JSONObject().put("op", "lexicon").put("pairs", JSONArray()))
        assertFalse("cleared", "Zzq Example" in bar("zz"))
    }

    @Test fun readsTheUserDictionary() {
        val row = ContentValues().apply {
            put(UserDictionary.Words.WORD, "Parityword"); put(UserDictionary.Words.SHORTCUT, "prtyw")
            put(UserDictionary.Words.FREQUENCY, 250); put(UserDictionary.Words.LOCALE, "en_US")
        }
        val uri = runCatching { context.contentResolver.insert(UserDictionary.Words.CONTENT_URI, row) }.getOrNull()
        assumeTrue("this device lets an app add user-dictionary words", uri != null)
        try {
            assertTrue(SystemLexicon.userDictionary(context).contains("prtyw" to "Parityword"))
        } finally { context.contentResolver.delete(uri!!, null, null) }
    }

    @Test fun spellCheckerGuessesAMisspelling() {
        val checker = SystemSpellChecker(context)
        val answers = LinkedHashMap<String, List<String>>()
        for (word in listOf("helo", "recieve", "wrold", "accomodate")) {
            val done = CountDownLatch(1)
            inst.runOnMainSync { checker.guesses(word, Locale.ENGLISH) { answers[word] = it; done.countDown() } }
            assertTrue("checker answers for $word", done.await(30, TimeUnit.SECONDS))
        }
        inst.runOnMainSync { checker.close() }
        println("SPELL $answers")
        // A device whose spell checker has no English dictionary yet calls every word fine; that is not our failure.
        assumeTrue("the system spell checker flags typos: $answers", answers.values.any { it.isNotEmpty() })
        assertTrue("accommodate among $answers", "accommodate" in answers["accomodate"].orEmpty())
        assertTrue("single words only: $answers", answers.values.flatten().none { ' ' in it })
    }

    private fun shell(command: String): String =
        android.os.ParcelFileDescriptor.AutoCloseInputStream(inst.uiAutomation.executeShellCommand(command)).use { it.readBytes().decodeToString() }

    @Test fun contactNamesAreReadOnlyWhenAllowedAndOptedIn() {
        val prefs = Settings.prefs(context)
        val had = prefs.getBoolean(Settings.CONTACT_NAMES, false)
        val permission = android.Manifest.permission.READ_CONTACTS
        shell("content insert --uri content://com.android.contacts/raw_contacts --bind account_type:n: --bind account_name:n:")
        val raw = shell("content query --uri content://com.android.contacts/raw_contacts --projection _id")
            .lines().mapNotNull { Regex("_id=(\\d+)").find(it)?.groupValues?.get(1)?.toInt() }.max()
        shell("content insert --uri content://com.android.contacts/data --bind raw_contact_id:i:$raw " +
            "--bind mimetype:s:vnd.android.cursor.item/name --bind data2:s:Quillon --bind data3:s:Zorbleton")
        try {
            // Revoking would kill this process, so the run starts without it (adb shell pm revoke) and grants here.
            prefs.edit().putBoolean(Settings.CONTACT_NAMES, true).commit()
            if (context.checkSelfPermission(permission) != android.content.pm.PackageManager.PERMISSION_GRANTED)
                assertTrue("nothing without the permission", SystemLexicon.contactNames(context).isEmpty())
            inst.uiAutomation.grantRuntimePermission(context.packageName, permission)
            prefs.edit().putBoolean(Settings.CONTACT_NAMES, false).commit()
            assertTrue("off by default", SystemLexicon.contactNames(context).isEmpty())
            prefs.edit().putBoolean(Settings.CONTACT_NAMES, true).commit()
            val names = SystemLexicon.contactNames(context).map { it.second }
            assertTrue("first and last name read: $names", "Quillon" in names && "Zorbleton" in names)
        } finally {
            prefs.edit().putBoolean(Settings.CONTACT_NAMES, had).commit()
            shell("content delete --uri content://com.android.contacts/raw_contacts/$raw")
        }
    }
}
