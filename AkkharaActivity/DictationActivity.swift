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
import SwiftUI

nonisolated struct DictationActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var listening: Bool
    }

    // In the app's language, which the widget can't read.
    var readyText: String
    var listeningText: String
    var detail: String
    var endLabel: String
}

/// The panel's pieces, shared by the Lock Screen, the open island and the app's previews.
@available(iOS 17.0, *)
enum DictationPanel {
    /// Green while the session waits for speech, orange while it listens.
    static func pill(_ a: DictationActivityAttributes, listening: Bool) -> some View {
        Text(listening ? a.listeningText : a.readyText)
            .font(.subheadline.weight(.medium)).lineLimit(1).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(listening ? Color.orange : Color(red: 0.2, green: 0.6, blue: 0.5), in: Capsule())
    }

    static func tiles(_ a: DictationActivityAttributes) -> some View {
        Group {
            Button(intent: EndDictationIntent()) {
                HStack(spacing: 10) {
                    Image(systemName: "power").font(.title3.weight(.semibold)).foregroundStyle(.orange)
                    Text(a.endLabel).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, minHeight: 52).background(tile)
            }
            .buttonStyle(.plain)
        }
    }

    private static var tile: some View { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.1)) }

    /// The whole Lock Screen panel.
    static func lockScreen(_ a: DictationActivityAttributes, listening: Bool, logo: Image) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                logo.resizable().scaledToFit().frame(width: 24, height: 24)
                Text("Akkhara").font(.title3.weight(.bold))
                Spacer()
                pill(a, listening: listening)
            }
            if !listening { Text(a.detail).font(.subheadline) }
            tiles(a)
        }
        .padding(16).foregroundStyle(.white)
    }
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
