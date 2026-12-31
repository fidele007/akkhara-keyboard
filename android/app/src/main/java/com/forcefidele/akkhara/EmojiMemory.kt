package com.forcefidele.akkhara

import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.PopupWindow
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject

/** The emoji picked lately and the skin tone last picked for each, as iOS keeps them (EmojiView). */
object EmojiMemory {
    private const val RECENTS = "emojiRecents"
    private const val TONES = "emojiSkinTones"
    private const val LIMIT = 32

    /** Newest first. */
    fun recents(context: Context): List<String> = JSONArray(Settings.prefs(context).getString(RECENTS, "[]")).strings()

    fun picked(context: Context, emoji: String) {
        val list = (listOf(emoji) + (recents(context) - emoji)).take(LIMIT)
        Settings.prefs(context).edit().putString(RECENTS, JSONArray(list).toString()).apply()
    }

    private fun tones(context: Context) = JSONObject(Settings.prefs(context).getString(TONES, "{}")!!)

    /** `emoji` in the tone last picked for it. */
    fun toned(context: Context, emoji: String): String = tones(context).optString(emoji).ifEmpty { emoji }

    fun setTone(context: Context, emoji: String, tone: String) {
        val tones = tones(context)
        if (tone == emoji) tones.remove(emoji) else tones.put(emoji, tone)
        Settings.prefs(context).edit().putString(TONES, tones.toString()).apply()
    }
}

/** The skin tones of the emoji in `anchor`, above it, the default first; a tap picks one. */
fun showSkinTones(anchor: View, emoji: String, tones: List<String>, onPick: (String) -> Unit) {
    val context = anchor.context
    val density = context.resources.displayMetrics.density
    val colours = KeyColours(context)
    val row = LinearLayout(context).apply {
        background = GradientDrawable().apply { setColor(colours.popup); cornerRadius = 12 * density }
    }
    // Not focusable: taking the focus from the field restarts the keyboard, which closes the emoji panel.
    val popup = PopupWindow(row, ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, false)
    popup.isOutsideTouchable = true
    popup.elevation = 8 * density
    val size = (46 * density).toInt()
    for (tone in listOf(emoji) + tones) row.addView(TextView(context).apply {
        text = tone
        textSize = 28f
        gravity = Gravity.CENTER
        setOnClickListener {
            it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            popup.dismiss()
            EmojiMemory.setTone(context, emoji, tone)
            onPick(tone)
        }
    }, LinearLayout.LayoutParams(size, size))
    popup.showAsDropDown(anchor, 0, -anchor.height - size)
}
