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
    @State private var keyboardEnabled = Self.isKeyboardEnabled
    @AppStorage("onboardingSeen") private var onboardingSeen = false
    /// First launch walks through adding the keyboard, unless it already is
    /// (someone updating from a version without the walkthrough).
    @State private var showOnboarding = !UserDefaults.standard.bool(forKey: "onboardingSeen") && !Self.isKeyboardEnabled
    @State private var showDictation = false
    @AppStorage(SharedStore.dictationKey, store: SharedStore.defaults) private var dictationEnabled = true
    @AppStorage(DictationDonation.enabledKey, store: SharedStore.defaults) private var donateDictations = false
    @Environment(\.scenePhase) private var scenePhase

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

                if !keyboardEnabled { setupSection }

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

                Section {
                    Toggle("Dictation", isOn: $dictationEnabled)
                        .onChange(of: dictationEnabled) { on in
                            if on { KhmerDictation.shared.preload(warmUp: true) } else { KhmerDictation.shared.unload() }
                        }
                    if dictationEnabled {
                        Button {
                            KhmerDictation.shared.keyboardRequest = nil
                            showDictation = true
                        } label: {
                            Label {
                                Text("Khmer dictation").foregroundStyle(.primary)
                            } icon: { Image(systemName: "mic.fill") }
                        }
                        .accessibilityIdentifier("openDictation")
                        if DictationDonation.isAvailable {
                            Toggle("Help improve dictation", isOn: $donateDictations)
                                .accessibilityIdentifier("donateDictations")
                        }
                    }
                } header: { Text("Dictation") } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Shows the mic on the keyboard. The app loads the voice model when it starts, so dictation is ready sooner. Turn it off to hide the mic and free the memory.")
                        if dictationEnabled, DictationDonation.isAvailable {
                            Text("Help improve dictation sends the recording of each phrase you correct after dictating from the keyboard, with your corrected text, to train the Khmer voice model. Recordings are checked by hand before use and may be shared without your name. Don't turn this on if your dictations are private. To have yours deleted, give the code \(String(DictationDonation.speaker.prefix(8))).")
                        }
                    }
                }

                Section("Settings") {
                    NavigationLink {
                        KeyboardLayoutsView()
                    } label: {
                        Label("Khmer keyboard", systemImage: "keyboard")
                    }
                    NavigationLink {
                        LatinKeyboardView()
                    } label: {
                        Label("Latin keyboard", systemImage: "globe")
                    }
                    NavigationLink {
                        FontSettingsView()
                    } label: {
                        Label("Font", systemImage: "textformat")
                    }
                    NavigationLink {
                        TypingSettingsView()
                    } label: {
                        Label("Typing", systemImage: "character.cursor.ibeam")
                    }
                    NavigationLink {
                        LearningSettingsView()
                    } label: {
                        Label("Learning & dictionary", systemImage: "character.book.closed")
                    }
                    NavigationLink {
                        ClipboardSettingsView()
                    } label: {
                        Label("Clipboard", systemImage: "list.clipboard")
                    }
                    NavigationLink {
                        TipsView()
                    } label: {
                        Label("Tips", systemImage: "lightbulb")
                    }
                }

                // Once Akkhara is added, Getting started makes way for the
                // settings.
                if keyboardEnabled { setupSection }

                Section {
                    NavigationLink {
                        PrivacyPolicyView()
                    } label: {
                        Label("Privacy policy", systemImage: "lock.doc")
                    }
                    Link(destination: URL(string: "https://github.com/khmerlang/Khmerlang-Keyboard-IOS")!) {
                        Label("Khmerlang Keyboard iOS", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    NavigationLink {
                        DeveloperView(built: Self.builtString)
                    } label: {
                        Label { Text(verbatim: "Developer") } icon: { Image(systemName: "hammer").imageScale(.small) }
                    }
                    LabeledContent("Version", value: Self.versionString)
                } header: {
                    Text("About")
                } footer: {
                    Text("Akkhara Keyboard runs entirely on your device. Nothing you type is sent anywhere.")
                        + Text(verbatim: " ")
                        + Text("Akkhara Keyboard is a fork of Khmerlang Keyboard, licensed under GPL-3.0. It builds on Khmerlang's Khmer word data, but its ranking, learning, correction and emoji suggestions are Akkhara Keyboard's own.")
                }
            }
            // Tapping (see TapToDismiss) or scrolling anywhere else puts the
            // keyboard away.
            .scrollDismissesKeyboard(.immediately)
            .background(TapToDismiss())
            .navigationTitle("Akkhara Keyboard")
            // Back from Settings, where the keyboard may have been added or removed.
            .fullScreenCover(isPresented: $showOnboarding) {
                OnboardingView {
                    onboardingSeen = true
                    showOnboarding = false
                }
            }
            .fullScreenCover(isPresented: $showDictation) {
                DictationView { showDictation = false }
            }
            .onOpenURL { if $0.host == "dictate" { HostReturn.shared.start(); KhmerDictation.shared.keyboardRequest = UUID(); showDictation = true } }
            .task {
                HostReturn.shared.start()
                // Load the voice model a moment after the first screen is up, so a dictation started from
                // the keyboard doesn't wait for it. Right at launch, its CPU and disk work (~15 s after an
                // update, while Core ML sets the encoder up) held back the first screen, which stayed black.
                // ponytail: iOS frees it once it reclaims the suspended app; the next launch loads it again.
                guard dictationEnabled else { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if dictationEnabled { KhmerDictation.shared.preload(warmUp: true) }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    keyboardEnabled = Self.isKeyboardEnabled
                    DictationDonation.collect()
                }
                // The keyboard's "swipe back" screen has done its job once the app is left:
                // the session goes on in the background, and the app opens on its own screens.
                if phase == .background, KhmerDictation.shared.keyboardRequest != nil {
                    KhmerDictation.shared.keyboardRequest = nil
                    showDictation = false
                }
            }
        }
    }

    private var setupSection: some View {
        Section {
            Button {
                showOnboarding = true
            } label: {
                Label("Getting started", systemImage: "hand.wave")
            }
        }
    }

    /// Whether Akkhara is among the keyboards added in Settings › General ›
    /// Keyboard. The system lists them in the global defaults; if it ever
    /// stops, this reads false and the setup steps simply stay on top.
    private static var isKeyboardEnabled: Bool {
        let keyboards = UserDefaults.standard.array(forKey: "AppleKeyboards") as? [String] ?? []
        return keyboards.contains((Bundle.main.bundleIdentifier ?? "") + ".extension")
    }

    /// Whether the app and keyboard share the App Group: a sideloaded build
    /// may not get one, and then settings never reach the keyboard.
    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// When the app was built, stamped into Info.plist by the "Stamp build time" build phase, in local time.
    private static var builtString: String {
        guard let stamp = Bundle.main.infoDictionary?["BuildTimestamp"] as? String,
              let date = ISO8601DateFormatter().date(from: stamp) else { return "?" }
        return date.formatted(date: .abbreviated, time: .standard)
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
