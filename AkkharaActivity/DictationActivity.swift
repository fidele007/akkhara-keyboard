//
//  DictationActivity.swift
//  AkkharaActivity (also built into the app)
//
//  The Live Activity shown while the app holds the microphone for the keyboard,
//  in the Dynamic Island and on the Lock Screen: what's on, and ⏻ to let go.
//

import ActivityKit
import AppIntents
import Foundation

nonisolated struct DictationActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var listening: Bool
    }

    // In the app's language, which the widget can't read.
    var onText: String
    var endLabel: String
}

/// ⏻ in the activity. A LiveActivityIntent runs in the app's process, where `onEnd` ends the session.
@available(iOS 17.0, *)
struct EndDictationIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Turn dictation off"

    @MainActor static var onEnd: (() -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        if let onEnd = Self.onEnd {
            onEnd()
        } else {
            // The app was relaunched since the session started: nothing holds the microphone, the activity is stale.
            for activity in Activity<DictationActivityAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        return .result()
    }
}
