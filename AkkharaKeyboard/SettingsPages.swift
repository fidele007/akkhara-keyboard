//
//  SettingsPages.swift
//  AkkharaKeyboard
//
//  The container app's settings, one page per group, opened from the home
//  screen like the rows of iOS's own Settings app.
//

import SwiftUI
import UniformTypeIdentifiers

struct FontSettingsView: View {
    @State private var keyboardFont =
        KeyboardFont(rawValue: SharedStore.keyboardFontRaw) ?? .system

    var body: some View {
        List {
            Section {
                Picker("Khmer font", selection: $keyboardFont) {
                    ForEach(KeyboardFont.allCases, id: \.self) { font in
                        Text(font.displayName).tag(font)
                    }
                }
                .onChange(of: keyboardFont) { value in
                    SharedStore.keyboardFontRaw = value.rawValue
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Preview")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(verbatim: "ជាតិ សាសនា ព្រះមហាក្សត្រ")
                        .font(Font(keyboardFont.font(for: "ភាសាខ្មែរ", size: 24)))
                }
                .padding(.vertical, 2)
            } footer: {
                Text("Applies to Khmer letters on the keys and in suggestions; text you type keeps each app's font. Changes apply the next time the keyboard opens.")
            }
        }
        .navigationTitle("Font")
    }
}

/// The keyboard's colours: a live preview, a row of presets and red/green/blue
/// sliders, for the keys or for the background behind them. Stored in the App
/// Group; the keyboard repaints the next time it opens.
struct KeyColorView: View {
    private enum Target: String, CaseIterable { case keys = "Keys", background = "Background" }
    @State private var target = Target.keys
    @State private var keys = SharedStore.keyColor
    @State private var plate = SharedStore.plateColor
    private static let presets = [0xFFFFFF, 0xF2C94C, 0xF2994A, 0xEB5757, 0xBB6BD9, 0x2F80ED, 0x27AE60, 0x333333]
    private static let systemKeys = 0xFFFFFF, systemPlate = 0xDFDFE5

    private var current: Int? { target == .keys ? keys : plate }
    private func store(_ value: Int?) {
        if target == .keys { keys = value; SharedStore.keyColor = value } else { plate = value; SharedStore.plateColor = value }
    }
    private func channel(_ shift: Int) -> Binding<Double> {
        let fallback = target == .keys ? Self.systemKeys : Self.systemPlate
        return Binding(get: { Double(((current ?? fallback) >> shift) & 0xFF) },
                       set: { value in store(((current ?? fallback) & ~(0xFF << shift)) | Int(value) << shift) })
    }
    static func color(_ value: Int) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
    private static func textColor(on value: Int) -> Color {
        let luminance = 0.299 * Double((value >> 16) & 0xFF) + 0.587 * Double((value >> 8) & 0xFF) + 0.114 * Double(value & 0xFF)
        return luminance > 150 ? .black : .white
    }

    var body: some View {
        let keyValue = keys ?? Self.systemKeys, plateValue = plate ?? Self.systemPlate
        List {
            Section {
                HStack(spacing: 6) {
                    ForEach(Array("qwerty"), id: \.self) { letter in
                        Text(String(letter))
                            .font(.title3)
                            .foregroundStyle(Self.textColor(on: keyValue))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Self.color(keyValue), in: RoundedRectangle(cornerRadius: 6))
                            .shadow(color: .black.opacity(0.2), radius: 0, y: 1)
                    }
                }
                .padding(.vertical, 10).padding(.horizontal, 6)
                .background(Self.color(plateValue), in: RoundedRectangle(cornerRadius: 10))
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .accessibilityIdentifier("keyColorPreview")
            }
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(KeyColourPreset.all, id: \.name) { preset in
                            Button {
                                keys = preset.keys; plate = preset.plate
                                SharedStore.keyColor = preset.keys; SharedStore.plateColor = preset.plate
                            } label: {
                                VStack(spacing: 4) {
                                    HStack(spacing: 3) {
                                        ForEach(0 ..< 3, id: \.self) { _ in
                                            RoundedRectangle(cornerRadius: 3)
                                                .fill(Self.color(preset.keys ?? Self.systemKeys))
                                                .frame(width: 14, height: 18)
                                        }
                                    }
                                    .padding(6)
                                    .background(Self.color(preset.plate ?? Self.systemPlate), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8)
                                        .stroke(keys == preset.keys && plate == preset.plate ? Color.accentColor : Color.secondary.opacity(0.4),
                                                lineWidth: keys == preset.keys && plate == preset.plate ? 2 : 1))
                                    Text(LocalizedStringKey(preset.name)).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Themes")
            }
            Section {
                Picker("Colour of", selection: $target) {
                    ForEach(Target.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Self.presets, id: \.self) { preset in
                            Button { store(preset) } label: {
                                Circle().fill(Self.color(preset)).frame(width: 36, height: 36)
                                    .overlay(Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1))
                                    .overlay(
                                        Image(systemName: "checkmark").font(.footnote.bold())
                                            .foregroundStyle(preset == 0xFFFFFF ? Color.black : Color.white)
                                            .opacity(current == preset ? 1 : 0))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                slider("Red", shift: 16)
                slider("Green", shift: 8)
                slider("Blue", shift: 0)
            } footer: {
                Text("Changes apply the next time the keyboard opens.")
            }
            if keys != nil || plate != nil {
                Section {
                    Button("Reset", role: .destructive) {
                        keys = nil; plate = nil
                        SharedStore.keyColor = nil; SharedStore.plateColor = nil
                    }
                }
            }
        }
        .navigationTitle("Key colour")
    }

    private func slider(_ title: LocalizedStringKey, shift: Int) -> some View {
        HStack {
            Text(title).frame(width: 64, alignment: .leading)
            Slider(value: channel(shift), in: 0 ... 255, step: 1)
        }
    }
}

/// The Latin keyboard's letter layout, and which languages it suggests and
/// corrects in, checked ones first in the user's order (drag to reorder).
struct LatinKeyboardView: View {
    @State private var layout = SharedStore.latinLayout
    @State private var enabled = SharedStore.latinLanguages

    private var rows: [LatinLanguage] {
        enabled + LatinLanguage.allCases.filter { !enabled.contains($0) }
    }

    var body: some View {
        List {
            Section("Layout") {
                Picker("Layout", selection: $layout) {
                    ForEach(LatinLayout.allCases, id: \.self) { layout in
                        Text(verbatim: layout.name).tag(layout)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .onChange(of: layout) { value in
                    SharedStore.latinLayout = value
                }
            }

            Section {
                ForEach(rows, id: \.self) { language in
                    Button {
                        if let index = enabled.firstIndex(of: language) {
                            enabled.remove(at: index)
                        } else {
                            enabled.append(language)
                        }
                        SharedStore.latinLanguages = enabled
                    } label: {
                        HStack {
                            Text(verbatim: language.displayName)
                                .foregroundStyle(.primary)
                            Spacer()
                            if enabled.contains(language) {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                }
                .onMove { from, to in
                    var reordered = rows
                    reordered.move(fromOffsets: from, toOffset: to)
                    enabled = reordered.filter(enabled.contains)
                    SharedStore.latinLanguages = enabled
                }
            } header: {
                Text("Languages")
            } footer: {
                Text("Suggestions, corrections and swipe typing use every checked language, favoring the one you’re typing in. Drag to choose which leads at first. With none checked, the Latin layout suggests only Khmer.")
            }
        }
        .toolbar { EditButton() }
        .navigationTitle("Latin keyboard")
    }
}

struct TypingSettingsView: View {
    @State private var autoCorrection = SharedStore.autoCorrectionEnabled
    @State private var autoCapitalization = SharedStore.autoCapitalizationEnabled
    @State private var periodShortcut = SharedStore.periodShortcutEnabled
    @State private var khanShortcut = SharedStore.khanShortcutEnabled
    @State private var smartPunctuation = SharedStore.smartPunctuationEnabled
    @State private var realWordModel = SharedStore.realWordModel
    @State private var romanEnabled = SharedStore.romanCorrectionEnabled
    @State private var repeatEnabled = SharedStore.khmerRepeatEnabled
    @State private var swipeEnabled = SharedStore.swipeEnabled
    @State private var dragDeleteByWord = SharedStore.dragDeleteByWord

    var body: some View {
        List {
            Section {
                Toggle("Auto-Correction", isOn: $autoCorrection)
                    .onChange(of: autoCorrection) { value in
                        SharedStore.autoCorrectionEnabled = value
                    }
                Toggle("Auto-Capitalization", isOn: $autoCapitalization)
                    .onChange(of: autoCapitalization) { value in
                        SharedStore.autoCapitalizationEnabled = value
                    }
                Toggle("“.” Shortcut", isOn: $periodShortcut)
                    .onChange(of: periodShortcut) { value in
                        SharedStore.periodShortcutEnabled = value
                    }
                Toggle("“។” Shortcut", isOn: $khanShortcut)
                    .onChange(of: khanShortcut) { value in
                        SharedStore.khanShortcutEnabled = value
                    }
                Toggle("Smart Punctuation", isOn: $smartPunctuation)
                    .onChange(of: smartPunctuation) { value in
                        SharedStore.smartPunctuationEnabled = value
                    }
            } footer: {
                Text("Auto-Correction fixes obvious typos in English and Khmer when you press space or punctuation, but leaves unknown Khmer words like names alone. Backspace right after a correction to undo it for good. “.” Shortcut: double tap space on the Latin keyboard for “. ”. “។” Shortcut: the same on the Khmer keyboard for “។ ”. Smart Punctuation types curly quotes and turns -- into —.")
            }

            Section {
                Picker("Context model", selection: $realWordModel) {
                    Text("Word statistics").tag(RealWordModel.ngram)
                    Text("Neural model").tag(RealWordModel.neural)
                }
                .onChange(of: realWordModel) { value in
                    SharedStore.realWordModel = value
                }
            } header: {
                Text("Real-word correction")
            } footer: {
                Text("Fixes a typo that makes another English word, like “I came form the office” → “from”. Word statistics fixes it when you press space. The neural model, the default, reads the whole sentence and fixes it after the next word, with fewer false fixes.")
            }

            Section {
                Toggle("Roman → Khmer suggestions", isOn: $romanEnabled)
                    .onChange(of: romanEnabled) { value in
                        SharedStore.romanCorrectionEnabled = value
                    }
                if romanEnabled {
                    TipRow("Type a Khmer word in Latin letters to get it in Khmer script.", "character.bubble", .roman)
                    TipRow("Tap + to type the Khmer for a roman word the bar doesn't know. It remembers it.", "plus", .teach)
                }
                Toggle("Repeat sign ៗ", isOn: $repeatEnabled)
                    .onChange(of: repeatEnabled) { value in
                        SharedStore.khmerRepeatEnabled = value
                    }
            } header: {
                Text("Khmer")
            } footer: {
                Text("“Roman → Khmer suggestions” suggests Khmer for words typed in Latin letters; with Auto-Correction on, space converts a word with one clear Khmer spelling. “Repeat sign ៗ” turns ក្រុម typed twice into ក្រុមៗ, or only suggests it with Auto-Correction off. Changes apply the next time the keyboard opens.")
            }

            Section {
                Toggle("Swipe typing", isOn: $swipeEnabled)
                    .onChange(of: swipeEnabled) { value in
                        SharedStore.swipeEnabled = value
                    }
                if swipeEnabled {
                    TipRow("Swipe across the letters to type a whole word, then tap a suggestion to correct it.", "scribble.variable", .swipe)
                }
            } footer: {
                Text("Works on both the Khmer and Latin layouts: drag across the keys to type a whole word, and tap a suggestion to correct it.")
            }
            Section {
                Picker("Backspace swipe deletes", selection: $dragDeleteByWord) {
                    Text("Characters").tag(false)
                    Text("Words").tag(true)
                }
                .onChange(of: dragDeleteByWord) { value in
                    SharedStore.dragDeleteByWord = value
                }
            } footer: {
                Text("Drag left from the backspace key to delete; drag back to restore.")
            }
            Section {
                NavigationLink("View swipe log") { SwipeLogView() }
                Button("Copy swipe log") {
                    UIPasteboard.general.string = SharedStore.gestureLog.joined(separator: "\n")
                }
                Button("Clear swipe log", role: .destructive) { SharedStore.gestureLog = [] }
            } footer: {
                Text("While Swipe typing is on, the keyboard logs your last 200 swipes to help diagnose mis-swipes.")
            }
        }
        .navigationTitle("Typing")
    }
}

struct ClipboardSettingsView: View {
    @State private var enabled = SharedStore.clipboardHistoryEnabled
    @State private var items = ClipboardHistory.pruned(SharedStore.clipboardItems)
    @State private var newSnippet = ""

    private var snippets: [ClipboardItem] { items.filter(\.pinned) }

    var body: some View {
        List {
            Section {
                Toggle("Clipboard history", isOn: $enabled)
                    .onChange(of: enabled) { value in
                        SharedStore.clipboardHistoryEnabled = value
                    }
            } footer: {
                Text("Adds a clipboard button to quick settings (tap the Akkhara logo) listing your snippets and up to 20 items copied in the last day. Skips one-time codes and passwords. Needs Full Access; everything stays on this device.")
            }

            Section {
                stepRow(1, "Open the list once, and tap “Allow Paste” when iOS asks.")
                stepRow(2, "Open Settings › Akkhara › Paste from Other Apps.")
                stepRow(3, "Choose “Allow”.")
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label("Open Settings", systemImage: "arrow.up.forward.app")
                }
            } header: {
                Text("Stop “Allow Paste” questions")
            } footer: {
                Text("Without this, iOS asks each time the keyboard reads something copied in another app. The option appears in Settings once iOS has asked.")
            }

            Section {
                ForEach(snippets, id: \.text) { item in
                    Text(verbatim: item.text).lineLimit(3)
                }
                .onDelete { offsets in
                    let removed = Set(offsets.map { snippets[$0].text })
                    save(items.filter { !removed.contains($0.text) })
                }
                HStack {
                    TextField("New snippet", text: $newSnippet, axis: .vertical)
                    Button("Add") {
                        let text = newSnippet.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { return }
                        save([ClipboardItem(text: text, date: Date(), pinned: true)]
                             + items.filter { $0.text != text })
                        newSnippet = ""
                    }
                    .disabled(newSnippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } header: {
                Text("Snippets")
            } footer: {
                Text("Snippets stay at the top of the list until you delete them. Pin a copied item in the keyboard to keep it here too.")
            }

            Section {
                Button("Clear history", role: .destructive) {
                    save(snippets)
                }
            } footer: {
                Text("Removes everything but your snippets.")
            }
        }
        .onAppear { items = ClipboardHistory.pruned(SharedStore.clipboardItems) }
        .navigationTitle("Clipboard")
    }

    private func save(_ newItems: [ClipboardItem]) {
        items = newItems
        SharedStore.clipboardItems = newItems
    }
}

struct LearningSettingsView: View {
    @State private var wordLearning = SharedStore.wordLearningEnabled
    @State private var confirmForget = false
    @State private var backupURL: URL?
    @State private var isRestoring = false
    @State private var pendingRestore: Data?
    @State private var backupError: String?

    var body: some View {
        List {
            Section {
                Toggle("Learn from my typing", isOn: $wordLearning)
                    .onChange(of: wordLearning) { value in
                        SharedStore.wordLearningEnabled = value
                    }
                Button("Forget learned words", role: .destructive) { confirmForget = true }
                    .confirmationDialog("Forget learned words?", isPresented: $confirmForget,
                                        titleVisibility: .visible) {
                        Button("Forget", role: .destructive) { SharedStore.learnedWordsResetCount += 1 }
                    } message: {
                        Text("The keyboard clears them the next time it opens.")
                    }
            } footer: {
                Text("Ranks the words you use, in Khmer, English and French, higher in suggestions, and remembers the corrections you undo or pick, and the Khmer words you pick for roman spellings. Everything stays on this device.")
            }

            Section {
                NavigationLink {
                    LearnedWordsView()
                } label: {
                    Label("Learned words", systemImage: "text.book.closed")
                }
                NavigationLink {
                    CustomMappingsView()
                } label: {
                    Label("Custom dictionary", systemImage: "character.book.closed")
                }
            }

            Section {
                Button {
                    do { backupURL = try DataBackup.export() } catch { backupError = error.localizedDescription }
                } label: {
                    Label("Back up all data", systemImage: "square.and.arrow.up")
                }
                Button {
                    isRestoring = true
                } label: {
                    Label("Restore from backup", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("Saves your settings, layouts, custom dictionary, pinned clipboard snippets and everything the keyboard learned to one file, to keep or to move to another install. The keyboard’s part is as of the last time it closed, and needs Full Access. Restoring replaces what’s here.")
            }
        }
        .navigationTitle("Learning & Dictionary")
        .sheet(isPresented: Binding(get: { backupURL != nil }, set: { if !$0 { backupURL = nil } }),
               onDismiss: DataBackup.removeExport) {
            if let backupURL {
                ActivityView(url: backupURL) { self.backupURL = nil }
            }
        }
        .fileImporter(isPresented: $isRestoring, allowedContentTypes: [.propertyList]) { result in
            do {
                let url = try result.get()
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                pendingRestore = try Data(contentsOf: url)
            } catch {
                backupError = error.localizedDescription
            }
        }
        .confirmationDialog("Replace all data with this backup?",
                            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
                            titleVisibility: .visible) {
            Button("Restore", role: .destructive) {
                guard let data = pendingRestore else { return }
                do {
                    try DataBackup.restore(data)
                    wordLearning = SharedStore.wordLearningEnabled
                } catch {
                    backupError = error.localizedDescription
                }
            }
        } message: {
            Text("The keyboard loads it the next time it opens.")
        }
        .alert("Couldn’t back up or restore", isPresented: Binding(get: { backupError != nil },
                                                                  set: { if !$0 { backupError = nil } })) {
        } message: {
            Text(backupError ?? "")
        }
    }
}

/// A tip with its demo, collapsed by default: a long list of looping demos is hard to scan.
/// Shown on the Tips page and under the option it belongs to.
struct TipRow: View {
    let text: LocalizedStringKey
    let icon: String
    let demo: TipDemo.Kind

    init(_ text: LocalizedStringKey, _ icon: String, _ demo: TipDemo.Kind) {
        self.text = text
        self.icon = icon
        self.demo = demo
    }

    var body: some View {
        DisclosureGroup {
            TipDemo(kind: demo)
        } label: {
            Label(text, systemImage: icon)
        }
    }
}

struct TipsView: View {
    private func tip(_ text: LocalizedStringKey, _ icon: String, _ demo: TipDemo.Kind) -> some View {
        TipRow(text, icon, demo)
    }

    var body: some View {
        List {
            Section("Both keyboards") {
                tip("Tap ⇄ to switch between Khmer and English.", "arrow.left.arrow.right", .switchLanguage)
                tip("Touch and hold a key to type its secondary symbol. A dot on a key means it holds more, such as ៀ on ផ.", "hand.tap", .longPress)
                tip("Hold or slide the space bar to move the cursor.", "character.cursor.ibeam", .spaceSlide)
                tip("Swipe across the letters to type a whole word, then tap a suggestion to correct it.", "scribble.variable", .swipe)
            }

            Section("Khmer keyboard") {
                tip("Flick a consonant up to type its subscript, such as ្រ.", "arrow.up", .flick)
                tip("Flick a consonant down to type its shifted character, such as គ on ក.", "arrow.down", .flickDown)
                tip("Hold ់ to get the mark that suits the letter before it, such as ៏ after ក.", "hand.point.up.left", .diacritic)
                tip("Type a vowel twice to add its final sign: ា ា gives ាំ, and ុ ុ gives ុះ.", "repeat", .doubleVowel)
                tip("Type ញ then ំ to get ខ្ញុំ in one go.", "text.insert", .khnhom)
                tip("Type ។ twice to get ៕, the end-of-text mark.", "arrow.2.squarepath", .doubleStop)
            }

            Section("Khmerism layout") {
                tip("ំ and ់ sit beside the space bar. Flick ំ down to type ។.", "space", .khmerismStop)
                tip("Flick a top-row letter down to type its digit, such as ១ on ហ.", "number", .khmerismDigit)
                tip("Hold ៉ to get the mark that suits the letter before it, such as ៏ after ក.", "hand.point.up.left", .khmerismDiacritic)
            }

            Section("Latin keyboard") {
                tip("Type a Khmer word in Latin letters to get it in Khmer script.", "character.bubble", .roman)
                tip("Tap + to type the Khmer for a roman word the bar doesn't know. It remembers it.", "plus", .teach)
            }

            Section("Suggestion bar") {
                tip("Tap the Akkhara logo for quick settings.", "switch.2", .logo)
                tip("After you copy text, tap Paste. This needs Full Access.", "doc.on.clipboard", .paste)
                tip("Swipe down on the logo to hide the keyboard.", "keyboard.chevron.compact.down", .hideKeyboard)
            }
        }
        .navigationTitle("Tips")
    }
}

/// A looping animation on the real key layouts, driven purely by the clock so it needs no state.
struct TipDemo: View {
    enum Kind { case switchLanguage, longPress, spaceSlide, swipe, flick, flickDown, roman, teach, logo, paste, hideKeyboard,
         doubleVowel, khnhom, doubleStop, diacritic, khmerismStop, khmerismDigit, khmerismDiacritic }

    let kind: Kind
    /// The Khmer layout drawn: Khmerism for its own tips, otherwise the
    /// user's layout when it has the keys the demo presses where its tip
    /// says, NiDA (the layout the tips are written for) when it doesn't.
    private let layout: KhmerLayout

    init(kind: Kind) {
        self.kind = kind
        switch kind {
        case .khmerismStop, .khmerismDigit, .khmerismDiacritic: layout = .khmerism
        default:
            let mine = SharedStore.selectedLayout
            layout = Self.fits(kind, mine) ? mine : .nida
        }
    }

    private static func fits(_ kind: Kind, _ layout: KhmerLayout) -> Bool {
        let keys = KeyboardLayouts.khmerAlphabet(layout, shifted: kind == .khnhom).joined()
        func key(_ c: String) -> Key? { keys.first { $0.action == .character(c) } }
        func has(_ cs: String...) -> Bool { cs.allSatisfy { key($0) != nil } }
        switch kind {
        case .longPress: return key("ផ")?.alternates.contains("ៀ") == true
        case .swipe: return has("ខ", "ម", "េ", "រ")
        case .flick: return has("រ")
        case .flickDown: return key("ក")?.subLabel == "គ"
        case .doubleVowel: return has("ក", "ា")
        case .khnhom: return has("ញ", "ំ")
        case .doubleStop: return has("។")
        case .diacritic: return has("ក") && key("់")?.alternates.contains("៏") == true
        default: return true
        }
    }

    /// The key a flick-down demo flicks and what it types.
    private var flickDown: (key: String, typed: String) {
        switch kind {
        case .khmerismStop: return ("ំ", "។")
        case .khmerismDigit: return ("ហ", "១")
        default: return ("ក", "គ")
        }
    }

    /// The diacritic key a diacritic demo holds.
    private var markKey: String { kind == .khmerismDiacritic ? "៉" : "់" }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let period = 3.0

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            let p = reduceMotion ? 0.75 : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            VStack(spacing: 8) {
                top(p).font(.title3).frame(height: 36)
                GridPreview(grid: grid(p), rowHeight: 34, pressed: pressed(p), finger: finger(p),
                            swipe: kind == .swipe ? (["ខ", "ម", "េ", "រ"], seg(p, 0.1, 0.6)) : nil)
                    .opacity(kind == .hideKeyboard ? (p < 0.85 ? 1 - seg(p, 0.55, 0.75) : seg(p, 0.85, 1)) : 1)
            }
            .padding(8)
            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityHidden(true)
    }

    /// 0...1 progress of `p` through the window a...b.
    private func seg(_ p: Double, _ a: Double, _ b: Double) -> Double { min(max((p - a) / (b - a), 0), 1) }
    private func within(_ p: Double, _ a: Double, _ b: Double) -> Bool { p >= a && p < b }

    private func grid(_ p: Double) -> KeyboardGrid {
        switch kind {
        case .switchLanguage: return KeyboardLayouts.grid(language: p < 0.45 ? .khmer : .english, page: .normal)
        case .longPress, .swipe, .flick, .flickDown, .doubleVowel, .doubleStop, .diacritic,
             .khmerismStop, .khmerismDigit, .khmerismDiacritic:
            return KeyboardLayouts.khmerAlphabet(layout, shifted: false)
        // ញ and ំ are shift characters on NiDA.
        case .khnhom: return KeyboardLayouts.khmerAlphabet(layout, shifted: true)
        case .teach: return KeyboardLayouts.grid(language: p < 0.4 ? .english : .khmer, page: .normal)
        default: return KeyboardLayouts.grid(language: .english, page: .normal)
        }
    }

    /// The key under the finger at this moment.
    private func pressed(_ p: Double) -> (Key) -> Bool {
        switch kind {
        case .switchLanguage: return { within(p, 0.3, 0.45) && $0.action == .modeChange }
        case .longPress: return { within(p, 0.1, 0.8) && $0.action == .character("ផ") }
        case .spaceSlide: return { within(p, 0.1, 0.9) && $0.action == .space }
        case .swipe: return { _ in false }
        case .flick: return { within(p, 0.2, 0.7) && $0.action == .character("រ") }
        case .flickDown, .khmerismStop, .khmerismDigit:
            let key = flickDown.key
            return { within(p, 0.2, 0.7) && $0.action == .character(key) }
        case .teach: return { _ in false }
        case .roman:
            let t = 5 * seg(p, 0.05, 0.45)
            let letter = String(Array("sneha")[min(Int(t), 4)])
            return { (within(p, 0.05, 0.45) && t - t.rounded(.down) < 0.7 && $0.action == .character(letter))
                || (within(p, 0.5, 0.6) && $0.action == .space) }
        case .logo, .paste, .hideKeyboard: return { _ in false }
        case .doubleVowel:
            return { (within(p, 0.05, 0.15) && $0.action == .character("ក"))
                || ((within(p, 0.3, 0.4) || within(p, 0.5, 0.6)) && $0.action == .character("ា")) }
        case .khnhom:
            return { (within(p, 0.15, 0.3) && $0.action == .character("ញ"))
                || (within(p, 0.45, 0.6) && $0.action == .character("ំ")) }
        case .doubleStop:
            return { (within(p, 0.15, 0.25) || within(p, 0.35, 0.45)) && $0.action == .character("។") }
        case .diacritic, .khmerismDiacritic:
            let mark = markKey
            return { (within(p, 0.05, 0.15) && $0.action == .character("ក"))
                || (within(p, 0.3, 0.8) && $0.action == .character(mark)) }
        }
    }

    private func finger(_ p: Double) -> CGSize {
        switch kind {
        case .spaceSlide: return CGSize(width: -50 * seg(p, 0.25, 0.8), height: 0)
        case .flick: return CGSize(width: 0, height: -26 * seg(p, 0.3, 0.55))
        case .flickDown, .khmerismStop, .khmerismDigit: return CGSize(width: 0, height: 26 * seg(p, 0.3, 0.55))
        default: return .zero
        }
    }

    /// The text field, popup or suggestion bar above the keyboard.
    @ViewBuilder private func top(_ p: Double) -> some View {
        switch kind {
        case .switchLanguage: Text(verbatim: p < 0.45 ? "ខ្មែរ" : "English")
        case .longPress:
            if within(p, 0.4, 0.8) {
                // The key's alternates, then its shift character nearest the key, as the real popup lays them out.
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        ForEach(["ឰ", "ឳ", "ឧ", "ឪ", "ឩ", "ឿ", "ៀ", "ភ"], id: \.self) { c in
                            Text(verbatim: c).font(.system(size: 20)).frame(width: 34, height: 34)
                                .background(c == "ភ" && p > 0.6 ? Color.secondary.opacity(0.6) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .background(Color.secondary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                }
            } else {
                Text(verbatim: p >= 0.8 ? "ភ" : "")
            }
        case .spaceSlide:
            let n = Int((11 - 6 * seg(p, 0.25, 0.8)).rounded())
            let text = "Hello world"
            Text(verbatim: "\(text.prefix(n))|\(text.dropFirst(n))")
        case .swipe: Text(verbatim: p < 0.65 ? "" : "ខ្មែរ")
        case .flick: Text(verbatim: p > 0.65 ? "ក្រ" : "ក")
        case .flickDown: Text(verbatim: p > 0.65 ? "គ" : "ក")
        case .khmerismStop: Text(verbatim: p > 0.65 ? "ទៅ។" : "ទៅ")
        case .khmerismDigit: Text(verbatim: p > 0.65 ? "១" : "")
        case .doubleVowel: Text(verbatim: p < 0.05 ? "" : p < 0.3 ? "ក" : p < 0.5 ? "កា" : "កាំ")
        case .khnhom: Text(verbatim: p < 0.15 ? "" : p < 0.45 ? "ញ" : "ខ្ញុំ")
        case .doubleStop: Text(verbatim: p < 0.15 ? "" : p < 0.35 ? "។" : "៕")
        case .diacritic, .khmerismDiacritic:
            if within(p, 0.4, 0.8) {
                // The key's popup as the real keyboard builds it after ក: the adapted mark first.
                let key = KeyboardLayouts.khmerAlphabet(layout, shifted: false).joined().first { $0.action == .character(markKey) }
                let items = key.map { KeyAlternates.items(for: TypingRules.adaptingDiacritic($0, to: "៏")) } ?? []
                HStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(items, id: \.self) { c in
                            Text(verbatim: c).font(.system(size: 20)).frame(width: 34, height: 34)
                                .background(c == "៏" ? Color.secondary.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .background(Color.secondary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                    Spacer(minLength: 0)
                }
            } else {
                Text(verbatim: p < 0.05 ? "" : p < 0.8 ? "ក" : "ក៏")
            }
        case .teach:
            if p < 0.4 {
                HStack(spacing: 4) {
                    logo(down: false)
                    ForEach(["kdam", "kdams"], id: \.self) { Text(verbatim: $0).font(.system(size: 18)).frame(maxWidth: .infinity) }
                    Image(systemName: "plus").font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 34).scaleEffect(within(p, 0.25, 0.35) ? 0.85 : 1)
                        .overlay { Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).opacity(within(p, 0.25, 0.35) ? 1 : 0) }
                }
            } else {
                Text(verbatim: p < 0.7 ? "kdam → ក្ដា" : "kdam → ក្ដាម")
            }
        case .roman:
            Text(verbatim: p < 0.6 ? String("sneha".prefix(Int((5 * seg(p, 0.05, 0.45)).rounded(.up)))) : "ស្នេហា")
        case .logo:
            HStack(spacing: 4) {
                logo(down: within(p, 0.2, 0.3))
                if p > 0.35 {
                    HStack(spacing: 0) {
                        toggle("a→ក"); divider; toggle("EN"); divider; toggle("FR"); divider
                        Image(systemName: "textformat.abc.dottedunderline").font(.system(size: 13)).padding(.horizontal, 16)
                        Spacer(minLength: 0)
                        divider
                        Image(systemName: "gearshape").padding(.horizontal, 12)
                    }
                } else {
                    candidates
                }
            }
        case .hideKeyboard:
            // The logo follows the finger down, as the real one does.
            let drop = 30 * seg(p, 0.2, 0.55)
            HStack(spacing: 4) {
                logo(down: within(p, 0.2, 0.6), drop: drop)
                candidates
            }
        case .paste:
            HStack(spacing: 4) {
                logo(down: false)
                if p < 0.45 {
                    pasteChip(down: within(p, 0.3, 0.4)).frame(maxWidth: .infinity)
                } else {
                    candidates
                }
            }
        }
    }

    private func logo(down: Bool, drop: CGFloat = 0) -> some View {
        Image("TipLogo").resizable().scaledToFit().frame(width: 28, height: 28)
            .frame(width: 34, height: 34).scaleEffect(down ? 0.85 : 1)
            .opacity(max(0.3, 1 - drop / 60))
            .overlay { Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).opacity(down ? 1 : 0) }
            .offset(y: drop)
    }

    /// The suggestion bar's usual candidates, three to a row.
    private var candidates: some View {
        HStack(spacing: 0) {
            ForEach(["the", "to", "that"], id: \.self) { Text(verbatim: $0).font(.system(size: 18)).frame(maxWidth: .infinity) }
        }
    }

    private func toggle(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 18, weight: .regular).width(.compressed)).padding(.horizontal, 16)
    }

    private var divider: some View { Color.secondary.opacity(0.4).frame(width: 1, height: 16) }

    /// The paste chip: a gradient tile, the kind of content, and the hint.
    private func pasteChip(down: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "Text").font(.system(size: 15, weight: .semibold))
                Text(verbatim: "Paste from clipboard").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3).padding(.leading, 3).padding(.trailing, 16)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 11))
        .scaleEffect(down ? 0.95 : 1)
        .overlay { Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).opacity(down ? 1 : 0) }
    }
}

/// The extension's recent touch log, newest first.
struct SwipeLogView: View {
    @State private var lines = SharedStore.gestureLog.reversed() as [String]

    var body: some View {
        List {
            if lines.isEmpty {
                Text("Nothing logged yet. Turn on Swipe typing and type for a while.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption.monospaced())
            }
        }
        .navigationTitle("Swipe log")
        .refreshable { lines = SharedStore.gestureLog.reversed() }
        .toolbar {
            Button("Clear") { SharedStore.gestureLog = []; lines = [] }
        }
    }
}
