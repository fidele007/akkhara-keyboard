//
//  AkkharaActivityBundle.swift
//  AkkharaActivity
//
//  Draws the dictation Live Activity (DictationActivity.swift), like Superwhisper's:
//  the logo and a dot in the Dynamic Island (orange while on, red while listening),
//  "On" and ⏻ when it opens.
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
            HStack(spacing: 12) {
                logo
                Text(context.attributes.onText).font(.headline)
                dot(context)
                Spacer()
                power(context)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
            .foregroundStyle(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 10) {
                        logo
                        Text(context.attributes.onText).font(.headline).lineLimit(1).fixedSize()
                    }
                    .padding(.leading, 6).frame(maxHeight: .infinity)
                    // Khmer "recording" is wider than the space beside the camera.
                    .dynamicIsland(verticalPlacement: .belowIfTooWide)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    power(context).padding(.trailing, 6)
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

    /// Orange while the microphone is held, red while listening.
    private func dot(_ context: ActivityViewContext<DictationActivityAttributes>) -> some View {
        Circle().fill(context.state.listening ? Color.red : .orange).frame(width: 8, height: 8)
    }

    private func power(_ context: ActivityViewContext<DictationActivityAttributes>) -> some View {
        Button(intent: EndDictationIntent()) {
            Image(systemName: "power")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 50, height: 50)
                .background(Color.orange.opacity(0.22), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(context.attributes.endLabel)
    }
}
