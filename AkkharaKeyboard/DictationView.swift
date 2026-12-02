import SwiftUI

/// The app records because iOS keyboard extensions cannot access the microphone.
struct DictationView: View {
    @State private var typoCorrection = SharedStore.dictationTypoCorrection
    @State private var experimentalSuggestions = SharedStore.experimentalDictationSuggestions
    let dismiss: () -> Void
    @StateObject private var dictation = KhmerDictation.shared
    @State private var copied = false
    @State private var showModel = false
    @AppStorage(DictationDonation.enabledKey, store: SharedStore.defaults) private var donateDictations = false
    /// Going back to the app the keyboard was in: nil until tried, then whether it is under way.
    @State private var returning: Bool?
    @FocusState private var editingTranscript: Bool
    @Environment(\.scenePhase) private var scenePhase

    /// The string in the app's language (Text(String) is not looked up in the catalog).
    private func tr(_ key: String, _ args: CVarArg...) -> String {
        String(format: SharedStore.localized(key), arguments: args)
    }

    private var languagePicker: some View {
        Picker(tr("Dictation language"), selection: Binding(get: { SharedStore.dictationLanguage }, set: { dictation.setLanguage($0) })) {
            Text(verbatim: "ខ្មែរ").tag("km")
            Text(verbatim: "English").tag("en")
            Text(verbatim: "Français").tag("fr")
        }
        .pickerStyle(.segmented)
        .disabled(dictation.isRecording || dictation.isBusy || dictation.downloadProgress != nil)
        .accessibilityIdentifier("dictationLanguagePicker")
    }

    private var fromKeyboard: Bool { dictation.keyboardRequest != nil }
    private var hasText: Bool { !dictation.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var recordingTime: String {
        let seconds = Int(dictation.recordedSeconds)
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    /// Shown over everything when the keyboard's mic opened the app, like Superwhisper: the app is
    /// holding the microphone, and a hand shows the swipe back to the keyboard, where the keyboard takes over.
    private var flowScreen: some View {
        VStack(spacing: 18) {
            Spacer()
            if returning == false { SwipeBackHint() } else { BackChevrons() }
            HStack(spacing: 8) {
                Circle().fill(dictation.isRecording ? Color.red : .orange).frame(width: 10, height: 10)
                Text(tr("Akkhara is on")).font(.headline)
            }
            Text(tr(returning == false ? "Swipe to return to the keyboard" : "Taking you back…")).foregroundStyle(.secondary)
            if let error = dictation.error {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center)
                    .accessibilityIdentifier("dictationError")
            }
            Spacer()
            Button(tr("End dictation")) { dictation.endSession(); dismiss() }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.white)
                .accessibilityIdentifier("endDictation")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.85).background(.ultraThinMaterial).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("dictationFlow")
    }

    /// Opt-in: the phrases you correct after dictating from the keyboard train the voice model (DictationDonation).
    private var donationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(tr("Help improve dictation"), isOn: $donateDictations)
                .padding(16)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                .accessibilityIdentifier("donateDictations")
            Text(tr("Help improve dictation sends the recording of each phrase you correct after dictating from the keyboard, with your corrected text, to train the Khmer voice model. Recordings are checked by hand before use and may be shared without your name. Don't turn this on if your dictations are private. To have yours deleted, give the code %@.",
                    String(DictationDonation.speaker.prefix(8))))
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.horizontal, 16)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 16) {
                        Image(systemName: "waveform")
                            .font(.system(size: 30, weight: .medium))
                            .foregroundStyle(.tint)
                            .frame(width: 64, height: 64)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr(["en": "Speak in English", "fr": "Speak in French"][SharedStore.dictationLanguage] ?? "Speak in Khmer")).font(.title2.bold())
                            Text(tr(donateDictations && DictationDonation.isAvailable
                                    ? "Phrases you correct are sent to help train the voice model." : "Your voice stays on this device."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }

                    languagePicker

                    if !dictation.hasModel || dictation.update != nil || dictation.downloadProgress != nil
                        || (!dictation.hasEncoder && (dictation.encoderMB != nil || dictation.encoderProgress != nil)) {
                        VoiceModelCard()
                    }
                    if let error = dictation.error {
                        Label(error, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline).foregroundStyle(.red)
                            .accessibilityIdentifier("dictationError")
                    }
                    if dictation.hasModel {
                        transcriptCard
                        Text(tr("Text updates as you speak. Pause briefly between phrases. Finish dictation to edit, or tap Copy text when you’re done."))
                            .font(.footnote).foregroundStyle(.secondary)
                        if KhmerDictation.isKhmer { VStack(alignment: .leading, spacing: 8) {
                            Toggle(tr("Correct possible typos"), isOn: $typoCorrection)
                                .onChange(of: typoCorrection) { SharedStore.dictationTypoCorrection = $0 }
                                .padding(16)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                                .accessibilityIdentifier("dictationTypoCorrection")
                            Text(tr("After dictating, review uncertain words before the text is inserted. Off, dictated text goes straight into the field."))
                                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16)
                            Toggle(tr("Experimental dictation suggestions"), isOn: $experimentalSuggestions)
                                .onChange(of: experimentalSuggestions) { SharedStore.experimentalDictationSuggestions = $0 }
                                .padding(16)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                                .accessibilityIdentifier("experimentalDictationSuggestions")
                            Text(tr("Suggest alternatives for uncertain words in the keyboard review. Tap a suggestion to accept it, or Undo to restore your words."))
                                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16)
                        } }
                        if DictationDonation.isAvailable && KhmerDictation.isKhmer { donationCard }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            Label(tr("Works offline after download"), systemImage: "wifi.slash")
                            Label(tr("Audio is processed on your device"), systemImage: "lock.shield")
                            Label(tr("Edit your words before using them"), systemImage: "text.cursor")
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(tr("Dictation"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(tr("Done")) { editingTranscript = false }
                        .accessibilityIdentifier("finishEditingTranscript")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Close"), action: dismiss).accessibilityIdentifier("closeDictation")
                }
                ToolbarItem(placement: .primaryAction) {
                    if dictation.hasModel {
                        Button { showModel = true } label: { Image(systemName: "cpu") }
                            .accessibilityLabel(tr("Voice model")).accessibilityIdentifier("dictationModel")
                    }
                }
            }
            .sheet(isPresented: $showModel) {
                VoiceModelCard(plain: true).padding(.top, 8)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .safeAreaInset(edge: .bottom) {
                if dictation.hasModel, !fromKeyboard { recordingControls }
            }
        }
        .overlay { if fromKeyboard && dictation.hasModel { flowScreen } }
        .task(id: dictation.keyboardRequest) {
            // A keyboard session loads the model itself, on the CPU it will decode on; a GPU load first would be thrown away.
            if !fromKeyboard { dictation.preload() }
            // Each keyboard request is a fresh dictation, not the last one's text.
            if fromKeyboard && dictation.hasModel { dictation.openKeyboardSession() }
            dictation.publishLanguages()
            await dictation.checkForUpdate()
        }
        .onChange(of: dictation.keyboardRequest) { _ in returning = nil }
        // Listening: back to the app the keyboard was in, where it takes over.
        .onChange(of: dictation.isRecording) { recording in
            guard recording, fromKeyboard, returning == nil else { return }
            returning = true
            HostReturn.shared.returnToHost { opened in returning = opened }
        }
        .onChange(of: dictation.text) { _ in copied = false }
        .onChange(of: dictation.hasModel) { hasModel in
            if hasModel && fromKeyboard { dictation.openKeyboardSession() }
        }
        // A dictation started from the keyboard keeps listening in the background.
        .onChange(of: scenePhase) { phase in
            if phase == .background && !dictation.keepSessionAlive { dictation.cancelRecording() }
        }
        .onDisappear { if !dictation.keepSessionAlive { dictation.cancelRecording() } }
    }

    private var transcriptCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(tr(dictation.isRecording ? "Listening…" : dictation.isBusy ? "Transcribing…" : "Your transcript"),
                      systemImage: dictation.isRecording ? "record.circle" : "text.alignleft")
                    .font(.headline)
                Spacer()
                if dictation.isRecording {
                    Text(recordingTime).font(.subheadline.monospacedDigit()).foregroundStyle(.red)
                }
            }
            .accessibilityIdentifier("dictationStatus")
            if dictation.isTranscribing || dictation.isBusy { ProgressView(dictation.status).font(.caption) }
            if !dictation.timing.isEmpty {
                Text(dictation.timing).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $dictation.text)
                    .focused($editingTranscript)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 180, maxHeight: 260)
                    .disabled(dictation.isRecording || dictation.isBusy)
                    .accessibilityLabel(tr("Dictation transcript"))
                    .accessibilityIdentifier("dictationTranscript")
                if dictation.text.isEmpty {
                    Text(tr(dictation.isRecording ? "Speak naturally. Your words appear here as you speak." : "Your text will appear here. Tap the microphone to begin."))
                        .foregroundStyle(.tertiary).padding(.horizontal, 5).padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(20)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private var recordingControls: some View {
        VStack(spacing: 12) {
            Button {
                editingTranscript = false
                if dictation.isRecording { dictation.stop() }
                else { copied = false; dictation.start() }
            } label: {
                Label(tr(dictation.isRecording ? "Finish dictation" : hasText ? "Record again" : "Start recording"),
                      systemImage: dictation.isRecording ? "stop.fill" : "mic.fill")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(dictation.isRecording ? .red : .accentColor)
            .disabled(dictation.isBusy || dictation.downloadProgress != nil)
            .accessibilityIdentifier("dictationRecord")
            if hasText {
                Button {
                    editingTranscript = false
                    Task {
                        guard await dictation.finishRecording(), hasText else { return }
                        UIPasteboard.general.string = dictation.text
                        copied = true
                    }
                } label: {
                    Label(tr(copied ? "Copied" : "Copy text"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .disabled(dictation.isBusy)
                .accessibilityIdentifier("dictationUseText")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: 620).frame(maxWidth: .infinity)
        .background(.bar)
    }
}

/// Three chevrons lighting up right to left, while Akkhara switches back to your app.
private struct BackChevrons: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            HStack(spacing: 6) {
                ForEach(0..<3) { i in
                    // The wave runs from the right chevron to the left one.
                    let phase = (t - Double(2 - i) * 0.22).truncatingRemainder(dividingBy: 1)
                    let lit = reduceMotion ? 0.6 : 0.25 + 0.75 * max(0, sin((phase < 0 ? phase + 1 : phase) * .pi))
                    Image(systemName: "chevron.left").font(.system(size: 44, weight: .medium)).opacity(lit)
                }
            }
            .foregroundStyle(.white)
            .frame(height: 270)
        }
        .accessibilityHidden(true)
    }
}

/// A phone with a hand swiping right along its bottom edge, again and again. Reduce Motion holds it mid-swipe.
private struct SwipeBackHint: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            // 2.4 s: the hand appears, presses, slides right, lifts, then a pause.
            let t = reduceMotion ? 0.45 : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
            let slide = min(max((t - 0.2) / 0.45, 0), 1)
            let eased = slide * slide * (3 - 2 * slide)
            let shown = t < 0.12 ? t / 0.12 : t < 0.7 ? 1 : max(0, 1 - (t - 0.7) / 0.12)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 5)
                    .frame(width: 150, height: 230)
                Capsule().fill(Color.white.opacity(0.5)).frame(width: 52, height: 5).padding(.bottom, 14)
                Image(systemName: "hand.point.up.left.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(Color(white: 0.75))
                    .scaleEffect(t > 0.12 && t < 0.7 ? 0.92 : 1, anchor: .topLeading)
                    .offset(x: 20 - 40 + 70 * eased, y: 38)
                    .opacity(shown)
            }
            .frame(width: 210, height: 270, alignment: .top)
        }
        .accessibilityHidden(true)
    }
}
