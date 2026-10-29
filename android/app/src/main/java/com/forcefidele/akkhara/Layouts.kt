package com.forcefidele.akkhara

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.toMutableStateList
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import org.json.JSONArray
import org.json.JSONObject

/** One key as the user types it, alternates as space-separated text (iOS: LayoutEditorView.DraftKey). */
class DraftKey(label: String = "", shift: String = "", hold: String = "") {
    var label by mutableStateOf(label)
    var shift by mutableStateOf(shift)
    var hold by mutableStateOf(hold)

    val spec get() = Triple(label.trim(), shift.trim(), hold.split(Regex("\\s+")).filter { it.isNotEmpty() })

    fun json(): JSONObject = JSONObject().put("label", spec.first).apply {
        if (spec.second.isNotEmpty()) put("shift", spec.second)
        if (spec.third.isNotEmpty()) put("alternates", JSONArray(spec.third))
    }

    companion object {
        fun of(key: JSONObject) = DraftKey(key.getString("label"), key.optString("shift", ""),
            key.optJSONArray("alternates")?.strings()?.joinToString(" ") ?: "")

        fun list(keys: JSONArray) = List(keys.length()) { of(keys.getJSONObject(it)) }
    }
}

/** A layout in the editor, and the name it had (null for a new one). */
class LayoutDraft(val originalName: String?, name: String, rows: List<List<DraftKey>>, bottom: List<DraftKey>,
                  var digitRow: List<DraftKey>, private val defaultBottom: List<DraftKey>) {
    var name by mutableStateOf(name)
    val rows = rows.map { it.toMutableStateList() }.toMutableStateList()
    val bottom = bottom.toMutableStateList()
    val hasDigitRow get() = rows.size == 4

    fun json(): JSONObject = JSONObject().put("name", name.trim())
        .put("rows", JSONArray(rows.map { row -> JSONArray(row.map { it.json() }) })).apply {
            // The default keys beside space are left out, so the layout follows them.
            if (bottom.map { it.spec } != defaultBottom.map { it.spec }) put("bottomKeys", JSONArray(bottom.map { it.json() }))
        }

    companion object {
        /** `name`'s layout to edit, as `newName` when it's a copy. */
        fun of(name: String, newName: String? = null): LayoutDraft {
            val reply = Engine.call("layoutDraft", "word" to name)
            val layout = reply.getJSONObject("layout")
            val rows = layout.getJSONArray("rows")
            return LayoutDraft(if (newName == null) name else null, newName ?: layout.getString("name"),
                List(rows.length()) { DraftKey.list(rows.getJSONArray(it)) }, DraftKey.list(reply.getJSONArray("spaceBarKeys")),
                DraftKey.list(reply.getJSONArray("digitRow")), DraftKey.list(reply.getJSONArray("defaultBottomKeys")))
        }
    }
}

/** The user's own layouts, as the engine's KhmerLayout JSON. */
fun SettingsActivity.customLayouts(): List<JSONObject> =
    JSONArray(string(Settings.CUSTOM_LAYOUTS, "[]")).let { list -> List(list.length()) { list.getJSONObject(it) } }

fun SettingsActivity.saveCustomLayouts(layouts: List<JSONObject>) {
    setString(Settings.CUSTOM_LAYOUTS, JSONArray(layouts).toString())
    // Deleting or renaming can take the selection with it.
    if (layout !in layouts.map { it.getString("name") } + this.layouts) chooseLayout("NiDA")
}

/** `name` with a number added until no layout uses it. */
fun SettingsActivity.uniqueLayoutName(name: String): String {
    val taken = layouts + customLayouts().map { it.getString("name") }
    var candidate = name
    var n = 2
    while (candidate in taken) candidate = "$name ${n++}"
    return candidate
}

/** The Khmer keyboard: a preview, the built-in layouts and the user's own (iOS: KeyboardLayoutsView). */
fun LazyListScope.khmerKeyboardPage(app: SettingsActivity, go: (SettingsActivity.Screen) -> Unit) {
    val custom = app.customLayouts()
    fun edit(draft: LayoutDraft) { app.draft = draft; go(SettingsActivity.Screen.LAYOUT_EDIT) }
    item {
        val grid = remember(app.layout, custom.toString()) { engineGrid("khmer", "normal") }
        Surface(shape = RoundedCornerShape(24.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh, modifier = Modifier.padding(top = 8.dp)) {
            Box(Modifier.padding(8.dp)) { GridPreview(grid, { false }, androidx.compose.ui.geometry.Offset.Zero) }
        }
    }
    section(
        footer = "A dot marks a key that holds more characters than the one in its corner, such as ៀ on ផ. Touch and hold the key to see them.",
        rows = listOf(
            { SwitchRow("Show dots on keys with more characters", app.flags[Settings.HOLD_DOTS] == true, it) { on -> app.setFlag(Settings.HOLD_DOTS, on) } },
            { TipRow(Tip.LONG_PRESS, it) },
        ),
    )
    section("Built-in", rows = app.layouts.map { name ->
        { shape -> LayoutRow(app, name, shape, custom = false, onEdit = {}, onDuplicate = { edit(LayoutDraft.of(name, app.uniqueLayoutName(name))) }) }
    })
    section(
        "My layouts",
        footer = "A new layout starts as a copy of the selected one. Touch and hold a layout to edit, duplicate or export it. Changes apply the next time the keyboard opens.",
        rows = custom.map { layout ->
            val name = layout.getString("name")
            val row: @Composable (Shape) -> Unit = { shape ->
                LayoutRow(app, name, shape, custom = true, onEdit = { edit(LayoutDraft.of(name)) },
                    onDuplicate = { edit(LayoutDraft.of(name, app.uniqueLayoutName(name))) },
                    onDelete = { app.saveCustomLayouts(custom.filter { it.getString("name") != name }) })
            }
            row
        } + listOf<@Composable (Shape) -> Unit>(
            { LinkRow(R.drawable.ic_add, "New layout", it) { edit(LayoutDraft.of(app.layout, app.uniqueLayoutName(app.layout))) } },
            { LinkRow(R.drawable.ic_download, "Import from file", it) { app.importLayout() } },
        ),
    )
    section(
        footer = "Flick a consonant up for its subscript, or down for the character above it on the key. Changes apply the next time the keyboard opens.",
        rows = listOf(
            { SwitchRow("Flick up for a subscript", app.flags[Settings.SUBSCRIPT_FLICKS] == true, it) { on -> app.setFlag(Settings.SUBSCRIPT_FLICKS, on) } },
            { TipRow(Tip.FLICK, it) },
            { TipRow(Tip.FLICK_DOWN, it) },
        ),
    )
}

/** A layout to choose, with its menu: edit (the user's own), duplicate, export, delete. */
@Composable
private fun LayoutRow(app: SettingsActivity, name: String, shape: Shape, custom: Boolean, onEdit: () -> Unit,
                      onDuplicate: () -> Unit, onDelete: () -> Unit = {}) = Cell(shape, name == app.layout) {
    var menu by remember { mutableStateOf(false) }
    ListItem(
        headlineContent = { Text(name) },
        leadingContent = { RadioButton(name == app.layout, null) },
        trailingContent = {
            Box {
                IconButton({ menu = true }) { Icon(painterResource(R.drawable.ic_more_vert), t("More")) }
                DropdownMenu(menu, { menu = false }) {
                    fun item(label: String, icon: Int, action: () -> Unit) = @Composable {
                        DropdownMenuItem({ Text(t(label)) }, { menu = false; action() }, leadingIcon = { Icon(painterResource(icon), null) })
                    }
                    if (custom) item("Edit", R.drawable.ic_edit, onEdit)()
                    item("Duplicate", R.drawable.ic_content_copy, onDuplicate)()
                    item("Export", R.drawable.ic_upload) { app.exportLayout(name) }()
                    if (custom) item("Delete", R.drawable.ic_delete, onDelete)()
                }
            }
        },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        modifier = Modifier.selectable(name == app.layout, role = Role.RadioButton) { app.chooseLayout(name) },
    )
}

/** The layout editor (iOS: LayoutEditorView): name, digit row, each row's keys and the keys beside space. */
fun LazyListScope.layoutEditorPage(app: SettingsActivity) {
    val draft = app.draft ?: return
    val json = draft.json()
    val check = Engine.call("checkLayout", "text" to json.toString())
    val taken = app.layouts + app.customLayouts().map { it.getString("name") } - setOfNotNull(draft.originalName)
    val problem = if (draft.name.trim() in taken) t("Another layout already uses this name.") else check.optString("error").ifEmpty { null }?.let(::t)
    section(footer = problem, rows = listOf<@Composable (Shape) -> Unit>(
        { shape ->
            Cell(shape) {
                OutlinedTextField(draft.name, { draft.name = it }, Modifier.fillMaxWidth().padding(16.dp),
                    label = { Text(t("Layout name")) }, singleLine = true)
            }
        },
        { SwitchRow("Digit row", draft.hasDigitRow, it) { on ->
            if (on) draft.rows.add(0, draft.digitRow.toMutableStateList()) else draft.digitRow = draft.rows.removeAt(0).toList()
        } },
        { shape ->
            Surface(shape = shape, color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                val grid = check.optJSONArray("grid")?.let(::gridOf).orEmpty()
                Box(Modifier.padding(8.dp)) { GridPreview(grid, { false }, androidx.compose.ui.geometry.Offset.Zero) }
            }
        },
    ))
    draft.rows.forEachIndexed { r, keys ->
        val last = r == draft.rows.lastIndex
        val limit = if (last) 10 else 12
        section(
            if (draft.hasDigitRow && r == 0) "Digit row" else "${t("Row")} ${r + 1}",
            footer = if (last) "The last row sits between shift and delete." else null,
            rows = keys.mapIndexed<DraftKey, @Composable (Shape) -> Unit> { i, key -> { shape -> KeyFields(key, shape, { keys.removeAt(i) }, if (i > 0) ({ keys.add(i - 1, keys.removeAt(i)) }) else null) } } +
                listOf<@Composable (Shape) -> Unit> { shape -> if (keys.size < limit) LinkRow(R.drawable.ic_add, "Add key", shape) { keys.add(DraftKey()) } },
        )
    }
    section(
        "Beside the space bar",
        footer = "Up to 2 keys between space and return. With none, the space bar gets wider.",
        rows = draft.bottom.mapIndexed<DraftKey, @Composable (Shape) -> Unit> { i, key -> { shape -> KeyFields(key, shape, { draft.bottom.removeAt(i) }, null) } } +
            listOf<@Composable (Shape) -> Unit> { shape -> if (draft.bottom.size < 2) LinkRow(R.drawable.ic_add, "Add key", shape) { draft.bottom.add(DraftKey()) } },
    )
    section(footer = "“Key” is typed on tap. “Shift” appears on the shift page and is typed by flicking or holding the key. “Hold” adds more characters, separated by spaces, to the hold popup.")
}

/** Whether the draft can be saved, and saving it: replacing the layout it was, or added and chosen. */
fun SettingsActivity.saveDraft(): Boolean {
    val draft = draft ?: return false
    val check = Engine.call("checkLayout", "text" to draft.json().toString())
    val taken = layouts + customLayouts().map { it.getString("name") } - setOfNotNull(draft.originalName)
    if (check.has("error") || draft.name.trim() in taken) return false
    val layout = check.getJSONObject("layout")
    val others = customLayouts()
    val index = others.indexOfFirst { it.getString("name") == draft.originalName }
    saveCustomLayouts(if (index >= 0) others.toMutableList().apply { set(index, layout) } else others + layout)
    if (draft.originalName == null || this.layout == draft.originalName) chooseLayout(layout.getString("name"))
    return true
}

@Composable
private fun KeyFields(key: DraftKey, shape: Shape, onDelete: () -> Unit, onMoveUp: (() -> Unit)?) = Cell(shape) {
    Row(Modifier.padding(start = 12.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        OutlinedTextField(key.label, { key.label = it }, Modifier.width(72.dp), label = { Text(t("Key")) }, singleLine = true)
        OutlinedTextField(key.shift, { key.shift = it }, Modifier.width(72.dp), label = { Text(t("Shift")) }, singleLine = true)
        OutlinedTextField(key.hold, { key.hold = it }, Modifier.weight(1f), label = { Text(t("Hold")) }, singleLine = true)
        Column {
            onMoveUp?.let { IconButton(it) { Icon(painterResource(R.drawable.ic_arrow_upward), t("Move up")) } }
            IconButton(onDelete) { Icon(painterResource(R.drawable.ic_close), t("Delete")) }
        }
    }
}
