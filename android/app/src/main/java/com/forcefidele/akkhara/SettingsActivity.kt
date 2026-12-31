package com.forcefidele.akkhara

import android.content.Intent
import android.database.ContentObserver
import android.net.Uri
import android.os.Bundle
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.mutableStateListOf
import java.io.File
import java.text.DateFormat
import java.util.Date
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream
import org.json.JSONObject
import android.provider.Settings.ACTION_INPUT_METHOD_SETTINGS
import android.provider.Settings.Secure
import android.view.inputmethod.InputMethodManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LargeFlexibleTopAppBar
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlin.math.cos
import kotlin.math.exp
import kotlin.concurrent.thread

/**
 * The app, laid out like the iOS one: a home screen of sections (getting
 * started, try it out, settings, about) whose rows open a page per group.
 */
class SettingsActivity : ComponentActivity() {
    enum class Setup { OFF, ON, CURRENT }
    enum class Screen(val title: String, val parent: String = "HOME") {
        HOME("Akkhara Keyboard"), KHMER("Khmer keyboard"), LATIN("Latin keyboard"), FONT("Font"), THEME("Theme"), TYPING("Typing"),
        LEARNING("Learning & dictionary"), LEARNED("Learned words", "LEARNING"), CUSTOM("Custom dictionary", "LEARNING"),
        LAYOUT_EDIT("Edit layout", "KHMER"),
        CLIPBOARD("Clipboard"), DICTATION("Dictation"), TIPS("Tips"), DEVELOPER("Developer"),
        DICTATION_LOG("Dictation log", "DEVELOPER"), TOUCH_LOG("Touch log", "DEVELOPER"),
    }

    /** The learned words, loaded from the engine when their page opens. */
    val learned = mutableStateListOf<String>()
    /** The corrections picks taught, as typed to word, loaded with them. */
    val learnedCorrections = mutableStateListOf<Pair<String, String>>()
    var learnedQuery by mutableStateOf("")
    /** Whether the app may use the microphone (for the keyboard's dictation). */
    var micAllowed by mutableStateOf(false)
    private val micPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { micAllowed = it }

    fun askForMic() = micPermission.launch(android.Manifest.permission.RECORD_AUDIO)

    private val contactsPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { setFlag(Settings.CONTACT_NAMES, it) }

    /** "Contact names": on only once the system lets the keyboard read contacts; off if it doesn't. */
    fun setContactNames(on: Boolean) {
        if (!on || checkSelfPermission(android.Manifest.permission.READ_CONTACTS) == android.content.pm.PackageManager.PERMISSION_GRANTED) setFlag(Settings.CONTACT_NAMES, on)
        else contactsPermission.launch(android.Manifest.permission.READ_CONTACTS)
    }

    /** Whether a photo sits behind the keys; the colours page reads it. */
    var hasPhoto by mutableStateOf(false)
    /** The colours page's values, shared by its pinned preview and its fields. */
    var keyColour by mutableStateOf<Int?>(null)
    var plateColour by mutableStateOf<Int?>(null)
    var plateColour2 by mutableStateOf<Int?>(null)
    var keyStyle by mutableIntStateOf(Settings.STYLE_SOLID)
    /** Bumped when the photo changes, so the colours page reloads it. */
    var photoVersion by mutableIntStateOf(0)
    private val photoPicker = registerForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        val bitmap = uri?.let { contentResolver.openInputStream(it)?.use(android.graphics.BitmapFactory::decodeStream) } ?: return@registerForActivityResult
        Settings.setPhoto(this, bitmap)
        hasPhoto = true
        photoVersion++
    }

    fun choosePhoto() = photoPicker.launch("image/*")
    fun removePhoto() { Settings.setPhoto(this, null); hasPhoto = false; photoVersion++ }

    /** The custom dictionary's form, and the place in the list of the mapping it edits (null when adding). */
    var mappingKhmer by mutableStateOf("")
    var mappingRoman by mutableStateOf("")
    var editingMapping by mutableStateOf<Int?>(null)

    fun editMapping(index: Int?, mapping: CustomDictionary.Mapping? = null) {
        editingMapping = index; mappingKhmer = mapping?.khmer.orEmpty(); mappingRoman = mapping?.roman.orEmpty()
    }

    fun mappings() = CustomDictionary.parse(string(Settings.CUSTOM_MAPPINGS, "[]"))
    fun saveMappings(list: List<CustomDictionary.Mapping>) = setString(Settings.CUSTOM_MAPPINGS, CustomDictionary.json(list).toString())

    private val dictionaryExporter = registerForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri != null) runCatching {
            contentResolver.openOutputStream(uri)!!.use { it.write(CustomDictionary.json(mappings()).toString(2).toByteArray()) }
        }.onFailure { Toast.makeText(this, t("Couldn’t export") + ": ${it.message}", Toast.LENGTH_LONG).show() }
    }
    private val dictionaryImporter = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) runCatching {
            saveMappings(CustomDictionary.merged(mappings(), contentResolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() }))
        }.onFailure { Toast.makeText(this, t("Couldn’t import dictionary") + ": ${it.message}", Toast.LENGTH_LONG).show() }
    }

    fun exportDictionary() = dictionaryExporter.launch("custom-dictionary.json")
    fun importDictionary() = dictionaryImporter.launch(arrayOf("application/json", "text/plain", "application/octet-stream"))

    var confirmDeleteModel by mutableStateOf(false)

    /** Bumped when a diagnostic log is deleted, so the Developer page reads the files again. */
    var diagnosticsVersion by mutableIntStateOf(0)
    var confirmDeleteRecorded by mutableStateOf(false)
    private var exportingLog = Diagnostics.TYPING
    private val logExporter = registerForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        if (uri != null) thread(name = "log-export") {
            val result = runCatching { contentResolver.openOutputStream(uri)!!.use { Diagnostics.export(this, exportingLog, it) } }
            runOnUiThread { Toast.makeText(this, if (result.isSuccess) t("Saved") else t("Couldn’t export"), Toast.LENGTH_LONG).show() }
        }
    }

    /** Save the diagnostic log [name] (a Diagnostics constant) where the user chooses. */
    fun exportLog(name: String, fileName: String) { exportingLog = name; logExporter.launch(fileName) }

    private val crashExporter = registerForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { uri ->
        if (uri != null) thread(name = "crash-report-export") {
            val result = runCatching {
                contentResolver.openOutputStream(uri)!!.use { CrashReports.write(this, it) }
            }
            runOnUiThread {
                Toast.makeText(this, if (result.isSuccess) t("Crash report saved") else t("Couldn’t export crash report"),
                    Toast.LENGTH_LONG).show()
            }
        }
    }

    /** The layout open in the editor. */
    var draft by mutableStateOf<LayoutDraft?>(null)
    private var exporting: String? = null
    private val layoutExporter = registerForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        val name = exporting ?: return@registerForActivityResult
        if (uri != null) runCatching {
            contentResolver.openOutputStream(uri)!!.use { it.write(Engine.call("exportLayout", "word" to name).getString("text").toByteArray()) }
        }.onFailure { Toast.makeText(this, t("Couldn’t export layout") + ": ${it.message}", Toast.LENGTH_LONG).show() }
    }
    private val layoutImporter = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@registerForActivityResult
        val text = runCatching { contentResolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() } }.getOrDefault("")
        val check = Engine.call("checkLayout", "text" to text)
        if (check.has("error")) {
            Toast.makeText(this, t("Couldn’t import layout") + ": " + t(check.getString("error")), Toast.LENGTH_LONG).show()
        } else {
            val layout = check.getJSONObject("layout")
            layout.put("name", uniqueLayoutName(layout.getString("name")))
            saveCustomLayouts(customLayouts() + layout)
        }
    }

    /** Writes `name`'s layout as `<name>.json` where the user picks. */
    fun exportLayout(name: String) {
        exporting = name
        layoutExporter.launch(name.replace("/", "-") + ".json")
    }

    fun importLayout() = layoutImporter.launch(arrayOf("application/json", "text/plain", "application/octet-stream"))

    /** A backup picked to restore, waiting for the user's go-ahead. */
    var pendingRestore by mutableStateOf<Uri?>(null)

    private val exporter = registerForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { uri ->
        uri?.let(::writeBackup)
    }
    private val importer = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> pendingRestore = uri }

    /** Everything to one file: the settings and all the engine learned (filesDir). */
    fun backUp() {
        if (Engine.isReady) Engine.call("save")
        exporter.launch("Akkhara backup.zip")
    }

    fun pickBackup() = importer.launch(arrayOf("application/zip", "application/octet-stream"))

    private fun writeBackup(uri: Uri) = runCatching {
        contentResolver.openOutputStream(uri)!!.use { out ->
            ZipOutputStream(out).use { zip ->
                zip.putNextEntry(ZipEntry("settings.json"))
                zip.write(Settings.backup(this).toString().toByteArray())
                zip.closeEntry()
                // Without the diagnostic logs, which hold typed words: they have their own export, as on iOS.
                filesDir.walkTopDown().onEnter { it.name != "diagnostics" }.filter { it.isFile }.forEach { file ->
                    zip.putNextEntry(ZipEntry("files/" + file.relativeTo(filesDir).path))
                    file.inputStream().use { it.copyTo(zip) }
                    zip.closeEntry()
                }
            }
        }
    }.onFailure { Toast.makeText(this, "Couldn’t back up: ${it.message}", Toast.LENGTH_LONG).show() }

    /** Replace everything with the backup, then start over: the engine holds the old data in memory. */
    fun restore(uri: Uri) {
        runCatching {
            val root = filesDir.canonicalPath + File.separator
            ZipInputStream(contentResolver.openInputStream(uri)!!).use { zip ->
                generateSequence { zip.nextEntry }.forEach { entry ->
                    if (entry.name == "settings.json") {
                        val json = JSONObject(zip.readBytes().decodeToString())
                        Settings.prefs(this).edit().clear().apply {
                            json.keys().forEach keys@{ key ->
                                if (key == Settings.SYSTEM_SPELLING || key == Settings.DONATE_DICTATIONS) return@keys
                                when (val value = json.get(key)) {
                                    is Boolean -> putBoolean(key, value)
                                    is String -> putString(key, value)
                                    is Number -> putInt(key, value.toInt())
                                }
                            }
                        }.commit()
                    } else if (entry.name.startsWith("files/") && !entry.isDirectory) {
                        val file = File(filesDir, entry.name.removePrefix("files/"))
                        // Nothing outside the app's own files (a crafted zip's ../ paths).
                        if (!file.canonicalPath.startsWith(root)) return@forEach
                        file.parentFile?.mkdirs()
                        file.outputStream().use { zip.copyTo(it) }
                    }
                }
            }
        }.onFailure {
            Toast.makeText(this, "Couldn’t restore: ${it.message}", Toast.LENGTH_LONG).show()
            return
        }
        startActivity(Intent(this, SettingsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
        Process.killProcess(Process.myPid())
    }

    var setup by mutableStateOf(Setup.OFF)
    /** The walkthrough: on first launch, until Akkhara is set up or skipped. */
    var onboarding by mutableStateOf(false)
    val flags = mutableStateMapOf<String, Boolean>()
    var layout by mutableStateOf("NiDA")
    lateinit var layouts: List<String>
    lateinit var latinLayouts: List<Pair<String, String>>
    private val strings = mutableStateMapOf<String, String>()

    override fun onCreate(savedInstanceState: Bundle?) {
        installSplashScreen()
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        L10n.load(this)
        Dictation.loadLanguage(this)
        keyColour = Settings.themeKeyColor(this); plateColour = Settings.plateColor(this)
        plateColour2 = Settings.plateColor2(this); keyStyle = Settings.keyStyle(this)
        Engine.start(this) {
            // Debug builds log the language models' guesses, to check them against tools/neural_lm.
            if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) Engine.background.execute {
                for ((language, text) in listOf("english" to "i came from the", "khmer" to "ខ្ញុំ ទៅ")) {
                    android.util.Log.i("AkkharaLM", "$language: ${Engine.call("neuralNextWords", "before" to text, "language" to language)}")
                }
            }
        }
        layouts = Engine.call("layouts").getJSONArray("list").strings()
        latinLayouts = Engine.call("latinLayouts").getJSONArray("list").let { list ->
            List(list.length()) { list.getJSONObject(it).let { item -> item.getString("id") to item.getString("name") } }
        }
        Settings.defaults.keys.forEach { flags[it] = Settings.flag(this, it) }
        layout = Settings.prefs(this).getString(Settings.LAYOUT, "NiDA")!!
        refreshSetup()
        onboarding = setup != Setup.CURRENT && !Settings.prefs(this).getBoolean("onboardingSeen", false)
        setContent { AkkharaTheme { App() } }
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
        micAllowed = checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED
        // Taking the contacts permission away in system settings turns the switch off.
        if (flags[Settings.CONTACT_NAMES] == true && checkSelfPermission(android.Manifest.permission.READ_CONTACTS) != android.content.pm.PackageManager.PERMISSION_GRANTED) setFlag(Settings.CONTACT_NAMES, false)
        val imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
        val enabled = imm.enabledInputMethodList.any { it.packageName == packageName }
        val current = Secure.getString(contentResolver, Secure.DEFAULT_INPUT_METHOD)?.startsWith("$packageName/") == true
        setup = if (current) Setup.CURRENT else if (enabled) Setup.ON else Setup.OFF
    }

    fun setFlag(key: String, on: Boolean) {
        flags[key] = on
        Settings.prefs(this).edit().putBoolean(key, on).apply()
        if (Engine.isReady) Engine.configure(Settings.json(this))
    }

    /** A string setting, read so the screen follows changes. */
    fun string(key: String, default: String) = strings[key] ?: Settings.prefs(this).getString(key, default)!!

    fun setString(key: String, value: String) {
        strings[key] = value
        Settings.prefs(this).edit().putString(key, value).apply()
        if (Engine.isReady) Engine.configure(Settings.json(this))
    }

    fun chooseLayout(name: String) {
        layout = name
        Settings.prefs(this).edit().putString(Settings.LAYOUT, name).apply()
        if (Engine.isReady) Engine.configure(Settings.json(this))
    }

    fun open(url: String) = startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))

    fun openKeyboardSettings() = startActivity(Intent(ACTION_INPUT_METHOD_SETTINGS))

    fun showPicker() = (getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager).showInputMethodPicker()

    @Composable
    private fun App() {
        if (onboarding) {
            BackHandler { onboarding = false }
            return Onboarding(this) {
                onboarding = false
                Settings.prefs(this).edit().putBoolean("onboardingSeen", true).apply()
            }
        }
        // The keyboard opens a page directly (dictation, when the mic needs the app first).
        var screen by rememberSaveable { mutableStateOf(intent.getStringExtra(SCREEN)?.let(Screen::valueOf) ?: Screen.HOME) }
        BackHandler(screen != Screen.HOME) { screen = Screen.valueOf(screen.parent) }
        AnimatedContent(screen, transitionSpec = {
            val forward = targetState.parent == initialState.name
            slideInHorizontally { if (forward) it else -it / 3 } togetherWith slideOutHorizontally { if (forward) -it / 3 else it }
        }, label = "screen") { shown ->
            when (shown) {
                Screen.HOME -> Home { screen = it }
                else -> Page(shown.title, onBack = { screen = Screen.valueOf(shown.parent) }, actions = {
                    if (shown == Screen.LAYOUT_EDIT) androidx.compose.material3.TextButton({
                        if (saveDraft()) screen = Screen.KHMER
                    }) { Text(t("Save")) }
                }, pinned = if (shown == Screen.THEME) ({ ThemePreview(this@SettingsActivity) }) else null) {
                    when (shown) {
                        Screen.KHMER -> khmerKeyboardPage(this@SettingsActivity) { screen = it }
                        Screen.LAYOUT_EDIT -> layoutEditorPage(this@SettingsActivity)
                        Screen.LATIN -> latinKeyboardPage(this@SettingsActivity)
                        Screen.FONT -> fontPage(this@SettingsActivity)
                        Screen.THEME -> themePage(this@SettingsActivity)
                        Screen.CLIPBOARD -> clipboardPage(this@SettingsActivity)
                        Screen.DICTATION -> dictationPage(this@SettingsActivity)
                        Screen.TYPING -> typingPage(this@SettingsActivity)
                        Screen.DEVELOPER -> developerPage(this@SettingsActivity) { screen = it }
                        Screen.DICTATION_LOG -> diagnosticLogPage(this@SettingsActivity, "Dictation log", Diagnostics.DICTATION, "Akkhara-dictation-log.txt",
                            "What the keyboard and the app did during dictation, to send when dictated text doesn’t land. Times and counts only, never what was said.")
                        Screen.TOUCH_LOG -> diagnosticLogPage(this@SettingsActivity, "Touch log", Diagnostics.SWIPE, "Akkhara-swipe-log.txt",
                            "The last swipes: how many points, how long the decode took, how many candidates. Never the words.")
                        Screen.LEARNING -> learningPage(this@SettingsActivity) { screen = it }
                        Screen.LEARNED -> learnedWordsPage(this@SettingsActivity)
                        Screen.CUSTOM -> customDictionaryPage(this@SettingsActivity)
                        else -> tipsPage()
                    }
                }
            }
        }
    }

    @Composable
    private fun Home(go: (Screen) -> Unit) {
        Surface(color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxSize()) {
            LazyColumn(
                Modifier.windowInsetsPadding(WindowInsets.safeDrawing),
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 48.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                item { Header() }
                if (setup != Setup.CURRENT) item { SetupCard() }
                item { TryCard() }
                val on = { key: String -> if (flags[key] == true) t("On") else t("Off") }
                val latin = string(Settings.LATIN_LANGUAGES, "en").split(",").filter { it.isNotEmpty() }
                    .joinToString(", ") { Settings.latinLanguageNames[it] ?: it }
                val latinLayout = latinLayouts.firstOrNull { it.first == string(Settings.LATIN_LAYOUT, "qwerty") }?.second ?: "QWERTY"
                @Suppress("UNUSED_EXPRESSION") Dictation.installs
                section("Keyboard settings", rows = listOf(
                    { LinkRow(R.drawable.ic_keyboard, "Khmer keyboard", it, subtitle = layout) { go(Screen.KHMER) } },
                    { LinkRow(R.drawable.ic_language, "Latin keyboard", it, subtitle = "$latinLayout · $latin") { go(Screen.LATIN) } },
                    { LinkRow(R.drawable.ic_font_download, "Font", it, subtitle = KhmerFonts.choices[string(Settings.FONT, "system")]) { go(Screen.FONT) } },
                    { LinkRow(R.drawable.ic_palette, "Theme", it) { go(Screen.THEME) } },
                    { LinkRow(R.drawable.ic_text_fields, "Typing", it) { go(Screen.TYPING) } },
                    { LinkRow(R.drawable.ic_menu_book, "Learning & dictionary", it) { go(Screen.LEARNING) } },
                    { LinkRow(R.drawable.ic_content_paste, "Clipboard", it, subtitle = on(Settings.CLIPBOARD)) { go(Screen.CLIPBOARD) } },
                    { LinkRow(R.drawable.ic_mic, "Dictation", it, subtitle = if (flags[Settings.DICTATION] != true) t("Off")
                        else if (Dictation.installed(this@SettingsActivity) != null) t("Voice model ready") else t("Voice model not downloaded")) { go(Screen.DICTATION) } },
                    { LinkRow(R.drawable.ic_lightbulb, "Tips", it) { go(Screen.TIPS) } },
                ))
                // Until Akkhara is the keyboard, the card at the top opens it.
                if (setup == Setup.CURRENT) section(rows = listOf({ LinkRow(R.drawable.ic_keyboard, "Getting started", it) { onboarding = true } }))
                section("About", rows = listOf(
                    { LinkRow(R.drawable.ic_policy, "Privacy policy", it) { open(PRIVACY_URL + if (L10n.khmer) "#km" else "#en") } },
                    { LinkRow(R.drawable.ic_policy, "GPL-3.0 · Source", it) { open("https://forcefidele.com/akkhara-keyboard/#source") } },
                    { LinkRow(R.drawable.ic_policy, "Khmerlang Keyboard iOS", it) { open("https://github.com/khmerlang/Khmerlang-Keyboard-IOS") } },
                    { LinkRow(R.drawable.ic_download, "Export crash report", it) { crashExporter.launch("Akkhara-crash-report.zip") } },
                    { LinkRow(R.drawable.ic_settings, "Developer", it) { go(Screen.DEVELOPER) } },
                ))
                item {
                    Column(Modifier.fillMaxWidth().padding(top = 24.dp, start = 16.dp, end = 16.dp),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        val muted = MaterialTheme.colorScheme.onSurfaceVariant
                        Text(t("Version") + " " + versionName() + " · " + buildTime(),
                            style = MaterialTheme.typography.bodyMedium, color = muted, textAlign = TextAlign.Center)
                        Text(t("Typing and dictation run on your device. Model downloads use the internet."), style = MaterialTheme.typography.bodyMedium, color = muted)
                        Text(t("Akkhara Keyboard is a fork of Khmerlang Keyboard, licensed under GPL-3.0. It builds on Khmerlang's Khmer " +
                            "word data, but its ranking, learning, correction and emoji suggestions are Akkhara Keyboard's own."),
                            style = MaterialTheme.typography.bodySmall, color = muted, textAlign = TextAlign.Center)
                    }
                }
            }
        }
    }

    private fun versionName() = packageManager.getPackageInfo(packageName, 0).let { "${it.versionName} (${it.longVersionCode})" }

    /** The APK's build date and time, displayed in the phone's locale and time zone as on iOS. */
    private fun buildTime() = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.MEDIUM)
        .format(Date(BuildConfig.BUILD_TIMESTAMP))

    /** The logo, the name, whether Akkhara is the keyboard, and the app's language. */
    @Composable
    private fun Header() {
        val colors = MaterialTheme.colorScheme
        Column(Modifier.fillMaxWidth().padding(top = 24.dp, bottom = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                AnimatedLogo(84.dp)
                Spacer(Modifier.width(16.dp))
                Column(Modifier.weight(1f)) {
                    Text(t("Akkhara Keyboard"), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold)
                    Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        val active = setup == Setup.CURRENT
                        Surface(shape = CircleShape, color = if (active) colors.primary else colors.surfaceContainerHighest, modifier = Modifier.size(22.dp)) {
                            Icon(painterResource(if (active) R.drawable.ic_check else R.drawable.ic_keyboard), null, Modifier.padding(3.dp),
                                tint = if (active) colors.onPrimary else colors.onSurfaceVariant)
                        }
                        Spacer(Modifier.width(8.dp))
                        Text(t(if (active) "Akkhara is active" else "Akkhara isn’t your keyboard yet"),
                            style = MaterialTheme.typography.labelLarge, color = if (active) colors.primary else colors.onSurfaceVariant)
                    }
                }
            }
            // The app's own language, as on iOS; the keyboard's language is its ក/A key.
            SingleChoiceSegmentedButtonRow(Modifier.padding(top = 16.dp).fillMaxWidth()) {
                listOf(false to "English", true to "ខ្មែរ").forEachIndexed { i, (khmer, name) ->
                    SegmentedButton(L10n.khmer == khmer, { L10n.set(this@SettingsActivity, khmer) },
                        SegmentedButtonDefaults.itemShape(i, 2)) { Text(name) }
                }
            }
        }
    }

    /** A field to try the keyboard in, on its own card. */
    @Composable
    private fun TryCard() {
        val colors = MaterialTheme.colorScheme
        Surface(shape = RoundedCornerShape(28.dp), color = colors.secondaryContainer, modifier = Modifier.padding(top = 16.dp)) {
            Column(Modifier.fillMaxWidth().padding(20.dp)) {
                Text(t("Try your keyboard"), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                var text by rememberSaveable { mutableStateOf("") }
                TextField(text, { text = it }, Modifier.padding(top = 16.dp).fillMaxWidth().heightIn(min = 64.dp),
                    placeholder = { Text(t("Tap to type")) }, shape = RoundedCornerShape(16.dp))
            }
        }
    }

    @OptIn(ExperimentalMaterial3ExpressiveApi::class)
    @Composable
    private fun SetupCard() {
        val colors = MaterialTheme.colorScheme
        Surface(shape = RoundedCornerShape(28.dp), color = colors.primaryContainer, modifier = Modifier.padding(top = 16.dp)) {
            Column(Modifier.fillMaxWidth().padding(20.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Surface(shape = MaterialShapes.SoftBurst.toShape(), color = colors.primary, modifier = Modifier.size(48.dp)) {
                        Icon(painterResource(R.drawable.ic_keyboard), null, Modifier.padding(12.dp), tint = colors.onPrimary)
                    }
                    Spacer(Modifier.width(16.dp))
                    Column {
                        Text(t("Getting started"), style = MaterialTheme.typography.titleLarge)
                        Text(t(if (setup == Setup.ON) "Switch to Akkhara to start typing." else "Enable Akkhara, then select it."),
                            style = MaterialTheme.typography.bodyMedium)
                    }
                }
                Row(Modifier.padding(top = 20.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    val step: @Composable (String, Boolean, () -> Unit) -> Unit = { label, now, action ->
                        if (now) Button(onClick = action, modifier = Modifier.weight(1f), shapes = ButtonDefaults.shapes()) { Text(t(label)) }
                        else FilledTonalButton(onClick = action, modifier = Modifier.weight(1f), enabled = false, shapes = ButtonDefaults.shapes()) {
                            if (setup != Setup.OFF && label.startsWith("1")) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(18.dp))
                            Text(t(label))
                        }
                    }
                    step("1. Turn on", setup == Setup.OFF) { openKeyboardSettings() }
                    step("2. Select", setup == Setup.ON) { showPicker() }
                }
                androidx.compose.material3.TextButton({ onboarding = true }, Modifier.padding(top = 4.dp)) { Text(t("Show me how")) }
            }
        }
    }

    companion object {
        /** An intent extra: the page to open on. */
        const val SCREEN = "screen"
        const val PRIVACY_URL = "https://forcefidele.com/akkhara-keyboard/privacy.html"
    }
}

// MARK: - Building blocks shared by the pages

/** A settings page: a large title that collapses as the list scrolls, and a back button. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun Page(title: String, onBack: () -> Unit, actions: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit = {},
         pinned: (@Composable () -> Unit)? = null, content: LazyListScope.() -> Unit) {
    val scroll = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    val colors = MaterialTheme.colorScheme
    Scaffold(
        modifier = Modifier.imePadding().nestedScroll(scroll.nestedScrollConnection),
        topBar = {
          Column(Modifier.background(colors.surfaceContainer)) {
            LargeFlexibleTopAppBar(
                title = { Text(t(title)) },
                navigationIcon = { IconButton(onBack) { Icon(painterResource(R.drawable.ic_arrow_back), "Back") } },
                actions = actions,
                scrollBehavior = scroll,
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.surfaceContainer,
                    scrolledContainerColor = colors.surfaceContainer),
            )
            pinned?.invoke()
          }
        },
        containerColor = colors.surfaceContainer,
    ) { padding ->
        LazyColumn(
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = padding.calculateTopPadding(),
                bottom = padding.calculateBottomPadding() + 24.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
            content = content,
        )
    }
}

/**
 * A section as on iOS: a header, rows grouped into one rounded block (large
 * corners at its ends, small ones between), and a footer explaining them.
 */
fun LazyListScope.section(header: String? = null, footer: String? = null,
                          rows: List<@Composable (Shape) -> Unit> = emptyList(), extra: (LazyListScope.() -> Unit)? = null) {
    item {
        if (header != null) Text(t(header), Modifier.padding(start = 16.dp, top = 28.dp, bottom = 10.dp),
            style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
        else Spacer(Modifier.padding(top = 20.dp))
    }
    // One lazy item per section: a row shown or hidden (a tip under a switch) then can't shift the
    // later sections' items to other indices, where a tap mid-change toggled the wrong switch.
    if (rows.isNotEmpty()) item {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            rows.forEachIndexed { i, row ->
                val top = if (i == 0) 24.dp else 6.dp
                val bottom = if (i == rows.lastIndex) 24.dp else 6.dp
                row(RoundedCornerShape(top, top, bottom, bottom))
            }
        }
    }
    extra?.invoke(this)
    if (footer != null) item {
        Text(t(footer), Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
fun Cell(shape: Shape, selected: Boolean = false, content: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(shape = shape, color = if (selected) colors.secondaryContainer else colors.surfaceBright) { content() }
}

private val clear @Composable get() = ListItemDefaults.colors(containerColor = Color.Transparent)

@Composable
fun SwitchRow(title: String, checked: Boolean, shape: Shape, detail: String? = null,
              leading: (@Composable () -> Unit)? = null, onChange: (Boolean) -> Unit) = Cell(shape) {
    ListItem(
        headlineContent = { Text(t(title)) },
        leadingContent = leading,
        supportingContent = detail?.let { { Text(it) } },
        trailingContent = {
            Switch(checked, null, thumbContent = if (checked) {
                { Icon(painterResource(R.drawable.ic_check), null, Modifier.size(SwitchDefaults.IconSize)) }
            } else null)
        },
        colors = clear,
        modifier = Modifier.toggleable(checked, role = Role.Switch, onValueChange = onChange),
    )
}

@Composable
fun LinkRow(icon: Int, title: String, shape: Shape, value: String? = null, subtitle: String? = null,
            onClick: (() -> Unit)? = null) = Cell(shape) {
    ListItem(
        headlineContent = { Text(t(title)) },
        supportingContent = subtitle?.let { { Text(it) } },
        leadingContent = { Icon(painterResource(icon), null, tint = MaterialTheme.colorScheme.primary) },
        trailingContent = when {
            value != null -> { { Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant) } }
            onClick != null -> { { Icon(painterResource(R.drawable.ic_chevron_right), null) } }
            else -> null
        },
        colors = clear,
        modifier = if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier,
    )
}

/**
 * The grip that drags row `index` of `count` to another place, a row at a time; `rowHeight` is the row's in
 * pixels. The rows are placed by position, so the finger stays on this grip while the row's content moves on.
 */
@Composable
fun DragHandle(index: Int, count: Int, rowHeight: () -> Int, onMove: (from: Int, to: Int) -> Unit) {
    val move by rememberUpdatedState(onMove)
    val size by rememberUpdatedState(count)
    val view = LocalView.current
    val up = t("Move up")
    val down = t("Move down")
    Icon(painterResource(R.drawable.ic_drag_handle), t("Reorder"), Modifier
        .semantics {
            customActions = listOfNotNull(
                if (index > 0) CustomAccessibilityAction(up) { move(index, index - 1); true } else null,
                if (index < count - 1) CustomAccessibilityAction(down) { move(index, index + 1); true } else null,
            )
        }
        .pointerInput(index) {
            var at = index
            var travel = 0f
            detectVerticalDragGestures(onDragStart = { at = index; travel = 0f }) { change, dy ->
                change.consume()
                travel += dy
                val height = rowHeight()
                val step = if (travel > height / 2) 1 else if (travel < -height / 2) -1 else 0
                if (height > 0 && step != 0 && at + step in 0 until size) {
                    move(at, at + step)
                    at += step
                    travel -= step * height
                    view.performHapticFeedback(android.view.HapticFeedbackConstants.CLOCK_TICK)
                }
            }
        }
        .size(48.dp).padding(12.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
fun RadioRow(title: String, selected: Boolean, shape: Shape, onClick: () -> Unit) = Cell(shape, selected) {
    ListItem(
        headlineContent = { Text(title) },
        leadingContent = { RadioButton(selected, null) },
        colors = clear,
        modifier = Modifier.selectable(selected, role = Role.RadioButton, onClick = onClick),
    )
}

@Composable
fun ActionRow(title: String, shape: Shape, destructive: Boolean = false, onClick: () -> Unit) = Cell(shape) {
    ListItem(
        headlineContent = { Text(t(title), color = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary) },
        colors = clear,
        modifier = Modifier.clickable(onClick = onClick),
    )
}
