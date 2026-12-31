//
//  KeyboardLayoutsView.swift
//  AkkharaKeyboard
//
//  Pick the Khmer layout, build your own, and import / export layouts as JSON
//  files. Stored in the App Group; the keyboard picks the change up the next
//  time it appears.
//

import SwiftUI
import UniformTypeIdentifiers

struct KeyboardLayoutsView: View {
    @State private var selectedName = SharedStore.selectedLayoutName
    @State private var customLayouts = SharedStore.customLayouts
    @State private var holdDots = SharedStore.holdDotsEnabled
    @State private var subscriptFlicks = SharedStore.subscriptFlicksEnabled
    /// The layout open in the editor, and the name it had (nil for a new one).
    @State private var editing: (layout: KhmerLayout, originalName: String?)?
    @State private var isImporting = false
    @State private var failure: (title: LocalizedStringKey, message: String)?
    /// A written-out layout file waiting in the share sheet.
    @State private var exportURL: URL?

    private var allLayouts: [KhmerLayout] { KhmerLayout.builtIns + customLayouts }

    private var selected: KhmerLayout {
        allLayouts.first { $0.name == selectedName } ?? .default
    }

    var body: some View {
        List {
            Section {
                LayoutPreview(layout: selected, holdDots: holdDots)
                    .padding(.vertical, 4)
            }

            Section {
                Toggle("Show dots on keys with more characters", isOn: $holdDots)
                    .onChange(of: holdDots) { value in SharedStore.holdDotsEnabled = value }
                TipRow("Touch and hold a key to type its secondary symbol. A dot on a key means it holds more, such as ៀ on ផ.", "hand.tap", .longPress)
            } footer: {
                Text("A dot marks a key that holds more characters than the one in its corner, such as ៀ on ផ. Touch and hold the key to see them.")
            }

            Section("Built-in") {
                ForEach(KhmerLayout.builtIns) { row($0, custom: false) }
            }

            if selected.name == KhmerLayout.khmerism.name {
                Section("Khmerism layout") {
                    TipRow("ំ and ់ sit beside the space bar. Flick ំ down to type ។.", "space", .khmerismStop)
                    TipRow("Flick a top-row letter down to type its digit, such as ១ on ហ.", "number", .khmerismDigit)
                    TipRow("Hold ៉ to get the mark that suits the letter before it, such as ៏ after ក.", "hand.point.up.left", .khmerismDiacritic)
                }
            }

            Section {
                ForEach(customLayouts) { row($0, custom: true) }
                    .onDelete { offsets in
                        customLayouts.remove(atOffsets: offsets)
                        save()
                    }
                Button {
                    editing = (copy(of: selected), nil)
                } label: {
                    Label("New layout", systemImage: "plus.circle.fill")
                }
                Button {
                    isImporting = true
                } label: {
                    Label("Import from file", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("My layouts")
            } footer: {
                Text("A new layout starts as a copy of the selected one. Touch and hold a layout to edit, duplicate or export it. Changes apply the next time the keyboard opens.")
            }

            Section {
                Toggle("Flick up for a subscript", isOn: $subscriptFlicks)
                    .onChange(of: subscriptFlicks) { value in SharedStore.subscriptFlicksEnabled = value }
                TipRow("Flick a consonant up to type its subscript, such as ្រ.", "arrow.up", .flick)
                TipRow("Flick a consonant down to type its shifted character, such as គ on ក.", "arrow.down", .flickDown)
            }
        }
        .navigationTitle("Khmer keyboard")
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let editing {
                LayoutEditorView(layout: editing.layout,
                                 takenNames: Set(allLayouts.map(\.name)).subtracting([editing.originalName].compactMap { $0 }),
                                 onSave: { commitEdit($0, originalName: editing.originalName) })
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            importLayout(result)
        }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let exportURL {
                ActivityView(url: exportURL) { self.exportURL = nil }
                    .presentationDetents([.medium, .large])
            }
        }
        .alert(failure?.title ?? "", isPresented: Binding(get: { failure != nil },
                                                          set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure?.message ?? "")
        }
    }

    private func row(_ layout: KhmerLayout, custom: Bool) -> some View {
        Button {
            selectedName = layout.name
            SharedStore.selectedLayoutName = layout.name
        } label: {
            HStack {
                Text(verbatim: layout.name).foregroundStyle(Color.primary)
                Spacer()
                if layout.name == selected.name {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
        }
        .contextMenu {
            if custom {
                Button {
                    editing = (layout, layout.name)
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
            }
            Button {
                editing = (copy(of: layout), nil)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            // Not ShareLink: its share sheet does not appear from a context menu.
            Button {
                exportLayout(layout)
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            if custom {
                Button(role: .destructive) {
                    customLayouts.removeAll { $0.name == layout.name }
                    save()
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    // MARK: - Actions

    /// `name` with a number appended until no layout uses it.
    private func uniqueName(_ name: String) -> String {
        let taken = Set(allLayouts.map(\.name))
        var candidate = name
        var n = 2
        while taken.contains(candidate) {
            candidate = "\(name) \(n)"
            n += 1
        }
        return candidate
    }

    private func copy(of layout: KhmerLayout) -> KhmerLayout {
        KhmerLayout(name: uniqueName(layout.name), rows: layout.rows, bottomKeys: layout.bottomKeys)
    }

    private func commitEdit(_ layout: KhmerLayout, originalName: String?) {
        if let originalName, let index = customLayouts.firstIndex(where: { $0.name == originalName }) {
            customLayouts[index] = layout
            if selectedName == originalName { selectedName = layout.name }
        } else {
            customLayouts.append(layout)
            selectedName = layout.name
        }
        editing = nil
        save()
    }

    private func importLayout(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            var layout = try KhmerLayout.decode(Data(contentsOf: url))
            layout.name = uniqueName(layout.name)
            customLayouts.append(layout)
            save()
        } catch {
            failure = ("Couldn’t import layout", error.localizedDescription)
        }
    }

    /// Writes `<name>.json` to the temporary directory for the share sheet.
    private func exportLayout(_ layout: KhmerLayout) {
        do {
            let safeName = layout.name.replacingOccurrences(of: "/", with: "-")
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(safeName).appendingPathExtension("json")
            try layout.encoded().write(to: url, options: .atomic)
            exportURL = url
        } catch {
            failure = ("Couldn’t export layout", error.localizedDescription)
        }
    }

    /// Writes both, since deleting or renaming can change what is selected.
    private func save() {
        SharedStore.customLayouts = customLayouts
        if !allLayouts.contains(where: { $0.name == selectedName }) {
            selectedName = KhmerLayout.default.name
        }
        SharedStore.selectedLayoutName = selectedName
    }
}

/// The system share sheet (AirDrop, Messages, Save to Files, …).
struct ActivityView: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Preview

/// The whole alphabet page drawn small, keys at their real proportions.
struct LayoutPreview: View {
    let layout: KhmerLayout
    var holdDots = SharedStore.holdDotsEnabled

    var body: some View {
        GridPreview(grid: KeyboardLayouts.khmerAlphabet(layout, shifted: false), holdDots: holdDots)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: layout.name))
    }
}

/// A keyboard page drawn small. `pressed` marks the key under a drawn finger,
/// which `finger` can drag away from the key's centre (the Tips animations).
struct GridPreview: View {
    let grid: KeyboardGrid
    var rowHeight: CGFloat = 36
    var pressed: (Key) -> Bool = { _ in false }
    /// Dots on keys that hold more characters, as the keyboard draws them.
    var holdDots = true
    var finger: CGSize = .zero
    /// Letters to swipe across, and how far along the swipe is (0...1).
    var swipe: (letters: [String], progress: Double)? = nil

    /// Where the key labelled `label` is centred, in 100-wide row units by points.
    private func center(of label: String) -> CGPoint? {
        for r in grid.indices {
            let total = grid[r].reduce(0) { $0 + $1.gapBefore + $1.width + $1.gapAfter }
            var x = (100 - total) / 2
            for key in grid[r] {
                x += key.gapBefore
                if key.label == label {
                    return CGPoint(x: x + key.width / 2, y: CGFloat(r) * (rowHeight + 4) + rowHeight / 2)
                }
                x += key.width + key.gapAfter
            }
        }
        return nil
    }

    var body: some View {
        GeometryReader { geo in
            let unit = geo.size.width / 100
            VStack(spacing: 4) {
                ForEach(grid.indices, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(grid[r].indices, id: \.self) { k in
                            let key = grid[r][k]
                            if key.gapBefore > 0 { Color.clear.frame(width: key.gapBefore * unit) }
                            cap(key, down: pressed(key)).frame(width: key.width * unit, height: rowHeight)
                            if key.gapAfter > 0 { Color.clear.frame(width: key.gapAfter * unit) }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .overlay { swipeTrail(unit: unit) }
        }
        .frame(height: CGFloat(grid.count) * (rowHeight + 4) - 4)
    }

    @ViewBuilder
    private func swipeTrail(unit: CGFloat) -> some View {
        if let swipe, swipe.progress > 0 {
            let points = swipe.letters.compactMap { center(of: $0) }.map { CGPoint(x: $0.x * unit, y: $0.y) }
            // Walk the polyline until `progress` of its length is drawn.
            let lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
            let target = lengths.reduce(0, +) * swipe.progress
            let path = Path { path in
                guard let first = points.first else { return }
                path.move(to: first)
                var left = target
                for (i, length) in lengths.enumerated() {
                    let a = points[i], b = points[i + 1]
                    let t = min(left / max(length, 1), 1)
                    path.addLine(to: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                    left -= length
                    if left <= 0 { break }
                }
            }
            path.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            if let head = path.currentPoint {
                Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).position(head)
            }
        }
    }

    @ViewBuilder
    private func cap(_ key: Key, down: Bool) -> some View {
        Group {
            if let icon = key.icon {
                // The keyboard draws its own grin; at this size the SF face reads the same.
                Image(systemName: icon == Key.grinningFaceIcon ? "face.smiling" : icon)
            } else {
                Text(verbatim: key.label).minimumScaleFactor(0.5)
            }
        }
        .font(.system(size: 16 * key.fontScale))
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 5)
            .fill(key.isSpecial ? Color(.tertiarySystemFill) : Color(.secondarySystemFill)))
        .overlay(alignment: .bottomTrailing) {
            if holdDots, key.holdsMoreCharacters {
                Circle().fill(Color.secondary).frame(width: 3, height: 3).padding(3)
            }
        }
        .padding(1.5)
        .scaleEffect(down ? 0.9 : 1)
        .overlay {
            Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26)
                .offset(finger).opacity(down ? 1 : 0)
        }
        .zIndex(down ? 1 : 0)
    }
}

// MARK: - Editor

struct LayoutEditorView: View {
    /// One key as the user types it: alternates as space-separated text.
    private struct DraftKey: Identifiable {
        let id = UUID()
        var label: String
        var shift: String
        var alternates: String

        init(_ spec: KhmerLayout.KeySpec = .init(label: "")) {
            label = spec.label
            shift = spec.shift ?? ""
            alternates = (spec.alternates ?? []).joined(separator: " ")
        }

        var spec: KhmerLayout.KeySpec {
            let trim = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
            let alts = alternates.split(whereSeparator: \.isWhitespace).map(String.init)
            return .init(label: trim(label),
                         shift: trim(shift).isEmpty ? nil : trim(shift),
                         alternates: alts.isEmpty ? nil : alts)
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var rows: [[DraftKey]]
    @State private var bottomKeys: [DraftKey]
    /// The digit row the toggle puts back: the layout's own, or the last one
    /// switched off, so turning it off and on loses nothing.
    @State private var digitRow: [DraftKey]
    private let takenNames: Set<String>
    private let onSave: (KhmerLayout) -> Void

    init(layout: KhmerLayout, takenNames: Set<String>, onSave: @escaping (KhmerLayout) -> Void) {
        _name = State(initialValue: layout.name)
        _rows = State(initialValue: layout.rows.map { $0.map(DraftKey.init) })
        _bottomKeys = State(initialValue: layout.spaceBarKeys.map(DraftKey.init))
        let digits = layout.hasDigitRow ? layout.rows[0] : layout.withDigitRow.rows[0]
        _digitRow = State(initialValue: digits.map(DraftKey.init))
        self.takenNames = takenNames
        self.onSave = onSave
    }

    private var hasDigitRow: Bool { rows.count == 4 }

    private var result: KhmerLayout {
        let spaceBar = bottomKeys.map(\.spec)
        return KhmerLayout(name: name.trimmingCharacters(in: .whitespaces), rows: rows.map { $0.map(\.spec) },
                           bottomKeys: spaceBar == KhmerLayout.defaultBottomKeys ? nil : spaceBar)
    }

    /// Why Save is disabled, or nil when the layout is usable.
    private var problem: String? {
        if takenNames.contains(result.name) {
            return String(localized: "Another layout already uses this name.")
        }
        do { try result.validate(); return nil } catch { return error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Layout name", text: $name)
                    Toggle("Digit row", isOn: Binding(get: { hasDigitRow }, set: { on in
                        if on {
                            rows.insert(digitRow, at: 0)
                        } else {
                            digitRow = rows.removeFirst()
                        }
                    }))
                    LayoutPreview(layout: result).padding(.vertical, 4)
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) }
                }

                ForEach(rows.indices, id: \.self) { r in
                    Section {
                        ForEach($rows[r]) { $key in keyFields($key) }
                        .onDelete { rows[r].remove(atOffsets: $0) }
                        .onMove { rows[r].move(fromOffsets: $0, toOffset: $1) }
                        Button {
                            rows[r].append(DraftKey())
                        } label: {
                            Label("Add key", systemImage: "plus")
                        }
                        .disabled(rows[r].count >= (r == rows.count - 1 ? KhmerLayout.maxKeysPerRow - 2 : KhmerLayout.maxKeysPerRow))
                    } header: {
                        if hasDigitRow && r == 0 { Text("Digit row") } else { Text("Row \(r + 1)") }
                    } footer: {
                        if r == rows.count - 1 { Text("The last row sits between shift and delete.") }
                    }
                }

                Section {
                    ForEach($bottomKeys) { $key in keyFields($key) }
                        .onDelete { bottomKeys.remove(atOffsets: $0) }
                        .onMove { bottomKeys.move(fromOffsets: $0, toOffset: $1) }
                    Button {
                        bottomKeys.append(DraftKey())
                    } label: {
                        Label("Add key", systemImage: "plus")
                    }
                    .disabled(bottomKeys.count >= 2)
                } header: {
                    Text("Beside the space bar")
                } footer: {
                    Text("Up to 2 keys between space and return. With none, the space bar gets wider.")
                }

                Section {
                } footer: {
                    Text("“Key” is typed on tap. “Shift” appears on the shift page and is typed by flicking or holding the key. “Hold” adds more characters, separated by spaces, to the hold popup. Tap Edit to reorder keys.")
                }
            }
            .navigationTitle("Edit Layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(result) }
                        .disabled(problem != nil)
                }
                ToolbarItem(placement: .bottomBar) {
                    EditButton()
                }
            }
        }
    }
}

extension LayoutEditorView {
    private func keyFields(_ key: Binding<DraftKey>) -> some View {
        HStack {
            TextField("Key", text: key.label)
                .frame(width: 56)
            TextField("Shift", text: key.shift)
                .frame(width: 56)
            TextField("Hold", text: key.alternates)
        }
        .font(.body)
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }
}

#Preview {
    NavigationStack {
        KeyboardLayoutsView()
    }
}
