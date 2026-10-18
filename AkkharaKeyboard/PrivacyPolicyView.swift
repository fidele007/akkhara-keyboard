import SwiftUI

struct PrivacyPolicyView: View {
    var body: some View {
        List {
            Section {
                Text("Akkhara Keyboard processes everything you type entirely on your device. It has no servers and makes no network requests.")
            } header: {
                Text("Akkhara Keyboard Privacy Policy")
            }

            Section("What we collect") {
                bullet("Nothing. Akkhara Keyboard has no analytics, no telemetry, and no account.")
                bullet("Keyboard input is processed on-device for suggestions and corrections, and never leaves the device.")
                bullet("Words you add to the custom dictionary are stored on your device only.")
                bullet("Words the keyboard learns from your typing (Khmer words, to rank suggestions, and words you keep over an auto-correction) are stored on your device only. Turn this off or forget them in the app.")
                bullet("If you turn on “Record corrections”, the keyboard keeps what you do with its corrections, each with the few words around it, on your device only. Nothing is sent anywhere: you export it yourself, from the app, to help improve the keyboard, and can delete it there.")
            }

            Section("Permissions") {
                bullet("Full Access is optional. Akkhara Keyboard uses it only to offer pasting what you copied, for the clipboard history if you turn it on, to open the Akkhara Keyboard app from the keyboard's settings button, and to keep your recorded corrections if you turn that on. Without the clipboard history, it reads the clipboard only when you tap Paste. With it, it also keeps text you copy while the keyboard is open, and reads the clipboard when you open the history. The history stays on your device and drops copies after a day.")
                bullet("Even with Full Access on, Akkhara Keyboard makes no network requests and nothing you type leaves your device.")
            }

            Section("Differences from Khmerlang") {
                bullet("Akkhara Keyboard is a fork of Khmerlang Keyboard. It builds on Khmerlang's on-device Khmer word data, but its ranking, learning, correction and emoji suggestions are Akkhara Keyboard's own.")
                bullet("Khmerlang's optional cloud spell check was removed, along with the endpoint it called.")
                bullet("Akkhara Keyboard is not affiliated with Khmerlang and sends them nothing.")
            }

            Section("Source") {
                Link(destination: URL(string: "https://github.com/khmerlang/Khmerlang-Keyboard-IOS")!) {
                    Label("Upstream source (GPL-3.0)", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
        }
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bullet(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
            Text(text)
        }
        .padding(.vertical, 1)
    }
}

#Preview {
    NavigationStack {
        PrivacyPolicyView()
    }
}
