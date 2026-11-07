#if DEBUG
import Foundation

/// UI tests only (launch argument -fakeDictation): plays the app's side of a dictation so the
/// keyboard's panel, finish and insert can be tested without a microphone or the model.
/// The test posts "...test.listening" to start; a finish command is answered with the text after a second.
@MainActor
final class FakeDictationSession {
    static let shared = FakeDictationSession()
    private var observers: [DarwinObserver] = []
    private var tick: Timer?
    /// What the fake app "hears": -fakeDictationText, or a word the dictionary knows.
    static var text: String { UserDefaults.standard.string(forKey: "fakeDictationText") ?? "សួស្តី" }
    /// -fakeDictationFirstPhrase: a phrase the fake app finishes a second into listening, before the text.
    static var firstPhrase: String? { UserDefaults.standard.string(forKey: "fakeDictationFirstPhrase") }
    static var result: String { firstPhrase.map { $0 + " " + text } ?? text }
    /// A character the fake model was unsure of: -fakeDictationUnsure "location,length,instead".
    static var unsure: [DictationLink.Unsure] {
        guard let parts = UserDefaults.standard.string(forKey: "fakeDictationUnsure")?.split(separator: ","), parts.count == 3,
              let location = Int(parts[0]), let length = Int(parts[1]) else { return [] }
        return [DictationLink.Unsure(range: NSRange(location: location, length: length), instead: String(parts[2]))]
    }

    static func startIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-fakeDictation") else { return }
        shared.start()
    }

    private func start() {
        // A prior UI test may have stopped while the keyboard was still listening.
        DictationLink.clearLog()
        SharedStore.defaults?.removeObject(forKey: "dictation_result")
        DictationLink.partial = ""
        DictationLink.heartbeat = nil
        DictationLink.state = .off
        observers = [
            DarwinObserver("com.forcefidele.akkhara-keyboard.test.deliver") {
                DictationLink.deliver(Self.result, unsure: Self.unsure)
            },
            DarwinObserver("com.forcefidele.akkhara-keyboard.test.listening") { [self] in
                DictationLink.heartbeat = Date()
                DictationLink.committed = ""
                DictationLink.partial = Self.text
                if let first = Self.firstPhrase {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        DictationLink.committed = first
                        DictationLink.partial = Self.result
                    }
                }
                DictationLink.state = .listening
                tick = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                    DictationLink.heartbeat = Date()
                    DictationLink.level = Double.random(in: 0.2...1)
                }
            },
            DarwinObserver(DictationLink.commandNotification) { [self] in
                guard DictationLink.takeCommand() == .finish else { return }
                tick?.invalidate()
                DictationLink.state = .processing
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    if ProcessInfo.processInfo.arguments.contains("-fakeDictationSilentResult") {
                        // Simulate the App Group result arriving with its Darwin notification lost.
                        SharedStore.defaults?.set(["id": UUID().uuidString, "text": Self.text,
                                                  "at": Date().timeIntervalSince1970], forKey: "dictation_result")
                        SharedStore.defaults?.set(DictationLink.State.ready.rawValue, forKey: "dictation_state")
                        SharedStore.defaults?.synchronize()
                    } else {
                        DictationLink.deliver(Self.result, unsure: Self.unsure)
                    }
                }
            },
        ]
    }
}
#endif
