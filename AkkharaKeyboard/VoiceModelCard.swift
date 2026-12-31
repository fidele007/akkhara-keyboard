//
//  VoiceModelCard.swift
//  AkkharaKeyboard
//
//  The dictation model at a glance: what it is, how big, how fast, with one
//  button to download, update or remove it, and the Neural Engine speed-up
//  beside it. Shown in Khmer dictation and in the walkthrough.
//

import SwiftUI

struct VoiceModelCard: View {
    /// In a sheet: no card background of its own.
    var plain = false
    @StateObject private var dictation = KhmerDictation.shared
    @State private var confirmRemove = false
    @State private var checking = false
    /// What the last check for updates found, when it's no update.
    @State private var checkResult: String?

    private func tr(_ key: String, _ args: CVarArg...) -> String {
        String(format: SharedStore.localized(key), arguments: args)
    }

    /// The installed model is Whisper (ggml-khmer-*.bin, with an optional Neural Engine encoder); otherwise it is,
    /// or the download will be, Omnilingual (omni-khm-*, Core ML on the CPU, no encoder).
    private var whisper: Bool { KhmerDictation.modelURL?.pathExtension == "bin" }

    /// "ggml-khmer-turbo-q5_0-v1.bin" / "omni-khm-int8-v2" → "v1" / "v2".
    private var version: String? {
        KhmerDictation.modelURL?.deletingPathExtension().lastPathComponent
            .split(separator: "-").last.flatMap { $0.hasPrefix("v") ? String($0) : nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "waveform")
                    .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr(KhmerDictation.isKhmer ? "Khmer voice model" : "English & French voice model")).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    Text(verbatim: [whisper ? "Whisper turbo" : "Omnilingual", version].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                status
            }

            VStack(spacing: 0) {
                row(tr("Size")) {
                    Text(verbatim: "\(dictation.hasModel ? dictation.installedMB : dictation.downloadMB) MB")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Divider()
                row(tr("Speed")) { bars(dictation.hasEncoder || !whisper ? 5 : 3) }
                Divider()
                row(tr("Works offline")) { Image(systemName: "checkmark").foregroundStyle(.green) }
                if dictation.hasModel && whisper {
                    Divider()
                    row(tr("Neural Engine speed-up")) { encoder }
                }
            }
            .font(.subheadline)

            mainButton
            if dictation.hasModel && dictation.downloadProgress == nil && dictation.update == nil { updateCheck }
        }
        .padding(20)
        .background(plain ? Color.clear : Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
        .confirmationDialog(tr("Remove the voice model?"), isPresented: $confirmRemove, titleVisibility: .visible) {
            Button(tr("Remove (%lld MB)", dictation.installedMB), role: .destructive) { dictation.removeModel() }
        } message: {
            Text(tr("Dictation won't work until you download it again."))
        }
    }

    @ViewBuilder private var status: some View {
        if let progress = dictation.downloadProgress {
            percent(progress, size: 30)
        } else if dictation.hasModel {
            Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
        } else {
            Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var encoder: some View {
        if dictation.hasEncoder {
            Text(tr("Installed")).foregroundStyle(.secondary)
        } else if let progress = dictation.encoderProgress {
            HStack(spacing: 10) {
                percent(progress, size: 22)
                Button { dictation.cancelEncoderDownload() } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(.secondary).accessibilityLabel(tr("Cancel download"))
            }
        } else if let mb = dictation.encoderMB {
            Button(tr("Get · %lld MB", mb)) { dictation.downloadEncoder() }
                .font(.subheadline.bold()).buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
                .accessibilityIdentifier("downloadDictationEncoder")
        } else {
            Text(verbatim: "—").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var mainButton: some View {
        if let progress = dictation.downloadProgress {
            Button(role: .cancel) { dictation.cancelDownload() } label: {
                Text(progress >= 1 ? tr("Verifying download…") : tr("Cancel download"))
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule)
            .disabled(progress >= 1)
        } else if !dictation.hasModel || dictation.update != nil {
            Button { dictation.download() } label: {
                Text(dictation.hasModel ? tr("Update model") : tr("Download model · %lld MB", dictation.downloadMB))
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .accessibilityIdentifier("downloadDictationModel")
        } else {
            Button(role: .destructive) { confirmRemove = true } label: {
                Text(tr("Remove (%lld MB)", dictation.installedMB))
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.red)
            .disabled(dictation.isRecording || dictation.isBusy)
            .accessibilityIdentifier("removeDictationModel")
        }
    }

    private var updateCheck: some View {
        VStack(spacing: 6) {
            Button {
                checking = true
                Task {
                    let checked = await dictation.checkForUpdate()
                    checkResult = checked ? "Voice model is up to date" : "Couldn’t check for updates. Try again."
                    checking = false
                }
            } label: {
                Text(tr(checking ? "Checking for updates…" : "Check for updates")).font(.subheadline)
            }
            .buttonStyle(.borderless).disabled(checking)
            if !checking, let checkResult {
                Text(tr(checkResult)).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// "15 %" beside a ring filling up, as model pickers show a download.
    private func percent(_ progress: Double, size: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: "\(Int(progress * 100)) %").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            ZStack {
                Circle().stroke(Color.primary.opacity(0.15), lineWidth: 3)
                Circle().trim(from: 0, to: progress)
                    .stroke(Color.primary.opacity(0.7), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut, value: progress)
            }
            .frame(width: size, height: size)
        }
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "\(Int(progress * 100)) %"))
    }

    private func row(_ title: String, @ViewBuilder _ value: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            value()
        }
        .frame(minHeight: 40)
    }

    /// Five dashes, `filled` of them lit, as model pickers show speed.
    private func bars(_ filled: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<5) { i in
                Capsule().fill(i < filled ? Color.accentColor : Color.primary.opacity(0.15)).frame(width: 18, height: 4)
            }
        }
        .accessibilityElement().accessibilityLabel(Text(verbatim: "\(filled)/5"))
    }
}
