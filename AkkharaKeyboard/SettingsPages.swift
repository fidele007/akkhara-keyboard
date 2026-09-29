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
                Text("Choose NiDA or NiDA with 11 columns, each with or without a digit row, or the Khmerlang layout, or make, import and export your own.")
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
                Toggle("Swipe typing", isOn: $swipeEnabled)
                    .onChange(of: swipeEnabled) { value in
                        SharedStore.swipeEnabled = value
                    }
            } footer: {
                Text("“Roman → Khmer suggestions” and the Latin keyboard languages control what appears when typing with Latin letters. With Auto-Correction on, space converts a roman word to Khmer when it has one clear Khmer spelling, like a pinyin keyboard. “Swipe typing” works on both the Khmer and Latin layouts: drag across the keys to type a whole word, and tap a suggestion to correct it. Changes apply the next time the keyboard opens.")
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
        }
        .navigationTitle("Typing")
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
                Text("“Learn from my typing” ranks the Khmer words you use higher in suggestions, remembers the words you keep over an auto-correction so they aren't corrected again, and saves the roman spellings you pick for Khmer words to your custom dictionary. What it learns stays on this device. “Forget learned words” keeps saved spellings; delete those in the custom dictionary.")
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
    var body: some View {
        List {
            Section("Both keyboards") {
                Label("Tap ⇄ to switch between Khmer and English.", systemImage: "arrow.left.arrow.right")
                Label("Tap ១២៣ / ?123 for symbols and numbers.", systemImage: "number")
                Label("Long-press a key to insert its secondary symbol.", systemImage: "hand.tap")
                Label("Hold or slide the space bar to move the cursor.", systemImage: "character.cursor.ibeam")
                Label("Search emoji by their English names in the emoji panel.", systemImage: "magnifyingglass")
            }

            Section("Khmer keyboard") {
                Label("Flick a consonant up to type its subscript, such as ្រ.", systemImage: "arrow.up")
            }

            Section("English keyboard") {
                Label("Type a Khmer word in Latin letters to get it in Khmer script.", systemImage: "character.bubble")
                Label("Double-tap ⇧ for Caps Lock.", systemImage: "capslock")
            }

            Section("Suggestion bar") {
                Label("Tap the Akkhara logo for quick settings.", systemImage: "switch.2")
                Label("After you copy text, tap Paste. This needs Full Access.", systemImage: "doc.on.clipboard")
            }
        }
        .navigationTitle("Tips")
    }
}
