package com.forcefidele.akkhara

import android.content.Intent
import android.database.ContentObserver
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings.ACTION_INPUT_METHOD_SETTINGS
import android.provider.Settings.Secure
import android.view.inputmethod.InputMethodManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LargeFlexibleTopAppBar
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp

/** The app: turning the keyboard on, a field to try it, and its settings. */
class SettingsActivity : ComponentActivity() {
    private enum class Setup { OFF, ON, CURRENT }
    private var setup by mutableStateOf(Setup.OFF)
    private val flags = mutableStateMapOf<String, Boolean>()
    private var layout by mutableStateOf("NiDA")

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        Engine.start(this) {}
        val layouts = Engine.call("layouts").getJSONArray("list").strings()
        Settings.defaults.keys.forEach { flags[it] = Settings.flag(this, it) }
        layout = Settings.prefs(this).getString(Settings.LAYOUT, "NiDA")!!
        setContent { AkkharaTheme { Screen(layouts) } }
        // Switching keyboards from the picker doesn't pause the app.
        contentResolver.registerContentObserver(Secure.getUriFor(Secure.DEFAULT_INPUT_METHOD), false,
            object : ContentObserver(Handler(Looper.getMainLooper())) {
                override fun onChange(selfChange: Boolean) = refreshSetup()
            })
    }

    override fun onResume() {
        super.onResume()
        refreshSetup()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) refreshSetup()
    }

    private fun refreshSetup() {
        val imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
        val enabled = imm.enabledInputMethodList.any { it.packageName == packageName }
        val current = Secure.getString(contentResolver, Secure.DEFAULT_INPUT_METHOD)?.startsWith("$packageName/") == true
        setup = if (current) Setup.CURRENT else if (enabled) Setup.ON else Setup.OFF
    }

    private fun setFlag(key: String, on: Boolean) {
        flags[key] = on
        Settings.prefs(this).edit().putBoolean(key, on).apply()
        if (Engine.isReady) Engine.configure(Settings.json(this))
    }

    private fun chooseLayout(name: String) {
        layout = name
        Settings.prefs(this).edit().putString(Settings.LAYOUT, name).apply()
        if (Engine.isReady) Engine.configure(Settings.json(this))
    }

    @OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
    @Composable
    private fun Screen(layouts: List<String>) {
        val scroll = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
        Scaffold(
            modifier = Modifier.nestedScroll(scroll.nestedScrollConnection),
            topBar = {
                LargeFlexibleTopAppBar(
                    title = { Text("Akkhara") },
                    subtitle = { Text("អក្ខរ · Khmer & English keyboard") },
                    scrollBehavior = scroll,
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.surfaceContainer,
                        scrolledContainerColor = MaterialTheme.colorScheme.surfaceContainer),
                )
            },
            containerColor = MaterialTheme.colorScheme.surfaceContainer,
        ) { padding ->
            LazyColumn(
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = padding.calculateTopPadding(),
                    bottom = padding.calculateBottomPadding() + 24.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                item { SetupCard() }
                item {
                    var text by rememberSaveable { mutableStateOf("") }
                    OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth().padding(top = 14.dp).heightIn(min = 96.dp),
                        placeholder = { Text("Try it here · សាកល្បងនៅទីនេះ") }, shape = MaterialTheme.shapes.large)
                }
                section("Typing")
                group(listOf(
                    Triple(Settings.AUTO_CORRECTION, "Auto-correction", "Fix typos when you press space"),
                    Triple(Settings.WORD_LEARNING, "Learn new words", "Remember the words you type"),
                    Triple(Settings.ROMAN_CORRECTION, "Roman → Khmer", "Type “somleng” for សំឡេង"),
                    Triple(Settings.KHMER_REPEAT, "Suggest ៗ", "Offer ៗ after a repeated word"),
                    Triple(Settings.AUTO_CAPS, "Auto-capitalization", "Start English sentences with a capital"),
                    Triple(Settings.SUBSCRIPT_FLICKS, "Flick up for a subscript", "ក → ្ក"),
                )) { (key, title, detail), shape -> SwitchRow(key, title, detail, shape) }
                section("Khmer layout")
                group(layouts) { name, shape -> LayoutRow(name, shape) }
                item {
                    Text("Hold ក/A or the emoji key on the keyboard to switch to another keyboard.",
                        Modifier.padding(16.dp), style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }

    private fun LazyListScope.section(title: String) = item {
        Text(title, Modifier.padding(start = 16.dp, top = 28.dp, bottom = 10.dp),
            style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
    }

    /** Rows of one group: large corners at its ends, small ones between. */
    private fun <T> LazyListScope.group(items: List<T>, row: @Composable (T, Shape) -> Unit) {
        items(items.size) { i ->
            val top = if (i == 0) 24.dp else 6.dp
            val bottom = if (i == items.lastIndex) 24.dp else 6.dp
            row(items[i], RoundedCornerShape(top, top, bottom, bottom))
        }
    }

    @Composable
    private fun SwitchRow(key: String, title: String, detail: String, shape: Shape) {
        val on = flags[key] == true
        Surface(shape = shape, color = MaterialTheme.colorScheme.surfaceBright) {
            ListItem(
                headlineContent = { Text(title) },
                supportingContent = { Text(detail) },
                trailingContent = {
                    Switch(on, null, thumbContent = if (on) {
                        { Icon(painterResource(R.drawable.ic_check), null, Modifier.size(SwitchDefaults.IconSize)) }
                    } else null)
                },
                colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.surfaceBright),
                modifier = Modifier.toggleable(on, role = Role.Switch) { setFlag(key, it) },
            )
        }
    }

    @Composable
    private fun LayoutRow(name: String, shape: Shape) {
        val chosen = name == layout
        Surface(shape = shape, color = if (chosen) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surfaceBright) {
            ListItem(
                headlineContent = { Text(name) },
                leadingContent = { RadioButton(chosen, null) },
                colors = ListItemDefaults.colors(containerColor = androidx.compose.ui.graphics.Color.Transparent),
                modifier = Modifier.selectable(chosen, role = Role.RadioButton) { chooseLayout(name) },
            )
        }
    }

    @OptIn(ExperimentalMaterial3ExpressiveApi::class)
    @Composable
    private fun SetupCard() {
        val colors = MaterialTheme.colorScheme
        val done = setup == Setup.CURRENT
        Surface(shape = RoundedCornerShape(28.dp), color = if (done) colors.tertiaryContainer else colors.primaryContainer,
            modifier = Modifier.padding(top = 8.dp)) {
            Column(Modifier.fillMaxWidth().padding(20.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    // An expressive shape behind the icon.
                    Surface(shape = (if (done) MaterialShapes.Cookie9Sided else MaterialShapes.SoftBurst).toShape(),
                        color = if (done) colors.tertiary else colors.primary, modifier = Modifier.size(48.dp)) {
                        Icon(painterResource(if (done) R.drawable.ic_check else R.drawable.ic_keyboard), null,
                            Modifier.padding(12.dp), tint = if (done) colors.onTertiary else colors.onPrimary)
                    }
                    Spacer(Modifier.width(16.dp))
                    Column {
                        Text(if (done) "You're all set" else "Set up Akkhara", style = MaterialTheme.typography.titleLarge)
                        Text(when (setup) {
                            Setup.CURRENT -> "Akkhara is your keyboard."
                            Setup.ON -> "Akkhara is on. Switch to it to start typing."
                            Setup.OFF -> "Two steps and you're typing."
                        }, style = MaterialTheme.typography.bodyMedium)
                    }
                }
                if (!done) Row(Modifier.padding(top = 20.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    val step: @Composable (String, Boolean, () -> Unit) -> Unit = { label, now, action ->
                        if (now) Button(onClick = action, modifier = Modifier.weight(1f), shapes = ButtonDefaults.shapes()) { Text(label) }
                        else FilledTonalButton(onClick = action, modifier = Modifier.weight(1f), enabled = false, shapes = ButtonDefaults.shapes()) {
                            if (setup != Setup.OFF && label.startsWith("1")) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(18.dp))
                            Text(label)
                        }
                    }
                    step("1. Turn on", setup == Setup.OFF) { startActivity(Intent(ACTION_INPUT_METHOD_SETTINGS)) }
                    step("2. Switch to it", setup == Setup.ON) {
                        (getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager).showInputMethodPicker()
                    }
                }
            }
        }
    }
}
