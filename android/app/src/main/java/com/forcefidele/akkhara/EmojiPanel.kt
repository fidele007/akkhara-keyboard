package com.forcefidele.akkhara

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.GridView
import android.widget.LinearLayout
import android.widget.TextView

/** The emoji panel (EmojiCatalog's tabs) in place of the keys. */
@SuppressLint("ViewConstructor")
class EmojiPanel(
    context: Context,
    private val categories: List<Pair<String, List<String>>>,
    onEmoji: (String) -> Unit,
    onBackspace: () -> Unit,
    onClose: () -> Unit,
) : LinearLayout(context) {
    private val density = resources.displayMetrics.density
    private val dark = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    private val textColour = if (dark) Color.WHITE else Color.BLACK
    private var shown: List<String> = categories.firstOrNull()?.second.orEmpty()

    private val adapter = object : BaseAdapter() {
        override fun getCount() = shown.size
        override fun getItem(position: Int) = shown[position]
        override fun getItemId(position: Int) = position.toLong()
        override fun getView(position: Int, convertView: View?, parent: ViewGroup?): View {
            val view = convertView as? TextView ?: TextView(context).apply {
                textSize = 28f
                gravity = Gravity.CENTER
                layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, (48 * density).toInt())
            }
            view.text = shown[position]
            return view
        }
    }

    init {
        orientation = VERTICAL
        setBackgroundColor(if (dark) Color.rgb(0x1B, 0x1B, 0x1D) else Color.rgb(0xDF, 0xDF, 0xE5))
        val grid = GridView(context).apply {
            numColumns = GridView.AUTO_FIT
            columnWidth = (46 * density).toInt()
            stretchMode = GridView.STRETCH_COLUMN_WIDTH
            adapter = this@EmojiPanel.adapter
            setOnItemClickListener { view, _, position, _ ->
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                onEmoji(shown[position])
            }
        }
        addView(grid, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        val tabs = LinearLayout(context).apply { orientation = HORIZONTAL }
        fun tab(label: String, size: Float, action: () -> Unit) = tabs.addView(TextView(context).apply {
            text = label
            textSize = size
            gravity = Gravity.CENTER
            setTextColor(textColour)
            setOnClickListener { it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); action() }
        }, LayoutParams(0, (44 * density).toInt(), 1f))
        tab("ABC", 15f, onClose)
        categories.forEach { (_, emoji) ->
            tab(emoji.first(), 20f) {
                shown = emoji
                adapter.notifyDataSetChanged()
                grid.setSelection(0)
            }
        }
        tab("⌫", 20f, onBackspace)
        addView(tabs)
    }
}
