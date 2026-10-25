import SwiftUI

/// Everything for finding problems, in one place: when the app was built, the dictation
/// trace, and the recorded corrections.
struct DeveloperView: View {
    let built: String
    @State private var recordCorrections = SharedStore.typingLogEnabled
    @State private var recorded = 0
    @State private var confirmDeleteRecorded = false

    var body: some View {
        List {
            Section {
                LabeledContent("Built", value: built)
                VStack(alignment: .leading, spacing: 2) {
                    LabeledContent("Shared data", value: Self.sharedDataStatus)
                    Text(verbatim: SharedStore.appGroupID)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            Section {
                NavigationLink {
                    DictationLogView()
                } label: {
                    Label { Text(verbatim: "Dictation log") } icon: { Image(systemName: "doc.text.magnifyingglass") }
                }
            } footer: {
                Text(verbatim: "What the app and the keyboard each did during dictation, to send when dictated text doesn’t land.")
            }

            Section {
                Toggle("Record corrections", isOn: $recordCorrections)
                    .onChange(of: recordCorrections) { value in
                        SharedStore.typingLogEnabled = value
                    }
                if recorded > 0, let url = SharedStore.typingLogURL {
                    ShareLink(item: url) {
                        Label(String(format: SharedStore.localized("Export %d recorded corrections"), recorded),
                              systemImage: "square.and.arrow.up")
                    }
                    Button("Delete recorded corrections", role: .destructive) { confirmDeleteRecorded = true }
                        .confirmationDialog("Delete recorded corrections?", isPresented: $confirmDeleteRecorded,
                                            titleVisibility: .visible) {
                            Button("Delete", role: .destructive) {
                                if let url = SharedStore.typingLogURL { try? FileManager.default.removeItem(at: url) }
                                recorded = 0
                            }
                        }
                }
            } footer: {
                Text("Records the corrections the keyboard makes, the ones you undo, and the words you pick, each with only the few words around it. They stay on this device until you export them to help improve the keyboard. Needs Full Access.")
            }
            .onAppear {
                recorded = SharedStore.typingLogURL.map { TypingLog.events(at: $0).count } ?? 0
            }

        }
        .navigationTitle(Text(verbatim: "Developer"))
    }

    private static var sharedDataStatus: String {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID) != nil
        else { return SharedStore.localized("Unavailable") }
        switch SharedStore.keyboardAppGroup {
        case SharedStore.appGroupID: return SharedStore.localized("Working")
        case nil: return SharedStore.localized("Keyboard not seen yet")
        default: return SharedStore.localized("Keyboard uses another group")
        }
    }
}
