import SwiftUI

struct PrivacyPolicyView: View {
    var body: some View {
        List {
            Section("Akkhara Keyboard privacy policy") {
                Text("Updated 28 December 2026 for version 0.2.8. Force Fidele Kien publishes Akkhara Keyboard. No account, ads or third-party analytics. Contact forcefidele@protonmail.com for privacy questions or deletion requests.")
            }
            Section("Typing and learning") {
                Text("Suggestions, corrections and learning run on your device. You can turn off learning and erase learned words. The app you type into receives the text you insert. Optional diagnostics can include corrections, surrounding text and swipe details. You can delete or export logs yourself.")
            }
            Section("Permissions and clipboard") {
                Text("Optional iOS Full Access supports paste, shared settings and logs, and opening the app for dictation. Optional clipboard history saves copied items while the keyboard is open. Unpinned items expire after a day. Pinned items remain until removed. On Android, optional Contacts access suggests names locally.")
            }
            Section("System spelling") {
                Text("iOS can supply spelling suggestions. Android can pass eligible English words to your selected spell checker. Its provider’s privacy policy applies. From 0.2.8 the Android option is off by default. Older versions may use it automatically.")
            }
            Section("Voice and network") {
                Text("The microphone captures speech for on-device dictation. Model checks and downloads contact our Cloudflare service, which receives connection data such as your IP address. These requests do not include typed text or audio. Version 0.2.8 disables voice donations and removes unsent clips when the app starts.")
            }
            Section("Earlier donations") {
                Text("Older versions with Help improve dictation enabled could send Khmer audio, corrected text, clip details and a random speaker ID to Cloudflare for human review and model training. Clips may be shared without your name. Turning this off does not delete past uploads. We keep clips until removed in review or on request. Email the code in Dictation settings to forcefidele@protonmail.com to request deletion.")
            }
            Section("Backups and deletion") {
                Text("Android automatic app backup is disabled in 0.2.8. We request iOS backup exclusions for private data, but system settings and existing backups may retain copies. Manual exports may contain personal data. Keep them private. Clear data in settings or uninstall the app and delete any separate exports and backups.")
            }
            Section("Children and updates") {
                Text("The app is not directed to children under 13. We do not knowingly collect their personal information. We publish policy changes here with an updated date.")
            }
            Link("GPL-3.0 · Source", destination: URL(string: "https://forcefidele.com/akkhara-keyboard/#source")!)
        }
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
    }

}

#Preview {
    NavigationStack {
        PrivacyPolicyView()
    }
}
