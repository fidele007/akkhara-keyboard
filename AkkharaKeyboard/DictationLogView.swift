import SwiftUI

/// What the app and the keyboard each did during dictation, newest last, to copy and send
/// when dictated text doesn't land. Reading it makes the log current (it is a file both write).
struct DictationLogView: View {
    @State private var log = DictationLink.readLog()

    var body: some View {
        ScrollView {
            Text(verbatim: log.isEmpty ? "Nothing yet. Dictate once, then come back." : log)
                .accessibilityIdentifier("dictationLog")
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(Text(verbatim: "Dictation log"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { log = DictationLink.readLog() } label: { Image(systemName: "arrow.clockwise") }
                ShareLink(item: log.isEmpty ? "(empty)" : log)
                Button(role: .destructive) { DictationLink.clearLog(); log = "" } label: { Image(systemName: "trash") }
            }
        }
    }
}
