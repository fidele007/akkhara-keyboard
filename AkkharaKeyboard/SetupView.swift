//
//  SetupView.swift
//  AkkharaKeyboard
//
//  The walkthrough shown on first launch, and again from Getting started on
//  the home screen: a welcome, then how to add the keyboard one step at a
//  time, each with a looping animation of the screens it goes through, then
//  an optional detour through setting up dictation.
//

import AVFoundation
import SwiftUI

struct OnboardingView: View {
    let onDone: () -> Void
    @State private var page = Step.welcome
    /// The dictation pages join the walk only when asked for, so adding the keyboard stays short.
    @State private var withDictation = false
    @State private var micAllowed = AVAudioSession.sharedInstance().recordPermission == .granted
    @State private var leftForSettings = false
    @StateObject private var dictation = KhmerDictation.shared
    @Environment(\.scenePhase) private var scenePhase

    enum Step: Int, CaseIterable { case welcome, features, settings, globe, dictation, microphone, model, howTo }

    private var steps: [Step] { withDictation ? Step.allCases : Array(Step.allCases[...Step.dictation.rawValue]) }
    private var index: Int { steps.firstIndex(of: page) ?? 0 }
    private var isLast: Bool { page == steps.last }

    private func go(_ step: Step) { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { page = step } }
    private func next() { if isLast { onDone() } else { go(steps[index + 1]) } }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                PageDots(count: steps.count, index: index)
                HStack {
                    Button { go(steps[max(index - 1, 0)]) } label: {
                        Image(systemName: "chevron.left").font(.title3.weight(.medium)).frame(width: 44, height: 44)
                    }
                    .opacity(index > 0 ? 1 : 0).disabled(index == 0)
                    .accessibilityLabel(Text("Back"))
                    Spacer()
                    Button("Skip", action: onDone)
                        .foregroundStyle(.secondary)
                        .opacity(isLast ? 0 : 1).disabled(isLast)
                }
            }
            .tint(.primary)
            .padding(.horizontal, 16)
            .frame(height: 44)

            TabView(selection: $page) {
                ForEach(steps, id: \.self) { content($0).tag($0) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            buttons.padding(.horizontal, 24)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onChange(of: scenePhase) { phase in
            // Back from Settings: on to the next step.
            if phase == .active, leftForSettings {
                leftForSettings = false
                if page == .settings { next() }
            }
        }
    }

    @ViewBuilder private func content(_ step: Step) -> some View {
        switch step {
        case .welcome:
            hero("Welcome to Akkhara Keyboard",
                 "A Khmer and Latin keyboard that suggests, corrects and learns as you type, entirely on your device.") {
                AnimatedLogo()
            }
        case .features: features
        case .settings:
            card("Open Akkhara’s settings, tap Keyboards, then turn on both toggles.") {
                SetupDemo(kind: .toggles)
                Label("Full Access lets Akkhara keep what you copy and dictate with the app. Nothing you type leaves your device.",
                      systemImage: "lock.shield")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .globe: card("In any app, tap the 🌐 globe key to switch to Akkhara Keyboard.") { SetupDemo(kind: .globe) }
        case .dictation:
            VStack(spacing: 14) {
                Text("Dictate with your voice").font(.largeTitle.bold())
                Text("Speak, and the keyboard types it for you. It runs on your device and works offline. You can also set it up later.")
                    .foregroundStyle(.secondary)
                DictationDemo(kind: .keyboard)
                    .padding(12)
                    .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(.white, lineWidth: 3))
                    .padding(.horizontal, 28).padding(.top, 10)
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24).padding(.top, 20)
        case .microphone:
            hero("Allow Akkhara to use your microphone",
                 "Your voice is turned into text on this device. Nothing is sent anywhere.") {
                WaveBars().frame(height: 170)
            }
        case .model:
            card("Download the voice model once. Dictation works offline after that.") {
                VoiceModelCard(plain: true).padding(-20)
                if let error = dictation.error {
                    Label(error, systemImage: "exclamationmark.circle.fill").font(.footnote).foregroundStyle(.red)
                }
            }
        case .howTo:
            VStack(spacing: 0) {
                card("Tap the mic on the keyboard. Akkhara opens and listens: swipe back to your app, talk, then tap the mic again to type it.", vertical: 6) {
                    DictationDemo(kind: .handoff)
                }
                card("When you’re done, tap ⏻ in the Dynamic Island or on the Lock Screen to turn the microphone off.", vertical: 6) {
                    DictationDemo(kind: .power)
                }
            }
            .padding(.top, 6).padding(.bottom, 12)
        }
    }

    /// The button under every page, with a second line kept for a quieter choice so pages don't jump.
    private var buttons: some View {
        VStack(spacing: 0) {
            switch page {
            case .welcome: primary("Get started", action: next)
            case .settings:
                primary("Open Settings") {
                    leftForSettings = true
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            case .dictation:
                primary("Set up dictation") {
                    withDictation = true
                    DispatchQueue.main.async { go(.microphone) }
                }
                .accessibilityIdentifier("setUpDictation")
            case .microphone where !micAllowed:
                primary("Allow") {
                    AVAudioSession.sharedInstance().requestRecordPermission { granted in
                        DispatchQueue.main.async { micAllowed = granted; next() }
                    }
                }
            case .howTo: primary("Done", action: onDone)
            default: secondary(page == .model && !dictation.hasModel ? "Download later" : "Next", action: next)
            }
            Group {
                switch page {
                case .settings: Button("Next", action: next)
                case .dictation: Button("Not now", action: onDone)
                default: Color.clear
                }
            }
            .foregroundStyle(.secondary)
            .frame(height: 44)
        }
    }

    private func primary(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 56)
                .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func secondary(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 56)
                .background(Color.white.opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    /// A big title over the art, for pages that introduce something.
    private func hero(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey, @ViewBuilder art: () -> some View) -> some View {
        VStack(spacing: 16) {
            Spacer()
            art()
            Text(title).font(.largeTitle.bold())
            Text(subtitle).foregroundStyle(.secondary)
            Spacer()
            Spacer()
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
    }

    /// A step: what to do on top, the animation of it below, on a rounded card.
    private func card(_ title: LocalizedStringKey, vertical: CGFloat = 12, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 12) { content() }.frame(maxHeight: .infinity)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .padding(.horizontal, 20).padding(.vertical, vertical)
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
            .padding(.vertical, 12)
        }
    }

    private func feature(_ text: LocalizedStringKey, _ icon: String, _ demo: TipDemo.Kind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: icon)
            TipDemo(kind: demo)
        }
    }
}

/// Where the walkthrough is: the page you're on drawn long, the ones behind brighter than the ones ahead.
private struct PageDots: View {
    let count: Int
    let index: Int

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(i == index ? 0.8 : i < index ? 0.45 : 0.18))
                    .frame(width: i == index ? 30 : 8, height: 8)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: index)
        .animation(.easeInOut, value: count)
        .accessibilityElement()
        .accessibilityLabel(Text("Page \(index + 1) of \(count)"))
    }
}

/// A row of bars rising and falling like a voice, fading out downwards. Reduce Motion holds it still.
private struct WaveBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<34, id: \.self) { i in
                    let x = Double(i)
                    let level = 0.55 + 0.25 * sin(x * 0.45 + t * 2.1) + 0.15 * sin(x * 1.3 - t * 3.4)
                    Capsule().fill(Color.white.opacity(0.4)).frame(width: 4, height: 170 * level)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true)
    }
}

/// Looping sketches of dictating from the keyboard: tapping the mic, going back to
/// your app while Akkhara listens, and turning the microphone off.
struct DictationDemo: View {
    enum Kind { case keyboard, handoff, power }

    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let phrase = Array("សួស្ដី អ្នកសុខសប្បាយទេ")

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            let p = reduceMotion ? 0.6 : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) / 6
            Group {
                switch kind {
                case .keyboard: keyboard(p)
                case .handoff: handoff(p)
                case .power: power(p)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func seg(_ p: Double, _ a: Double, _ b: Double) -> Double { min(max((p - a) / (b - a), 0), 1) }
    private func spoken(_ fraction: Double) -> String { String(phrase.prefix(Int(Double(phrase.count) * fraction))) }

    /// Tap the mic, speak, tap the mic again: the words land in the field.
    private func keyboard(_ p: Double) -> some View {
        let listening = p > 0.25 && p < 0.82
        return VStack(spacing: 10) {
            field(p >= 0.82 ? String(phrase) : "")
            keys(mic: listening ? .listening : p > 0.25 ? .on : .off,
                 micTapped: (p > 0.14 && p < 0.23) || (p > 0.72 && p < 0.8),
                 panel: listening ? AnyView(panel(spoken(seg(p, 0.3, 0.68)), listening: true)) : nil)
        }
    }

    /// Akkhara listens in its own screen; a swipe along the bottom edge goes back to your app, where the keyboard shows the words.
    private func handoff(_ p: Double) -> some View {
        let swiped = seg(p, 0.35, 0.55)
        return GeometryReader { geo in
            ZStack {
                VStack(spacing: 8) {
                    Image(systemName: "waveform").font(.system(size: 34)).foregroundStyle(.tint)
                    Text("Listening…").font(.headline)
                    HStack(spacing: 5) {
                        Circle().fill(.orange).frame(width: 6, height: 6)
                        Text("Akkhara is on")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(x: -swiped * geo.size.width)
                keys(mic: .listening, micTapped: false, panel: AnyView(panel(spoken(seg(p, 0.55, 0.95)), listening: true)))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .offset(x: (1 - swiped) * geo.size.width)
                VStack {
                    Spacer()
                    Capsule().fill(Color.primary.opacity(0.6)).frame(width: 80, height: 4)
                        .overlay(alignment: .leading) {
                            Circle().fill(Color.primary.opacity(0.35)).frame(width: 26, height: 26)
                                .offset(x: -10 + 80 * seg(p, 0.3, 0.55))
                                .opacity(p > 0.25 && p < 0.58 ? 1 : 0)
                        }
                        .opacity(1 - swiped)
                }
            }
        }
        .frame(height: 190)
        .clipped()
    }

    /// The Live Activity in the Dynamic Island, open: ⏻ is tapped and it shrinks back to the bare island.
    private func power(_ p: Double) -> some View {
        let off = p > 0.5
        return ZStack(alignment: .top) {
            Capsule().fill(.black).frame(width: 110, height: 32)
            HStack(spacing: 10) {
                Image("TipLogo").resizable().scaledToFit().frame(width: 26, height: 26)
                Text("Ready").font(.headline).foregroundStyle(.white)
                Spacer()
                Image(systemName: "power").font(.system(size: 18, weight: .semibold)).foregroundStyle(.orange)
                    .frame(width: 44, height: 44)
                    .background(Color.orange.opacity(0.22), in: Circle())
                    .overlay { tap(p > 0.32 && p < 0.47) }
            }
            .padding(.leading, 18).padding(.trailing, 10)
            .frame(height: 64)
            .background(.black, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .scaleEffect(x: off ? 0.35 : 1, y: off ? 0.5 : 1, anchor: .top)
            .opacity(off ? 0 : 1)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: off)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .top)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func field(_ text: String) -> some View {
        HStack {
            Text(verbatim: text.isEmpty ? " " : text).font(.subheadline)
            Spacer()
            Image(systemName: "arrow.up.circle.fill").foregroundStyle(.secondary)
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(height: 36)
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.2)))
    }

    /// The mic as the keyboard draws it: orange while Akkhara holds the microphone, a red waveform while listening.
    private enum Mic { case off, on, listening }

    /// The keyboard: logo and mic on top, then the keys or, while dictating, the panel.
    private func keys(mic: Mic, micTapped: Bool, panel: AnyView?) -> some View {
        VStack(spacing: 6) {
            HStack {
                Image("TipLogo").resizable().scaledToFit().frame(width: 22, height: 22)
                Spacer()
                Image(systemName: mic == .listening ? "waveform" : mic == .on ? "mic.fill" : "mic")
                    .foregroundStyle(mic == .listening ? Color.red : mic == .on ? .orange : .primary)
                    .frame(width: 30, height: 30)
                    .overlay { tap(micTapped) }
            }
            .padding(.horizontal, 4)
            ZStack {
                GridPreview(grid: KeyboardLayouts.grid(language: .khmer, page: .normal), rowHeight: 26)
                    .opacity(panel == nil ? 1 : 0)
                panel
            }
            .frame(height: 4 * 26 + 3 * 4)
        }
        .padding(8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func panel(_ text: String, listening: Bool) -> some View {
        VStack(spacing: 4) {
            HStack {
                round("xmark", filled: false)
                Spacer()
                round("checkmark", filled: true)
            }
            Spacer(minLength: 0)
            Text(listening ? "Listening…" : "Dictation is on").font(.caption.weight(.medium))
            Text(verbatim: text.isEmpty ? " " : text).font(.subheadline).lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private func round(_ symbol: String, filled: Bool) -> some View {
        Image(systemName: symbol).font(.caption.weight(.bold))
            .foregroundStyle(filled ? Color(.secondarySystemBackground) : .primary)
            .frame(width: 40, height: 30)
            .background(filled ? Color.primary : Color.primary.opacity(0.15), in: Capsule())
    }

    private func tap(_ on: Bool) -> some View {
        Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).opacity(on ? 1 : 0)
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
    enum Kind { case toggles, globe }

    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var period: Double { kind == .globe ? 4 : 6 }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            // Reduce Motion holds the step's last screen.
            let p = reduceMotion ? 0.99 : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            Group {
                switch kind {
                case .toggles: toggles(p)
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

    // MARK: - Step 1: the app's Keyboards page in Settings

    /// Akkhara's own page in Settings (where Open Settings lands): Keyboards is tapped, then
    /// Akkhara's toggle goes on, Allow Full Access appears under it and goes on too.
    private func toggles(_ p: Double) -> some View {
        guard p >= 0.3 else {
            return AnyView(settingsScreen("Akkhara Keyboard", header: "Allow Akkhara Keyboard to access",
                                          groups: [[Row("Keyboards", icon: ("keyboard", .gray)), Row("Siri", icon: ("mic.fill", .purple)),
                                                    Row("Search", icon: ("magnifyingglass", .gray))]],
                                          tapped: p > 0.14 && p < 0.27 ? "Keyboards" : nil))
        }
        let added = p > 0.5, full = p > 0.78
        let rows = [Row("Akkhara Keyboard", toggle: added)] + (added ? [Row("Allow Full Access", icon: ("keyboard", .gray), toggle: full)] : [])
        let tapped = p > 0.4 && p < 0.5 ? "Akkhara Keyboard" : p > 0.67 && p < 0.78 ? "Allow Full Access" : nil
        return AnyView(settingsScreen("Keyboards", groups: [rows],
                                      footer: "When using one of these keyboards, the keyboard can access all the data you type.",
                                      tapped: tapped)
            .offset(x: 40 * (1 - seg(p, 0.3, 0.36)))
            .opacity(seg(p, 0.3, 0.36))
            .animation(.easeInOut(duration: 0.2), value: added)
            .animation(.easeInOut(duration: 0.2), value: full))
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
        /// A switch, on or off, in place of the chevron.
        var toggle: Bool? = nil

        init(_ name: String, value: String? = nil, detail: String? = nil, action: Bool = false,
             chevron: Bool = true, icon: (symbol: String, color: Color)? = nil, toggle: Bool? = nil) {
            self.name = name
            self.value = value
            self.detail = detail
            self.action = action
            self.chevron = chevron && !action && toggle == nil
            self.icon = icon
            self.toggle = toggle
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
                            if let on = row.toggle {
                                Capsule().fill(on ? Color.accentColor : Color.primary.opacity(0.16))
                                    .frame(width: 38, height: 22)
                                    .overlay(alignment: on ? .trailing : .leading) {
                                        Capsule().fill(.white).frame(width: 24, height: 18).padding(2)
                                    }
                            }
                        }
                        .font(.footnote)
                        .padding(.horizontal, 12)
                        .frame(height: row.detail == nil ? 34 : 42)
                        .background(row.name == tapped ? Color.primary.opacity(0.14) : .clear)
                        .overlay(alignment: .trailing) {
                            Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26)
                                .padding(.trailing, row.toggle == nil ? 60 : 18).opacity(row.name == tapped ? 1 : 0)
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
