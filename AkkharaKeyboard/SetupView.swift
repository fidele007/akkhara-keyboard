//
//  SetupView.swift
//  AkkharaKeyboard
//
//  The walkthrough shown on first launch, and again from Getting started on
//  the home screen: a welcome, then how to add the keyboard one step at a
//  time, each with a looping animation of the screens it goes through.
//

import SwiftUI

struct OnboardingView: View {
    let onDone: () -> Void
    @State private var page = 0
    private let lastPage = 3

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip", action: onDone).opacity(page < lastPage ? 1 : 0)
            }
            .padding(.horizontal, 20)
            .frame(height: 44)

            TabView(selection: $page) {
                welcome.tag(0)
                stepPage(1, "Open Settings › General › Keyboard › Keyboards.", .settingsPath) {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Open Settings", systemImage: "arrow.up.forward.app")
                    }
                }
                .tag(1)
                stepPage(2, "Tap “Add New Keyboard” and choose Akkhara.", .addKeyboard) { EmptyView() }.tag(2)
                stepPage(3, "In any app, tap the 🌐 globe key to switch to Akkhara Keyboard.", .globe) { EmptyView() }.tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                if page < lastPage { withAnimation { page += 1 } } else { onDone() }
            } label: {
                Text(page < lastPage ? "Continue" : "Get started").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Image("TipLogo").resizable().scaledToFit().frame(width: 120, height: 120)
            Text("Welcome to Akkhara Keyboard").font(.largeTitle.bold()).multilineTextAlignment(.center)
            Text("A Khmer and Latin keyboard that suggests, corrects and learns as you type, entirely on your device.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 40)
    }

    private func stepPage(_ number: Int, _ text: LocalizedStringKey, _ demo: SetupDemo.Kind,
                          @ViewBuilder extra: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            stepRow(number, text).font(.title3)
            SetupDemo(kind: demo)
            extra()
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 40)
    }
}

/// A looping sketch of the iOS screens a setup step goes through, driven by
/// the clock like TipDemo. The iOS screens are drawn with their English
/// names: iOS has no Khmer interface, so that is what most users see.
struct SetupDemo: View {
    enum Kind { case settingsPath, addKeyboard, globe }

    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var period: Double { kind == .settingsPath ? 6 : 4 }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            // Reduce Motion holds the step's last screen.
            let p = reduceMotion ? 0.99 : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            Group {
                switch kind {
                case .settingsPath: settingsPath(p)
                case .addKeyboard: addKeyboard(p)
                case .globe: globe(p)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityHidden(true)
    }

    /// 0...1 progress of `p` through the window a...b.
    private func seg(_ p: Double, _ a: Double, _ b: Double) -> Double { min(max((p - a) / (b - a), 0), 1) }

    // MARK: - Step 1: Settings › General › Keyboard › Keyboards

    // The screens as iOS 26 shows them, checked on the simulator.
    private func settingsPath(_ p: Double) -> some View {
        let screens: [(title: String, groups: [[Row]], tap: String?)] = [
            ("Settings", [[Row("General"), Row("Accessibility"), Row("Action Button")]], "General"),
            ("General", [[Row("Fonts"), Row("Keyboard"), Row("Language & Region")]], "Keyboard"),
            // The Keyboard row opens a screen titled Keyboards.
            ("Keyboards", [[Row("Keyboards", value: "1")], [Row("Text Replacement")]], "Keyboards"),
            ("Keyboards", [[Row("English (US)")], [Row("Add New Keyboard", action: true)]], "Add New Keyboard"),
        ]
        let index = min(Int(p * Double(screens.count)), screens.count - 1)
        let t = p * Double(screens.count) - Double(index)
        let screen = screens[index]
        return settingsScreen(screen.title, groups: screen.groups, tapped: t > 0.55 && t < 0.8 ? screen.tap : nil)
            .offset(x: index == 0 ? 0 : 40 * (1 - seg(t, 0, 0.15)))
            .opacity(index == 0 ? 1 : seg(t, 0, 0.15))
    }

    // MARK: - Step 2: Add New Keyboard › អក្ខរ-Akkhara

    private func addKeyboard(_ p: Double) -> some View {
        Group {
            if p < 0.5 {
                settingsScreen("Add New Keyboard", header: "Third-Party Keyboards",
                               groups: [[Row("អក្ខរ-Akkhara", chevron: false)]],
                               tapped: p > 0.25 && p < 0.42 ? "អក្ខរ-Akkhara" : nil)
            } else {
                settingsScreen("Keyboards", groups: [[Row("English (US)"), Row("អក្ខរ-Akkhara", detail: "Khmer")],
                                                     [Row("Add New Keyboard", action: true)]])
                    .opacity(seg(p, 0.5, 0.6))
            }
        }
    }

    // MARK: - Step 3: the globe key

    private func globe(_ p: Double) -> some View {
        let switched = p > 0.45
        let down = p > 0.3 && p < 0.42
        return VStack(spacing: 6) {
            HStack {
                if switched {
                    Image("TipLogo").resizable().scaledToFit().frame(width: 24, height: 24)
                }
                Spacer()
            }
            .frame(height: 24)
            GridPreview(grid: KeyboardLayouts.grid(language: switched ? .khmer : .english, page: .normal), rowHeight: 30)
                .frame(height: 4 * 30 + 3 * 4)
            HStack {
                Image(systemName: "globe")
                    .font(.system(size: 20))
                    .frame(width: 34, height: 34)
                    .scaleEffect(down ? 0.85 : 1)
                    .overlay { Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).opacity(down ? 1 : 0) }
                Spacer()
            }
        }
    }

    // MARK: - A Settings screen

    struct Row {
        let name: String
        var value: String? = nil
        var detail: String? = nil
        /// A blue button row, like Add New Keyboard: no chevron.
        var action = false
        var chevron = true

        init(_ name: String, value: String? = nil, detail: String? = nil, action: Bool = false, chevron: Bool = true) {
            self.name = name
            self.value = value
            self.detail = detail
            self.action = action
            self.chevron = chevron && !action
        }
    }

    /// A title over grouped lists, with `tapped` drawn pressed under a finger.
    private func settingsScreen(_ title: String, header: String? = nil, groups: [[Row]],
                                tapped: String? = nil) -> some View {
        VStack(alignment: .center, spacing: 6) {
            Text(verbatim: title).font(.subheadline.bold())
            if let header {
                Text(verbatim: header).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
            }
            ForEach(groups.indices, id: \.self) { g in
                VStack(spacing: 0) {
                    ForEach(groups[g].indices, id: \.self) { i in
                        let row = groups[g][i]
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(verbatim: row.name)
                                    .foregroundStyle(row.action ? Color.accentColor : .primary)
                                if let detail = row.detail {
                                    Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let value = row.value {
                                Text(verbatim: value).foregroundStyle(.secondary)
                            }
                            if row.chevron {
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 10)
                        .frame(height: row.detail == nil ? 30 : 38)
                        .background(row.name == tapped ? Color.primary.opacity(0.12) : .clear)
                        .overlay(alignment: .trailing) {
                            Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26)
                                .padding(.trailing, 60).opacity(row.name == tapped ? 1 : 0)
                        }
                        if i < groups[g].count - 1 { Divider().padding(.leading, 10) }
                    }
                }
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .frame(maxWidth: .infinity)
        // Every screen takes the tallest one's height, so the list doesn't jump.
        .frame(height: 140, alignment: .top)
    }
}
