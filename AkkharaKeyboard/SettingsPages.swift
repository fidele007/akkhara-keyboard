//
//  SettingsPages.swift
//  AkkharaKeyboard
//
//  The container app's settings, one page per group, opened from the home
//  screen like the rows of iOS's own Settings app.
//

import SwiftUI

struct LayoutAndFontView: View {
    @State private var keyboardFont =
        KeyboardFont(rawValue: SharedStore.keyboardFontRaw) ?? .system

    var body: some View {
        List {
            Section {
                NavigationLink {
                    KeyboardLayoutsView()
                } label: {
                    Label("Khmer layout", systemImage: "keyboard")
                }
            } header: {
                Text("Layout")
            } footer: {
                Text("Choose NiDA or NiDA with 11 columns, each with or without a digit row, or the Khmerlang, Khmerism, Apple or Khmer Smart Keyboard layout, or make, import and export your own.")
            }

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
            } header: {
                Text("Font")
            } footer: {
                Text("Applies to Khmer letters on the keys and in suggestions. Latin always uses the system font. Text you type uses each app's own font. Changes apply the next time the keyboard opens.")
            }
        }
        .navigationTitle("Layout & Font")
    }
}

struct SuggestionsSettingsView: View {
    @State private var romanEnabled = SharedStore.romanCorrectionEnabled
    @State private var swipeEnabled = SharedStore.swipeEnabled
    @State private var repeatEnabled = SharedStore.khmerRepeatEnabled

    var body: some View {
        List {
            Section {
                Toggle("Roman → Khmer suggestions", isOn: $romanEnabled)
                    .onChange(of: romanEnabled) { value in
                        SharedStore.romanCorrectionEnabled = value
                    }
                NavigationLink("Latin keyboard languages") {
                    LatinLanguagesView()
                }
                Toggle("Repeat sign ៗ", isOn: $repeatEnabled)
                    .onChange(of: repeatEnabled) { value in
                        SharedStore.khmerRepeatEnabled = value
                    }
                Toggle("Swipe typing", isOn: $swipeEnabled)
                    .onChange(of: swipeEnabled) { value in
                        SharedStore.swipeEnabled = value
                    }
            } footer: {
                Text("“Roman → Khmer suggestions” and the Latin keyboard languages control what appears when typing with Latin letters. With Auto-Correction on, space converts a roman word to Khmer when it has one clear Khmer spelling, like a pinyin keyboard. “Repeat sign ៗ” turns ក្រុម typed twice into ក្រុមៗ when you press space or punctuation; with Auto-Correction off it only offers ក្រុមៗ. “Swipe typing” works on both the Khmer and Latin layouts: drag across the keys to type a whole word, and tap a suggestion to correct it. Changes apply the next time the keyboard opens.")
            }
            Section {
                NavigationLink("View swipe log") { SwipeLogView() }
                Button("Copy swipe log") {
                    UIPasteboard.general.string = SharedStore.gestureLog.joined(separator: "\n")
                }
                Button("Clear swipe log", role: .destructive) { SharedStore.gestureLog = [] }
            } footer: {
                Text("While Swipe typing is on, the keyboard keeps the last 200 touches that moved half a key or more, with the key and distance, to help diagnose mis-swipes.")
            }
        }
        .navigationTitle("Suggestions")
    }
}

/// Which languages the Latin layout suggests and corrects in, checked ones
/// first in the user's order (drag to reorder).
struct LatinLanguagesView: View {
    @State private var enabled = SharedStore.latinLanguages

    private var rows: [LatinLanguage] {
        enabled + LatinLanguage.allCases.filter { !enabled.contains($0) }
    }

    var body: some View {
        List {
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
            } footer: {
                Text("Suggestions, auto-correction and swipe typing use every checked language, led by the language of the sentence you’re typing. Until the keyboard can tell, the first checked language leads; drag to reorder. With none checked, the Latin layout offers only Khmer for roman words.")
            }
        }
        .toolbar { EditButton() }
        .navigationTitle("Latin keyboard languages")
    }
}

struct TypingSettingsView: View {
    @State private var autoCorrection = SharedStore.autoCorrectionEnabled
    @State private var autoCapitalization = SharedStore.autoCapitalizationEnabled
    @State private var periodShortcut = SharedStore.periodShortcutEnabled
    @State private var smartPunctuation = SharedStore.smartPunctuationEnabled
    @State private var realWordModel = SharedStore.realWordModel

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
                Toggle("Smart Punctuation", isOn: $smartPunctuation)
                    .onChange(of: smartPunctuation) { value in
                        SharedStore.smartPunctuationEnabled = value
                    }
            } footer: {
                Text("Auto-Correction fixes an obvious typo when you press space or punctuation, in English and in Khmer. With Roman → Khmer on, it also converts a roman word to Khmer when it has one clear Khmer spelling, like a pinyin keyboard. A Khmer word the keyboard doesn't know, such as a name, is left as you typed it. Backspace right after a correction puts your word back, and the keyboard won't correct that word again. Auto-Capitalization and the “.” shortcut work on the English keyboard: double tapping the space bar inserts a period followed by a space. Smart Punctuation types curly quotes and turns -- into —.")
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
                Text("Fixes a slip that makes another real English word, such as “I came form the office” → “from”. Word statistics checks the two words before it as soon as you press space. The neural model reads the whole sentence and fixes the word once you’ve typed the next one; it changes fewer correct words, but it is experimental: it was trained on text licensed for testing only, so it’s off by default.")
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
                Text("Adds a clipboard button to the keyboard’s quick settings (tap the Akkhara logo). It lists your snippets, then what you copied or pasted in the last day, up to 20 items. The keyboard keeps text you copy while it’s open, and what was copied elsewhere when you open the list. It skips one-time codes, passwords, and anything a password manager marks as private. This needs Full Access, and everything stays on this device.")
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
                Text("“Learn from my typing” ranks the words you use, in Khmer, English and French, higher in suggestions and corrections. It remembers the words you keep over an auto-correction so they aren't corrected again, and the word you pick for a misspelling so it's corrected that way next time. It saves the roman spellings you pick for Khmer words to your custom dictionary. What it learns stays on this device. “Forget learned words” keeps saved spellings; delete those in the custom dictionary.")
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
        }
        .navigationTitle("Learning & Dictionary")
    }
}

struct TipsView: View {
    private func tip(_ text: LocalizedStringKey, _ icon: String, _ demo: TipDemo.Kind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(text, systemImage: icon)
            TipDemo(kind: demo)
        }
        .padding(.vertical, 4)
    }

    var body: some View {
        List {
            Section("Both keyboards") {
                tip("Tap ⇄ to switch between Khmer and English.", "arrow.left.arrow.right", .switchLanguage)
                tip("Long-press a key to insert its secondary symbol.", "hand.tap", .longPress)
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

            Section("English keyboard") {
                tip("Type a Khmer word in Latin letters to get it in Khmer script.", "character.bubble", .roman)
                tip("Tap the pencil to type the Khmer for a roman word the bar doesn't know. It remembers it.", "pencil", .teach)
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
         doubleVowel, khnhom, doubleStop, diacritic }

    let kind: Kind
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
        case .longPress, .swipe: return KeyboardLayouts.grid(language: .khmer, page: .normal)
        case .flick, .flickDown, .doubleVowel, .doubleStop, .diacritic: return KeyboardLayouts.grid(language: .khmer, page: .normal)
        // ញ and ំ are shift characters on NiDA.
        case .khnhom: return KeyboardLayouts.grid(language: .khmer, page: .shift)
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
        case .flickDown: return { within(p, 0.2, 0.7) && $0.action == .character("ក") }
        case .teach: return { _ in false }
        case .roman:
            let t = 5 * seg(p, 0.05, 0.45)
            let letter = String(Array("khmer")[min(Int(t), 4)])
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
        case .diacritic:
            return { (within(p, 0.05, 0.15) && $0.action == .character("ក"))
                || (within(p, 0.3, 0.8) && $0.action == .character("់")) }
        }
    }

    private func finger(_ p: Double) -> CGSize {
        switch kind {
        case .spaceSlide: return CGSize(width: -50 * seg(p, 0.25, 0.8), height: 0)
        case .flick: return CGSize(width: 0, height: -26 * seg(p, 0.3, 0.55))
        case .flickDown: return CGSize(width: 0, height: 26 * seg(p, 0.3, 0.55))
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
        case .doubleVowel: Text(verbatim: p < 0.05 ? "" : p < 0.3 ? "ក" : p < 0.5 ? "កា" : "កាំ")
        case .khnhom: Text(verbatim: p < 0.15 ? "" : p < 0.45 ? "ញ" : "ខ្ញុំ")
        case .doubleStop: Text(verbatim: p < 0.15 ? "" : p < 0.35 ? "។" : "៕")
        case .diacritic:
            if within(p, 0.4, 0.8) {
                // The key's popup as the real keyboard builds it after ក: the adapted mark first.
                let key = KeyboardLayouts.grid(language: .khmer, page: .normal).joined().first { $0.action == .character("់") }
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
                    Image(systemName: "pencil").font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 34).scaleEffect(within(p, 0.25, 0.35) ? 0.85 : 1)
                        .overlay { Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).opacity(within(p, 0.25, 0.35) ? 1 : 0) }
                }
            } else {
                Text(verbatim: p < 0.7 ? "kdam → ក្ដា" : "kdam → ក្ដាម")
            }
        case .roman:
            Text(verbatim: p < 0.6 ? String("khmer".prefix(Int((5 * seg(p, 0.05, 0.45)).rounded(.up)))) : "ខ្មែរ")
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
