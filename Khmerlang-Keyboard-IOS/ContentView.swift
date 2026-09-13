//
//  ContentView.swift
//  Khmerlang-Keyboard-IOS
//
//  Container app: guides the user through enabling the Khmerlang keyboard and
//  offers a text field to try it out.
//

import SwiftUI

struct ContentView: View {
    @AppStorage("appLanguage") private var appLanguage = "km"
    @State private var tryOutText: String = ""
    @State private var romanEnabled = SharedStore.romanCorrectionEnabled
    @State private var romanAutoCommit = SharedStore.romanAutoCommitEnabled
    @State private var swipeEnabled = SharedStore.swipeEnabled
    @State private var englishEnabled = SharedStore.englishCorrectionEnabled
    @State private var cloudSpellCheckEnabled = SharedStore.spellCheckEnabled
    @State private var cloudSpellCheckConsent = SharedStore.spellCheckConsentGranted
    @State private var keyboardFont =
        KeyboardFont(rawValue: SharedStore.keyboardFontRaw) ?? .system

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Akkhara Keyboard")
                            .font(.title2).bold()
                        Text("A modern Khmer + English keyboard.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("Language") {
                    Picker("App language", selection: $appLanguage) {
                        Text("English").tag("en")
                        Text("ខ្មែរ").tag("km")
                    }
                    .pickerStyle(.segmented)
                }

                Section("Enable the keyboard") {
                    stepRow(1, "Open Settings › General › Keyboard › Keyboards.")
                    stepRow(2, "Tap “Add New Keyboard…” and choose Akkhara.")
                    stepRow(3, "In any app, tap the 🌐 globe key to switch to Akkhara.")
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
                    Toggle("English suggestions", isOn: $englishEnabled)
                        .onChange(of: englishEnabled) { value in
                            SharedStore.englishCorrectionEnabled = value
                        }
                    Toggle("Swipe typing", isOn: $swipeEnabled)
                        .onChange(of: swipeEnabled) { value in
                            SharedStore.swipeEnabled = value
                        }
                    NavigationLink {
                        CustomMappingsView()
                    } label: {
                        Label("Custom dictionary", systemImage: "character.book.closed")
                    }
                } header: {
                    Text("Suggestions")
                } footer: {
                    Text("The first three toggles control what appears when typing with Latin letters. “Space converts to Khmer” works like a pinyin keyboard: pressing space replaces the roman word you typed with the first Khmer suggestion. “Swipe typing” works on both the Khmer and English layouts: drag across the keys to type a whole word, and tap a suggestion to correct it. Changes apply the next time the keyboard opens.")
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
                        Text(verbatim: "ភាសាខ្មែរ ១២៣")
                            .font(Font(keyboardFont.font(for: "ភាសាខ្មែរ", size: 24)))
                        Text("Preview")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("Font")
                } footer: {
                    Text("Applies to Khmer letters on the keys and in suggestions. Latin always uses the system font. Changes apply the next time the keyboard opens.")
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
                    Link(destination: URL(string: "https://www.khmerlang.com")!) {
                        Label("khmerlang.com", systemImage: "globe")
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
