//
//  AkkharaActivityBundle.swift
//  AkkharaActivity
//
//  Draws the dictation Live Activity (DictationActivity.swift), like Superwhisper's:
//  the logo and a dot in the Dynamic Island (green while ready, orange while listening);
//  opened, a Trip.com-style panel: state pill, detail, elapsed time and ⏻.
//

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct AkkharaActivityBundle: WidgetBundle {
    var body: some Widget { DictationLiveActivity() }
}

struct DictationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DictationActivityAttributes.self) { context in
            DictationPanel.lockScreen(context.attributes, listening: context.state.listening, logo: Image("ActivityLogo"))
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        logo
                        Text("Akkhara").font(.headline)
                    }
                    .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    DictationPanel.pill(context.attributes, listening: context.state.listening).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        if !context.state.listening { Text(context.attributes.detail).font(.subheadline) }
                        DictationPanel.tiles(context.attributes)
                    }
                    .padding(.horizontal, 6).foregroundStyle(.white)
                }
            } compactLeading: {
                logo
            } compactTrailing: {
                dot(context)
            } minimal: {
                dot(context)
            }
        }
    }

    private var logo: some View {
        Image("ActivityLogo").resizable().scaledToFit().frame(width: 24, height: 24)
    }

    /// Green while the microphone is held and waiting, orange while listening.
    private func dot(_ context: ActivityViewContext<DictationActivityAttributes>) -> some View {
        Circle().fill(context.state.listening ? Color.orange : Color(red: 0.2, green: 0.6, blue: 0.5)).frame(width: 8, height: 8)
    }
}
