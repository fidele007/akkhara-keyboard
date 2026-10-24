import SwiftUI

/// The app records because iOS keyboard extensions cannot access the microphone.
struct DictationView: View {
    let dismiss: () -> Void
    @StateObject private var dictation = KhmerDictation.shared
    @State private var copied = false
    @FocusState private var editingTranscript: Bool
    @Environment(\.scenePhase) private var scenePhase

    /// The string in the app's language (Text(String) is not looked up in the catalog).
    private func tr(_ key: String, _ args: CVarArg...) -> String {
        String(format: SharedStore.localized(key), arguments: args)
    }

    private var fromKeyboard: Bool { dictation.keyboardRequest != nil }
    private var hasText: Bool { !dictation.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var recordingTime: String {
        let seconds = Int(dictation.recordedSeconds)
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    /// Shown when the keyboard's mic opened the app: it is holding the microphone, and
    /// the keyboard now starts, finishes and cancels dictation from the other app.
    private var flowCard: some View {
        VStack(spacing: 20) {
            Image(systemName: dictation.isRecording ? "waveform" : "checkmark.circle.fill")
                .font(.system(size: 56)).foregroundStyle(dictation.isRecording ? Color.accentColor : .green)
            Text(tr(dictation.isRecording ? "Listening…" : dictation.isBusy ? "Transcribing…" : "Dictation is on"))
                .font(.title2.bold())
            Text(tr("Swipe right along the bottom edge of the screen to go back to your app, then tap ✓ on the keyboard when you finish. Dictation stays on for five minutes after you stop."))
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if !dictation.text.isEmpty {
                Text(dictation.text).font(.title3).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !dictation.timing.isEmpty {
                Text(dictation.timing).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            Button(tr("End dictation")) { dictation.endSession(); dismiss() }
                .buttonStyle(.bordered).accessibilityIdentifier("endDictation")
        }
        .padding(20).frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        .accessibilityIdentifier("dictationFlow")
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
                            Text(tr("Speak in Khmer")).font(.title2.bold())
                            Text(tr("Your voice stays on this device."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }

                    if !dictation.hasModel || dictation.update != nil || dictation.downloadProgress != nil {
                        downloadCard
                    }
                    if dictation.hasModel, !dictation.hasEncoder, dictation.encoderMB != nil || dictation.encoderProgress != nil {
                        encoderCard
                    }
                    if let error = dictation.error {
                        Label(error, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline).foregroundStyle(.red)
                            .accessibilityIdentifier("dictationError")
                    }
                    if dictation.hasModel {
                        if fromKeyboard {
                            flowCard
                        } else {
                            transcriptCard
                            Text(tr("Text updates as you speak. Pause briefly between phrases. Finish dictation to edit, or tap Copy text when you’re done."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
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
            .navigationTitle(tr("Khmer dictation"))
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
            }
            .safeAreaInset(edge: .bottom) {
                if dictation.hasModel, !fromKeyboard { recordingControls }
            }
        }
        .task(id: dictation.keyboardRequest) {
            dictation.preload()
            // Each keyboard request is a fresh dictation, not the last one's text.
            if fromKeyboard && dictation.hasModel { dictation.openKeyboardSession() }
            await dictation.checkForUpdate()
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

    private var downloadCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(tr(dictation.hasModel ? "Model update available" : "Set up offline dictation"),
                  systemImage: "arrow.down.circle")
                .font(.headline)
            Text(tr("Download the Khmer voice model once. Use Wi-Fi for the %lld MB download.", dictation.downloadMB))
                .font(.subheadline).foregroundStyle(.secondary)
            if let progress = dictation.downloadProgress {
                ProgressView(value: progress)
                HStack {
                    Text(progress >= 1 ? tr("Verifying download…") : tr("Downloading… %lld%%", Int(progress * 100)))
                        .font(.caption).monospacedDigit()
                    Spacer()
                    Button(tr("Cancel download")) { dictation.cancelDownload() }
                        .font(.caption)
                }
                Text(tr("You can close this screen while the download continues. Keep Akkhara open to let it finish."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Button { dictation.download() } label: {
                    Text(dictation.hasModel ? tr("Update model") : tr("Download model · %lld MB", dictation.downloadMB))
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("downloadDictationModel")
            }
        }
        .padding(20)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private var encoderCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(tr("Faster dictation"), systemImage: "bolt.fill").font(.headline)
            Text(tr("Download the speed-up once (%lld MB). It lets dictation keep up while Akkhara runs in the background, using the phone's Neural Engine.", dictation.encoderMB ?? 0))
                .font(.subheadline).foregroundStyle(.secondary)
            if let progress = dictation.encoderProgress {
                ProgressView(value: progress)
                HStack {
                    Text(progress >= 1 ? tr("Unpacking…") : tr("Downloading… %lld%%", Int(progress * 100))).font(.caption).monospacedDigit()
                    Spacer()
                    Button(tr("Cancel download")) { dictation.cancelEncoderDownload() }.font(.caption)
                }
            } else {
                Button { dictation.downloadEncoder() } label: {
                    Text(tr("Download speed-up · %lld MB", dictation.encoderMB ?? 0))
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("downloadDictationEncoder")
            }
        }
        .padding(20)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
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
                } else if !dictation.isBusy {
                    Label(tr("Offline"), systemImage: "checkmark.shield").font(.caption).foregroundStyle(.secondary)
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
                    Text(tr(dictation.isRecording ? "Speak naturally. Your words appear here as you speak." : "Your Khmer text will appear here. Tap the microphone to begin."))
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
