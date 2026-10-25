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

    static func startIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-fakeDictation") else { return }
        shared.start()
    }

    private func start() {
        observers = [
            DarwinObserver("com.forcefidele.akkhara-keyboard.test.listening") { [self] in
                DictationLink.heartbeat = Date()
                DictationLink.partial = Self.text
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
                    DictationLink.state = .ready   // as finishRecording does, just before the text is delivered
                    DictationLink.deliver(Self.text)
                }
            },
        ]
    }
}
#endif
