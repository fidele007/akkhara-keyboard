//
//  ContentView.swift
//  AkkharaKeyboard
//
//  Container app: guides the user through enabling the Akkhara keyboard,
//  offers a text field to try it out, and links to the settings pages
//  (SettingsPages.swift).
//

import SwiftUI

struct ContentView: View {
    @AppStorage("appLanguage", store: SharedStore.defaults)
    private var appLanguage = UserDefaults.standard.string(forKey: "appLanguage") ?? "km"
    @State private var tryOutText: String = ""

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

                Section("Try it out") {
                    TextField("Type here to test the keyboard…", text: $tryOutText, axis: .vertical)
                        .lineLimit(3, reservesSpace: true)
                }

                Section("Settings") {
                    NavigationLink {
                        LayoutAndFontView()
                    } label: {
                        Label("Layout & font", systemImage: "keyboard")
                    }
                    NavigationLink {
                        SuggestionsSettingsView()
                    } label: {
                        Label("Suggestions", systemImage: "text.bubble")
                    }
                    NavigationLink {
                        TypingSettingsView()
                    } label: {
                        Label("Typing", systemImage: "textformat")
                    }
                    NavigationLink {
                        LearningSettingsView()
                    } label: {
                        Label("Learning & dictionary", systemImage: "character.book.closed")
                    }
                    NavigationLink {
                        TipsView()
                    } label: {
                        Label("Tips", systemImage: "lightbulb")
                    }
                }

                Section {
                    NavigationLink {
                        PrivacyPolicyView()
                    } label: {
                        Label("Privacy policy", systemImage: "lock.doc")
                    }
                    Link(destination: URL(string: "https://github.com/khmerlang/Khmerlang-Keyboard-IOS")!) {
                        Label("Khmerlang Keyboard iOS", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                } header: {
                    Text("About")
                } footer: {
                    Text("Akkhara runs entirely on your device. Nothing you type is sent anywhere.")
                        + Text(verbatim: " ")
                        + Text("Akkhara is a fork of Khmerlang Keyboard, licensed under GPL-3.0, and uses its suggestion engine unmodified.")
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
