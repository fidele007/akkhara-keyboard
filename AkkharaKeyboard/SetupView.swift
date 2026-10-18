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
    private let lastPage = 4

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
                features.tag(1)
                stepPage(1, "Open Settings › General › Keyboard › Keyboards.", .settingsPath) {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Open Settings", systemImage: "arrow.up.forward.app")
                    }
                }
                .tag(2)
                stepPage(2, "Tap “Add New Keyboard” and choose Akkhara.", .addKeyboard) { EmptyView() }.tag(3)
                stepPage(3, "In any app, tap the 🌐 globe key to switch to Akkhara Keyboard.", .globe) { EmptyView() }.tag(4)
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
            AnimatedLogo()
            Text("Welcome to Akkhara Keyboard").font(.largeTitle.bold()).multilineTextAlignment(.center)
            Text("A Khmer and Latin keyboard that suggests, corrects and learns as you type, entirely on your device.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 40)
    }

    /// What sets Akkhara apart: three of the Tips demos, shown open.
    private var features: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Typing, made easier").font(.title.bold())
                feature("Type a Khmer word in Latin letters to get it in Khmer script.", "character.bubble", .roman)
                feature("Swipe across the letters to type a whole word, then tap a suggestion to correct it.", "scribble.variable", .swipe)
                feature("Flick a consonant up to type its subscript, such as ្រ.", "arrow.up", .flick)
                Text("It learns your words and fixes mistakes from context. Nothing leaves your device.")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 80)
        }
    }

    private func feature(_ text: LocalizedStringKey, _ icon: String, _ demo: TipDemo.Kind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: icon)
            TipDemo(kind: demo)
        }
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

/// The logo as a key that gets pressed now and then: it dips, then springs back
/// with a small wobble. Reduce Motion holds it still.
private struct AnimatedLogo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3)
            // Down for 0.15 s from t = 1.5, then a damped wobble back up.
            let press = t < 1.5 || reduceMotion ? 0 : t < 1.65 ? (t - 1.5) / 0.15 : exp(-5 * (t - 1.65)) * cos(14 * (t - 1.65))
            Image("TipLogo").resizable().scaledToFit()
                .frame(width: 120, height: 120)
                .scaleEffect(x: 1 + 0.04 * press, y: 1 - 0.08 * press, anchor: .bottom)
                .rotationEffect(.degrees(-3 * press))
        }
    }
}

/// A looping sketch of the iOS screens a setup step goes through, driven by
/// the clock like TipDemo. The iOS screens are drawn with their English
/// names: iOS has no Khmer interface, so that is what most users see.
struct SetupDemo: View {
    enum Kind { case settingsPath, addKeyboard, globe }

    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var period: Double { kind == .globe ? 4 : 5 }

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
            .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityHidden(true)
    }

    /// 0...1 progress of `p` through the window a...b.
    private func seg(_ p: Double, _ a: Double, _ b: Double) -> Double { min(max((p - a) / (b - a), 0), 1) }

    // MARK: - Step 1: Settings › General › Keyboard › Keyboards

    // The screens as iOS 26 shows them, checked on the simulator.
    private func settingsPath(_ p: Double) -> some View {
        let screens: [(title: String, groups: [[Row]], tap: String?)] = [
            ("Settings", [[Row("General", icon: ("gearshape", .gray)), Row("Accessibility", icon: ("accessibility", .blue)),
                           Row("Action Button", icon: ("arrow.right.to.line", .blue))]], "General"),
            ("General", [[Row("Fonts", icon: ("textformat", .gray)), Row("Keyboard", icon: ("keyboard", .gray)),
                          Row("Language & Region", icon: ("globe", .blue))]], "Keyboard"),
            // The Keyboard row opens a screen titled Keyboards.
            ("Keyboards", [[Row("Keyboards", value: "2")], [Row("Text Replacement")]], "Keyboards"),
        ]
        let index = min(Int(p * Double(screens.count)), screens.count - 1)
        let t = p * Double(screens.count) - Double(index)
        let screen = screens[index]
        return settingsScreen(screen.title, root: index == 0, groups: screen.groups, tapped: t > 0.55 && t < 0.8 ? screen.tap : nil)
            .offset(x: index == 0 ? 0 : 40 * (1 - seg(t, 0, 0.15)))
            .opacity(index == 0 ? 1 : seg(t, 0, 0.15))
    }

    // MARK: - Step 2: Add New Keyboard › អក្ខរ-Akkhara

    private func addKeyboard(_ p: Double) -> some View {
        let list = [[Row("English (US)"), Row("Emoji", chevron: false)], [Row("Add New Keyboard", action: true)]]
        return Group {
            if p < 0.3 {
                settingsScreen("Keyboards", edit: true, groups: list,
                               tapped: p > 0.12 && p < 0.26 ? "Add New Keyboard" : nil)
            } else if p < 0.65 {
                settingsScreen("Add New Keyboard", header: "Third-Party Keyboards",
                               groups: [[Row("អក្ខរ-Akkhara", chevron: false)]],
                               tapped: p > 0.45 && p < 0.6 ? "អក្ខរ-Akkhara" : nil)
                    .opacity(seg(p, 0.3, 0.38))
            } else {
                settingsScreen("Keyboards", edit: true,
                               groups: [[Row("English (US)"), Row("អក្ខរ-Akkhara", detail: "Khmer"), Row("Emoji", chevron: false)],
                                        [Row("Add New Keyboard", action: true)]])
                    .opacity(seg(p, 0.65, 0.73))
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
        /// The row's icon tile: an SF Symbol on a colour.
        var icon: (symbol: String, color: Color)? = nil

        init(_ name: String, value: String? = nil, detail: String? = nil, action: Bool = false,
             chevron: Bool = true, icon: (symbol: String, color: Color)? = nil) {
            self.name = name
            self.value = value
            self.detail = detail
            self.action = action
            self.chevron = chevron && !action
            self.icon = icon
        }
    }

    /// A screen as iOS 27 draws it: the root has a large title, a pushed one a round back
    /// button and a small centred title, over rounded (a lone row: pill-shaped) groups.
    private func settingsScreen(_ title: String, root: Bool = false, edit: Bool = false, header: String? = nil,
                                groups: [[Row]], footer: String? = nil, tapped: String? = nil) -> some View {
        VStack(alignment: .center, spacing: 8) {
            if root {
                Text(verbatim: title).font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 4).padding(.top, 2)
            } else {
                ZStack {
                    Text(verbatim: title).font(.footnote.weight(.semibold))
                    HStack {
                        glassButton { Image(systemName: "chevron.left").font(.caption.weight(.semibold)) }
                        Spacer()
                        if edit { glassButton { Text("Edit").font(.caption) } }
                    }
                }
            }
            if let header {
                Text(verbatim: header).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
            }
            ForEach(groups.indices, id: \.self) { g in
                let rows = groups[g]
                VStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { i in
                        let row = rows[i]
                        HStack(spacing: 8) {
                            if let icon = row.icon {
                                Image(systemName: icon.symbol).font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white)
                                    .frame(width: 20, height: 20)
                                    .background(icon.color.gradient, in: RoundedRectangle(cornerRadius: 5))
                            }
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
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .font(.footnote)
                        .padding(.horizontal, 12)
                        .frame(height: row.detail == nil ? 34 : 42)
                        .background(row.name == tapped ? Color.primary.opacity(0.14) : .clear)
                        .overlay(alignment: .trailing) {
                            Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26)
                                .padding(.trailing, 60).opacity(row.name == tapped ? 1 : 0)
                        }
                        if i < rows.count - 1 { Divider().padding(.leading, row.icon == nil ? 12 : 40) }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: rows.count == 1 ? 17 : 14))
            }
            if let footer {
                Text(verbatim: footer).font(.system(size: 9)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            }
        }
        .frame(maxWidth: .infinity)
        // Every screen takes the tallest one's height, so the list doesn't jump.
        .frame(height: 190, alignment: .top)
    }

    private func glassButton<C: View>(@ViewBuilder _ label: () -> C) -> some View {
        label()
            .padding(.horizontal, 8)
            .frame(minWidth: 26, minHeight: 26)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
    }
}
