//
//  ContentView.swift
//  AkkharaKeyboard
//
//  Container app: guides the user through enabling the Akkhara keyboard and
//  offers a text field to try it out.
//

import SwiftUI

struct ContentView: View {
    @AppStorage("appLanguage", store: SharedStore.defaults)
    private var appLanguage = UserDefaults.standard.string(forKey: "appLanguage") ?? "km"
    @State private var tryOutText: String = ""
    @State private var romanEnabled = SharedStore.romanCorrectionEnabled
    @State private var romanAutoCommit = SharedStore.romanAutoCommitEnabled
    @State private var romanLearning = SharedStore.romanLearningEnabled
    @State private var swipeEnabled = SharedStore.swipeEnabled
    @State private var wordLearning = SharedStore.wordLearningEnabled
    @State private var confirmForget = false
    @State private var englishEnabled = SharedStore.englishCorrectionEnabled
    @State private var autoCorrection = SharedStore.autoCorrectionEnabled
    @State private var khmerAutoCorrection = SharedStore.khmerAutoCorrectionEnabled
    @State private var subscriptFlick = SharedStore.subscriptFlickEnabled
    @State private var periodShortcut = SharedStore.periodShortcutEnabled
    @State private var smartPunctuation = SharedStore.smartPunctuationEnabled
    @State private var autoCapitalization = SharedStore.autoCapitalizationEnabled
    @State private var capsLock = SharedStore.capsLockEnabled
    @State private var keyboardFont =
        KeyboardFont(rawValue: SharedStore.keyboardFontRaw) ?? .system

    var body: some View {
        NavigationStack {
            List {
                Section("Language") {
                    Picker("App language", selection: $appLanguage) {
                        Text("English").tag("en")
                        Text("ខ្មែរ").tag("km")
                    }
                    .pickerStyle(.segmented)
                }

                Section("Enable the keyboard") {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack {
                            stepRow(1, "Open Settings › General › Keyboard › Keyboards.")
                            Spacer()
                            Image(systemName: "arrow.up.forward.app")
                        }
                    }
                    stepRow(2, "Tap “Add New Keyboard…” and choose Akkhara.")
                    stepRow(3, "In any app, tap the 🌐 globe key to switch to Akkhara.")
                }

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
                
                Section("Try it out") {
                    TextField("Type here to test the keyboard…", text: $tryOutText, axis: .vertical)
                        .lineLimit(3, reservesSpace: true)
                }

                Section {
                    Toggle("Roman → Khmer suggestions", isOn: $romanEnabled)
                        .onChange(of: romanEnabled) { value in
                            SharedStore.romanCorrectionEnabled = value
                        }
                    Toggle("Space converts to Khmer", isOn: $romanAutoCommit)
                        .disabled(!romanEnabled)
                        .onChange(of: romanAutoCommit) { value in
                            SharedStore.romanAutoCommitEnabled = value
                        }
                    Toggle("Remember spellings I pick", isOn: $romanLearning)
                        .disabled(!romanEnabled)
                        .onChange(of: romanLearning) { value in
                            SharedStore.romanLearningEnabled = value
                        }
                    Toggle("English suggestions", isOn: $englishEnabled)
                        .onChange(of: englishEnabled) { value in
                            SharedStore.englishCorrectionEnabled = value
                        }
                    Toggle("Swipe typing", isOn: $swipeEnabled)
                        .onChange(of: swipeEnabled) { value in
                            SharedStore.swipeEnabled = value
                        }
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
                    NavigationLink {
                        CustomMappingsView()
                    } label: {
                        Label("Custom dictionary", systemImage: "character.book.closed")
                    }
                } header: {
                    Text("Suggestions")
                } footer: {
                    Text("The first three toggles control what appears when typing with Latin letters. “Space converts to Khmer” works like a pinyin keyboard: pressing space replaces the roman word you typed with the first Khmer suggestion. “Swipe typing” works on both the Khmer and English layouts: drag across the keys to type a whole word, and tap a suggestion to correct it. “Learn from my typing” ranks the Khmer words you use higher in suggestions; what it learns stays on this device. Changes apply the next time the keyboard opens.")
                }

                Section {
                    Toggle("Auto-Correction", isOn: $khmerAutoCorrection)
                        .onChange(of: khmerAutoCorrection) { value in
                            SharedStore.khmerAutoCorrectionEnabled = value
                        }
                    Toggle("Flick down for subscripts", isOn: $subscriptFlick)
                        .onChange(of: subscriptFlick) { value in
                            SharedStore.subscriptFlickEnabled = value
                        }
                } header: {
                    Text("Khmer keyboard")
                } footer: {
                    Text("Pressing space or ។ fixes a Khmer word with an obvious typo. Words the keyboard doesn't know, such as names, are left as you typed them. Backspace right after a correction puts your word back. Flicking a consonant down types its subscript, such as ្រ, in one gesture; flicking up still types the character shown in its corner.")
                }

                Section {
                    Toggle("Auto-Capitalization", isOn: $autoCapitalization)
                        .onChange(of: autoCapitalization) { value in
                            SharedStore.autoCapitalizationEnabled = value
                        }
                    Toggle("Auto-Correction", isOn: $autoCorrection)
                        .onChange(of: autoCorrection) { value in
                            SharedStore.autoCorrectionEnabled = value
                        }
                    Toggle("Enable Caps Lock", isOn: $capsLock)
                        .onChange(of: capsLock) { value in
                            SharedStore.capsLockEnabled = value
                        }
                    Toggle("“.” Shortcut", isOn: $periodShortcut)
                        .onChange(of: periodShortcut) { value in
                            SharedStore.periodShortcutEnabled = value
                        }
                    Toggle("Smart Punctuation", isOn: $smartPunctuation)
                        .onChange(of: smartPunctuation) { value in
                            SharedStore.smartPunctuationEnabled = value
                        }
                } header: {
                    Text("English keyboard")
                } footer: {
                    Text("Double tapping the space bar will insert a period followed by a space. Smart Punctuation types curly quotes and turns -- into —.")
                }

                Section {
                    NavigationLink {
                        PrivacyPolicyView()
                    } label: {
                        Label("Privacy policy", systemImage: "lock.doc")
                    }
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("Akkhara runs entirely on your device. Nothing you type is sent anywhere.")
                }

                Section("Tips") {
                    Label("Long-press a key to insert its secondary symbol.", systemImage: "hand.tap")
                    Label("Tap ⇄ to switch between Khmer and English.", systemImage: "arrow.left.arrow.right")
                    Label("Tap ១២៣ / ?123 for symbols and numbers.", systemImage: "number")
                }

                Section {
                    Link(destination: URL(string: "https://github.com/khmerlang/Khmerlang-Keyboard-IOS")!) {
                        Label("Khmerlang Keyboard iOS", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                } header: {
                    Text("Based on")
                } footer: {
                    Text("Akkhara is a fork of Khmerlang Keyboard, licensed under GPL-3.0, and uses its suggestion engine unmodified.")
                }
            }
            .navigationTitle("Akkhara")
        }
    }

    private func stepRow(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.subheadline).bold()
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(.tint))
            Text(text)
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    ContentView()
}
