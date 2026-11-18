import SwiftUI

/// Every log and its export, in one place: when the app was built, then the dictation trace,
/// the recorded corrections, swipes and touches, and the timing log.
struct DeveloperView: View {
    let built: String
    @State private var recordCorrections = SharedStore.typingLogEnabled
    @State private var recorded = 0
    @State private var recordTiming = SharedStore.timingLogEnabled
    @State private var hasTiming = false
    @State private var confirmDeleteRecorded = false
    @State private var recordSwipes = SharedStore.swipeLogEnabled
    @State private var swipesRecorded = 0
    @State private var swipeEngine = SharedStore.swipeEngine
    @State private var nintypeTouches = SharedStore.nintypeTouches
    @State private var touchLines = SharedStore.gestureLog.count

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
                Toggle(isOn: $recordTiming) { Text(verbatim: "Record timing") }
                    .onChange(of: recordTiming) { value in
                        SharedStore.timingLogEnabled = value
                    }
                if hasTiming, let url = SharedStore.timingLogURL {
                    ShareLink(item: url) {
                        Label { Text(verbatim: "Export timing log") } icon: { Image(systemName: "square.and.arrow.up") }
                    }
                    Button(role: .destructive) {
                        try? FileManager.default.removeItem(at: url)
                        hasTiming = false
                    } label: { Text(verbatim: "Delete timing log") }
                }
            } footer: {
                Text(verbatim: "How long each lookup and neural-model step takes while you type, to find what makes suggestions slow. Type for a while, then export it. Needs Full Access.")
            }
            .onAppear {
                hasTiming = SharedStore.timingLogURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            }

            Section {
                NavigationLink {
                    TouchLogView()
                } label: {
                    Label { Text(verbatim: "Touch log") } icon: { Image(systemName: "hand.draw") }
                }
                if touchLines > 0 {
                    ShareLink(item: SharedStore.gestureLog.joined(separator: "\n")) {
                        Label { Text(verbatim: "Export \(touchLines) touches") } icon: { Image(systemName: "square.and.arrow.up") }
                    }
                    Button(role: .destructive) {
                        SharedStore.gestureLog = []
                        touchLines = 0
                    } label: { Text(verbatim: "Clear touch log") }
                }
            } footer: {
                Text(verbatim: "While Swipe typing is on, the keyboard logs your last 200 touches that moved or ended as more than a tap, to diagnose mis-swipes.")
            }
            .onAppear { touchLines = SharedStore.gestureLog.count }

            Section {
                Picker(selection: $swipeEngine) {
                    Text(verbatim: "Current").tag(SwipeEngineChoice.current)
                    Text(verbatim: "Nintype-style").tag(SwipeEngineChoice.nintype)
                } label: { Text(verbatim: "Swipe engine") }
                    .onChange(of: swipeEngine) { value in
                        SharedStore.swipeEngine = value
                    }
                if swipeEngine == .nintype {
                    Toggle(isOn: $nintypeTouches) { Text(verbatim: "Nintype touches") }
                        .onChange(of: nintypeTouches) { value in
                            SharedStore.nintypeTouches = value
                        }
                }
            } footer: {
                Text(verbatim: "Nintype-style reads every touch, taps included, on one timeline and searches the dictionary like Nintype. Experimental: Current stays the default. Applies to the next swipe. Nintype touches: letters type when the finger lifts, and any touch that leaves its key or drifts (more the longer it is held) is read as a stroke, and swipes are measured in Nintype's own units, as in Nintype.")
            }

            Section {
                Toggle(isOn: $recordSwipes) { Text(verbatim: "Record swipes") }
                    .onChange(of: recordSwipes) { value in
                        SharedStore.swipeLogEnabled = value
                    }
                if swipesRecorded > 0, let url = SharedStore.swipeLogURL {
                    ShareLink(item: url) {
                        Label { Text(verbatim: "Export \(swipesRecorded) swipe records") } icon: { Image(systemName: "square.and.arrow.up") }
                    }
                    Button(role: .destructive) {
                        try? FileManager.default.removeItem(at: url)
                        swipesRecorded = 0
                    } label: { Text(verbatim: "Delete swipe records") }
                }
            } footer: {
                Text(verbatim: "For tuning swipe typing: each swipe as every finger’s path and timing, the words the keyboard returned, and which one you picked. Contains the words you swiped; never recorded in password, URL, email or number fields. Stays on this device until you export it. Needs Full Access.")
            }
            .onAppear {
                swipesRecorded = SharedStore.swipeLogURL.map { SwipeLog.events(at: $0).count } ?? 0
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
