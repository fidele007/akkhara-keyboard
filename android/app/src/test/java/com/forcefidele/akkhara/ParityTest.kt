package com.forcefidele.akkhara

import android.app.Application
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.GridView
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** What iOS had first: emoji recents and tones, the dictionary's file, a backup without copied text, keys for TalkBack. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 36], application = Application::class)
class ParityTest {
    private val context get() = RuntimeEnvironment.getApplication()

    @Before fun clear() { Settings.prefs(context).edit().clear().commit(); L10n.khmer = false }

    @Test fun recentEmojiAreNewestFirstOnceEachAndCapped() {
        (1..40).forEach { EmojiMemory.picked(context, "e$it") }
        EmojiMemory.picked(context, "e30")
        val recents = EmojiMemory.recents(context)
        assertEquals(listOf("e30", "e40", "e39"), recents.take(3))
        assertEquals(32, recents.size)
        assertEquals(recents.distinct(), recents)
    }

    @Test fun aSkinToneIsRememberedUntilTheDefaultIsPicked() {
        EmojiMemory.setTone(context, "👍", "👍🏽")
        assertEquals("👍🏽", EmojiMemory.toned(context, "👍"))
        assertEquals("🐈", EmojiMemory.toned(context, "🐈"))
        EmojiMemory.setTone(context, "👍", "👍")
        assertEquals("👍", EmojiMemory.toned(context, "👍"))
    }

    private fun panel() = EmojiPanel(context, listOf("Smileys & Emotion" to listOf("😀", "👍")), mapOf("👍" to listOf("👍🏽")), {}, {}, {}, {})
    private fun firstShown(view: View): String {
        val grid = (view as ViewGroup).let { group -> (0 until group.childCount).map(group::getChildAt).filterIsInstance<GridView>().single() }
        return (grid.adapter.getView(0, null, grid) as TextView).text.toString()
    }

    @Test fun thePanelOpensOnRecentsOrElseOnTheSmileys() {
        assertEquals("😀", firstShown(panel()))
        EmojiMemory.picked(context, "🐈")
        assertEquals("🐈", firstShown(panel()))
    }

    @Test fun importKeepsWhatIsThereAndAddsOnlyValidNewPairs() {
        val mine = listOf(CustomDictionary.Mapping("ខ្មែរ", "khmer"))
        val file = """[{"khmer":"ខ្មែរ","roman":"Khmer"},{"khmer":"សួស្តី","roman":"Suosdey"},{"khmer":"hello","roman":"hello"},{"khmer":"ទៅ","roman":"t0v"}]"""
        val merged = CustomDictionary.merged(mine, file)
        assertEquals(mine + CustomDictionary.Mapping("សួស្តី", "suosdey"), merged)
        assertEquals(merged, CustomDictionary.parse(CustomDictionary.json(merged).toString(2)))
        assertThrows(org.json.JSONException::class.java) { CustomDictionary.merged(mine, "not a dictionary") }
    }

    @Test fun aBackupHoldsPinnedSnippetsButNothingElseCopied() {
        val items = """[{"text":"secret","date":1,"pinned":false},{"text":"address","date":2,"pinned":true},{"text":"old","date":3}]"""
        Settings.prefs(context).edit().putString(Settings.CLIPBOARD_ITEMS, items).putString(Settings.LAYOUT, "NiDA").commit()
        val backup = Settings.backup(context)
        val kept = JSONArray(backup.getString(Settings.CLIPBOARD_ITEMS))
        assertEquals(listOf("address"), List(kept.length()) { kept.getJSONObject(it).getString("text") })
        assertEquals("NiDA", backup.getString(Settings.LAYOUT))
        assertEquals("[]", Settings.run { prefs(context).edit().clear().commit(); backup(context) }.getString(Settings.CLIPBOARD_ITEMS))
    }

    @Test fun talkBackFindsNamesAndPressesEachKey() {
        val pressed = mutableListOf<String>()
        val events = mutableListOf<AccessibilityEvent>()
        val view = KeyboardView(context, object : KeyboardView.Listener {
            override fun onKey(key: KeyModel) { pressed += key.action }
            override fun onText(text: String) {}
            override fun onCursorDrag(steps: Int) {}
            override fun onLongPress(key: KeyModel) = false
        })
        fun key(label: String, action: String) = KeyModel(JSONObject().put("label", label).put("text", label).put("action", action).put("width", 50))
        // The key view reports through its parent, as in the keyboard.
        object : android.widget.FrameLayout(context) {
            override fun requestSendAccessibilityEvent(child: View, event: AccessibilityEvent): Boolean { events += event; return true }
        }.addView(view)
        view.setGrid(listOf(listOf(key("ក", "character"), key("", "backspace"))))
        view.measure(View.MeasureSpec.makeMeasureSpec(400, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(200, View.MeasureSpec.EXACTLY))
        view.layout(0, 0, 400, 200)
        val nodes = view.accessibilityNodeProvider
        assertEquals(listOf("ក", "Delete"), (0..1).map { nodes.createAccessibilityNodeInfo(it)!!.contentDescription.toString() })
        assertTrue(nodes.performAction(1, AccessibilityNodeInfo.ACTION_CLICK, null))
        assertEquals(listOf("backspace"), pressed)

        // Another layout: its own names, and TalkBack told to read again.
        shadowOf(context.getSystemService(AccessibilityManager::class.java)).setEnabled(true)
        view.setGrid(listOf(listOf(key("a", "character"), key("", "space"))))
        assertEquals(listOf("a", "Space"), (0..1).map { nodes.createAccessibilityNodeInfo(it)!!.contentDescription.toString() })
        assertTrue(events.any { it.eventType == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED })
    }
}
