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
                    // A TextEditor fills the whole box, so a tap anywhere in
                    // it opens the keyboard (a vertical TextField only takes
                    // taps on its text line).
                    TextEditor(text: $tryOutText)
                        .accessibilityIdentifier("tryOut")
                        .frame(minHeight: 88)
                        .scrollContentBackground(.hidden)
                        .overlay(alignment: .topLeading) {
                            if tryOutText.isEmpty {
                                Text("Type here to test the keyboard…")
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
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
                        ClipboardSettingsView()
                    } label: {
                        Label("Clipboard", systemImage: "list.clipboard")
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
                    LabeledContent("Version", value: Self.versionString)
                } header: {
                    Text("About")
                } footer: {
                    Text("Akkhara runs entirely on your device. Nothing you type is sent anywhere.")
                        + Text(verbatim: " ")
                        + Text("Akkhara is a fork of Khmerlang Keyboard, licensed under GPL-3.0. It builds on Khmerlang's Khmer word data, but its ranking, learning, correction and emoji suggestions are Akkhara's own.")
                }
            }
            // Tapping (see TapToDismiss) or scrolling anywhere else puts the
            // keyboard away.
            .scrollDismissesKeyboard(.immediately)
            .background(TapToDismiss())
            .navigationTitle("Akkhara")
        }
    }

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

/// A numbered step, as in the setup instructions.
func stepRow(_ number: Int, _ text: LocalizedStringKey) -> some View {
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

#Preview {
    ContentView()
}

/// Ends editing on a tap anywhere but a text field. A SwiftUI tap gesture
/// can't tell the field's own tap apart, so this puts a recognizer on the
/// window that lets every tap through to its target as usual.
private struct TapToDismiss: UIViewRepresentable {
    private static let handler = Handler()

    func makeUIView(context: Context) -> UIView { WindowHook() }
    func updateUIView(_ view: UIView, context: Context) {}

    private final class WindowHook: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, !(window.gestureRecognizers ?? []).contains(where: { $0.delegate === handler })
            else { return }
            let tap = UITapGestureRecognizer(target: handler, action: #selector(Handler.tapped(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = handler
            window.addGestureRecognizer(tap)
        }
    }

    private final class Handler: NSObject, UIGestureRecognizerDelegate {
        @objc func tapped(_ tap: UITapGestureRecognizer) {
            tap.view?.endEditing(true)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextInput { return false }
                view = current.superview
            }
            return true
        }
    }
}
