package com.forcefidele.akkhara

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.provider.Settings.ACTION_INPUT_METHOD_SETTINGS
import android.provider.Settings.Secure
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.inputmethod.InputMethodManager
import android.widget.AdapterView
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Spinner
import android.widget.Switch
import android.widget.TextView

/** The app: turning the keyboard on, a field to try it, and its settings. */
class SettingsActivity : Activity() {
    private lateinit var status: TextView
    private lateinit var enable: Button
    private lateinit var choose: Button

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val density = resources.displayMetrics.density
        val pad = (20 * density).toInt()
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(pad, pad, pad, pad)
        }
        fun text(value: String, size: Float = 16f) = TextView(this).apply {
            text = value
            textSize = size
            setPadding(0, pad / 2, 0, pad / 4)
        }.also { column.addView(it) }

        text("អក្ខរ-Akkhara", 28f)
        status = text("")
        enable = Button(this).apply {
            text = "1. Turn on Akkhara"
            setOnClickListener { startActivity(Intent(ACTION_INPUT_METHOD_SETTINGS)) }
        }.also { column.addView(it) }
        choose = Button(this).apply {
            text = "2. Switch to Akkhara"
            setOnClickListener { (getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager).showInputMethodPicker() }
        }.also { column.addView(it) }
        column.addView(EditText(this).apply { hint = "Try it here · សាកល្បងនៅទីនេះ"; minLines = 2; gravity = Gravity.TOP })

        text("Typing", 20f)
        val prefs = Settings.prefs(this)
        fun switch(key: String, label: String) = column.addView(Switch(this).apply {
            text = label
            textSize = 16f
            isChecked = Settings.flag(this@SettingsActivity, key)
            setPadding(0, pad / 2, 0, pad / 2)
            setOnCheckedChangeListener { _, on ->
                prefs.edit().putBoolean(key, on).apply()
                if (Engine.isReady) Engine.configure(Settings.json(this@SettingsActivity))
            }
        })
        switch(Settings.AUTO_CORRECTION, "Auto-correction")
        switch(Settings.WORD_LEARNING, "Learn new words")
        switch(Settings.ROMAN_CORRECTION, "Roman → Khmer (type “somleng” for សំឡេង)")
        switch(Settings.KHMER_REPEAT, "Suggest ៗ for a repeated word")
        switch(Settings.AUTO_CAPS, "Auto-capitalization (English)")
        switch(Settings.SUBSCRIPT_FLICKS, "Flick up for a subscript (ក → ្ក)")

        text("Khmer layout", 20f)
        Engine.start(this) {}
        val layouts = Engine.call("layouts").getJSONArray("list").strings()
        column.addView(Spinner(this).apply {
            adapter = ArrayAdapter(this@SettingsActivity, android.R.layout.simple_spinner_dropdown_item, layouts)
            setSelection(layouts.indexOf(prefs.getString(Settings.LAYOUT, "NiDA")).coerceAtLeast(0))
            onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
                override fun onItemSelected(parent: AdapterView<*>?, view: android.view.View?, position: Int, id: Long) {
                    if (prefs.getString(Settings.LAYOUT, "NiDA") == layouts[position]) return
                    prefs.edit().putString(Settings.LAYOUT, layouts[position]).apply()
                    if (Engine.isReady) Engine.configure(Settings.json(this@SettingsActivity))
                }
                override fun onNothingSelected(parent: AdapterView<*>?) {}
            }
        })
        text("Hold ក/A or ☺ on the keyboard to switch to another keyboard.", 14f)

        setContentView(ScrollView(this).apply {
            addView(column, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
            // Edge to edge: keep clear of the status and navigation bars.
            setOnApplyWindowInsetsListener { view, insets ->
                val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime())
                view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                insets
            }
        })
    }

    override fun onResume() {
        super.onResume()
        refreshStatus()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) refreshStatus()
    }

    private fun refreshStatus() {
        val imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
        val enabled = imm.enabledInputMethodList.any { it.packageName == packageName }
        val current = Secure.getString(contentResolver, Secure.DEFAULT_INPUT_METHOD)?.startsWith("$packageName/") == true
        enable.isEnabled = !enabled
        choose.isEnabled = enabled && !current
        status.text = when {
            current -> "✓ Akkhara is your keyboard."
            enabled -> "Akkhara is on. Switch to it to start typing."
            else -> "Turn on Akkhara in your keyboard settings."
        }
    }
}
