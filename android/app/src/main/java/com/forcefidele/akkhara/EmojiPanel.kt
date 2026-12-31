package com.forcefidele.akkhara

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.GridView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

/** The emoji panel in place of the keys: the ones picked lately, then EmojiCatalog's tabs. Holding one with skin tones offers them. */
@SuppressLint("ViewConstructor")
class EmojiPanel(
    context: Context,
    categories: List<Pair<String, List<String>>>,
    private val tones: Map<String, List<String>>,
    onEmoji: (String) -> Unit,
    onBackspace: () -> Unit,
    onClose: () -> Unit,
    onSearch: () -> Unit,
) : LinearLayout(context) {
    private val density = resources.displayMetrics.density
    private val colours = KeyColours(context)
    /** Read once, so picking from the recents doesn't reshuffle them under the finger. */
    private val sections = listOf("Frequently Used" to EmojiMemory.recents(context)) + categories
    /** With no recents the panel opens on the smileys. */
    private val first = if (sections[0].second.isEmpty() && categories.isNotEmpty()) 1 else 0
    private var shown: List<String> = sections[first].second

    private val adapter = object : BaseAdapter() {
        override fun getCount() = shown.size
        override fun getItem(position: Int) = shown[position]
        override fun getItemId(position: Int) = position.toLong()
        override fun getView(position: Int, convertView: View?, parent: ViewGroup?): View {
            val view = convertView as? TextView ?: TextView(context).apply {
                textSize = 28f
                gravity = Gravity.CENTER
                setTextColor(colours.plateText)
                layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, (48 * density).toInt())
            }
            view.text = EmojiMemory.toned(context, shown[position])
            return view
        }
    }

    init {
        orientation = VERTICAL
        setBackgroundColor(colours.plate)
        val grid = GridView(context).apply {
            numColumns = GridView.AUTO_FIT
            columnWidth = (46 * density).toInt()
            stretchMode = GridView.STRETCH_COLUMN_WIDTH
            adapter = this@EmojiPanel.adapter
            setOnItemClickListener { view, _, position, _ ->
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                onEmoji(EmojiMemory.toned(context, shown[position]))
            }
            setOnItemLongClickListener { _, view, position, _ ->
                val emoji = shown[position]
                val choices = tones[emoji] ?: return@setOnItemLongClickListener false
                showSkinTones(view, emoji, choices) { this@EmojiPanel.adapter.notifyDataSetChanged(); onEmoji(it) }
                true
            }
        }
        // Search: the keys come back, and what they type finds emoji.
        addView(LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding((14 * density).toInt(), 0, (14 * density).toInt(), 0)
            background = GradientDrawable().apply { cornerRadius = 100 * density; setColor(colours.key) }
            addView(ImageView(context).apply { setImageResource(R.drawable.ic_search); setColorFilter(colours.plateSubText) })
            addView(TextView(context).apply {
                text = t("Search emoji")
                textSize = 15f
                setTextColor(colours.plateSubText)
                setPadding((10 * density).toInt(), 0, 0, 0)
            })
            setOnClickListener { it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); onSearch() }
        }, LayoutParams(LayoutParams.MATCH_PARENT, (40 * density).toInt()).apply {
            val m = (8 * density).toInt()
            setMargins(m, m, m, 0)
        })
        addView(grid, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        val tabs = LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding((6 * density).toInt(), (4 * density).toInt(), (6 * density).toInt(), (6 * density).toInt())
        }
        fun pill(colour: Int) = GradientDrawable().apply { cornerRadius = 100 * density; setColor(colour) }
        fun tab(view: View, weight: Float, action: () -> Unit) = tabs.addView(view.apply {
            setOnClickListener { it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); action() }
        }, LayoutParams(0, (40 * density).toInt(), weight).apply { marginStart = (2 * density).toInt(); marginEnd = marginStart })
        // ABC and delete are keys; the selected category sits in a pill.
        tab(TextView(context).apply {
            text = "ABC"; textSize = 15f; gravity = Gravity.CENTER
            setTextColor(colours.onSpecial); background = pill(colours.special)
        }, 1.6f, onClose)
        val categoryTabs = sections.mapIndexed { i, (name, emoji) ->
            TextView(context).apply {
                text = if (i == 0) "🕒" else emoji.first(); textSize = 20f; gravity = Gravity.CENTER
                contentDescription = t(name)
            }
        }
        fun select(index: Int) = categoryTabs.forEachIndexed { i, view -> view.background = if (i == index) pill(colours.pressed) else null }
        categoryTabs.forEachIndexed { i, view ->
            tab(view, 1f) {
                shown = sections[i].second
                adapter.notifyDataSetChanged()
                grid.setSelection(0)
                select(i)
            }
        }
        select(first)
        tab(ImageView(context).apply {
            setImageResource(R.drawable.ic_backspace); setColorFilter(colours.onSpecial)
            scaleType = ImageView.ScaleType.CENTER; background = pill(colours.special)
            contentDescription = t("Delete")
        }, 1.6f, onBackspace)
        addView(tabs)
    }
}
