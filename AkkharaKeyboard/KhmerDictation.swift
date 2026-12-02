import ActivityKit
import AVFoundation
import Combine
import CryptoKit
import UIKit
import whisper

/// On-device Khmer dictation: records from the mic and transcribes with the fine-tuned Whisper
/// (akkhara-asr) through whisper.cpp. The model isn't in git or in the app: it is downloaded once into
/// Documents from the khmer-voice worker (a private R2 bucket), and a newer one is offered when it exists.
@MainActor
final class KhmerDictation: ObservableObject {
    static let shared = KhmerDictation()
    private var wantsRecording = false
    private var downloadTask: URLSessionDownloadTask?
    private var downloadID: UUID?
    @Published var isRecording = false
    @Published var isBusy = false
    @Published var isTranscribing = false
    /// How long the last decode took, to see whether live previews keep up.
    @Published var timing = ""
    @Published var status = ""
    @Published var recordedSeconds = 0.0
    @Published var text = ""
    /// The last decode, for the characters it was unsure of while `text` still matches it.
    private var heard = Transcript()
    /// The finished recording's phrases, audio and text, when they're kept for donation.
    private var phrases: [(audio: [Float], text: String)] = []
    /// Set each time the keyboard's mic opens the app (nil when opened from the app),
    /// so a request reaches a dictation screen that is already open.
    @Published var keyboardRequest: UUID?
    @Published var error: String?

    @Published var hasModel = KhmerDictation.modelURL != nil
    /// The Core ML encoder beside the model (EncoderPack): the Neural Engine does dictation's heaviest step, even in the background.
    @Published var hasEncoder = KhmerDictation.modelURL.map(EncoderPack.isInstalled) ?? false
    @Published var encoderProgress: Double?
    /// Size of the encoder pack on the worker, when there is one to offer.
    @Published var encoderMB: Int?
    private var encoderTask: URLSessionDownloadTask?
    private var encoderWatch: AnyCancellable?
    @Published var downloadProgress: Double?
    /// A model newer than the one on the phone, from the worker's latest.json (nil when up to date or unknown).
    @Published var update: Latest?
    struct Latest: Decodable { let name: String; let version: Int; let size: Int; let sha256: String; let notes: String }
    static let modelsBase = URL(string: "https://khmer-voice.forcefidele.workers.dev/models/")!
    /// The worker's latest.json still names the Whisper model for builds before the Core ML one; this build follows the
    /// CTC track (Omnilingual, OmniContext), whose models are packed folders (EncoderPack format) unpacked into Documents.
    /// English and French share one multilingual Whisper, on its own track (latest-whisper.json).
    static var isKhmer: Bool { SharedStore.dictationLanguage == "km" }
    private static var manifest: String { isKhmer ? "latest-ctc.json" : "latest-whisper.json" }
    private static var fallback: Latest {
        isKhmer ? Latest(name: "omni-khm-int8-v2.pack.bin", version: 2, size: 321_306_380,
                         sha256: "c7e0664a73b59fc53d55e41597b643817efb4e1b16a6dccb6dff88685adcac7d", notes: "")
                : Latest(name: "ggml-whisper-turbo-q5_0-v1.bin", version: 1, size: 574_041_195, sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2", notes: "")
    }
    /// The file names of the current language's models.
    nonisolated private static func prefixes(khmer: Bool) -> [String] { khmer ? ["omni-khm-", "ggml-khmer-"] : ["ggml-whisper-"] }
    /// The name a download is installed under: a pack unpacks to a folder named without ".pack.bin".
    nonisolated static func installedName(_ name: String) -> String { name.hasSuffix(".pack.bin") ? String(name.dropLast(9)) : name }
    private var latest: Latest?
    private var progressWatch: AnyCancellable?

    var downloadMB: Int { (update ?? latest ?? Self.fallback).size / 1_000_000 }
    var downloadTitle: String {
        if update != nil && hasModel { return String(format: SharedStore.localized(Self.isKhmer ? "Update to Khmer model v%lld (%lld MB)" : "Update to the English & French model v%lld (%lld MB)"), update!.version, downloadMB) }
        return String(format: SharedStore.localized(Self.isKhmer ? "Download the Khmer model (%lld MB)" : "Download the English & French model (%lld MB)"), downloadMB)
    }

    /// Asks the worker which model is current; offers it when the phone has a different one. Quiet when offline.
    func checkForUpdate() async {
        guard let (data, response) = try? await URLSession.shared.data(from: Self.modelsBase.appendingPathComponent(Self.manifest)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let l = try? JSONDecoder().decode(Latest.self, from: data) else { return }
        latest = l
        update = Self.modelURL?.lastPathComponent == Self.installedName(l.name) ? nil : l
        await checkEncoder()
    }

    /// Downloads the current model into Documents (excluded from iCloud backup), checks its SHA-256,
    /// unpacks it when it's a pack, removes every other model (and Whisper encoder), then loads it.
    func download() {
        guard downloadTask == nil, !isRecording, !isBusy else { return }
        let id = UUID()
        downloadID = id
        error = nil; downloadProgress = 0
        let target = update ?? latest ?? Self.fallback
        let family = Self.prefixes(khmer: Self.isKhmer)
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dest = docs.appendingPathComponent(Self.installedName(target.name))
        let task = URLSession.shared.downloadTask(with: Self.modelsBase.appendingPathComponent(target.name)) { tmp, response, err in
            // runs on a background queue: move the file before it's deleted
            var failure = err?.localizedDescription
            if failure == nil, let tmp, (response as? HTTPURLResponse)?.statusCode == 200 {
                do {
                    if !target.sha256.isEmpty, try Self.sha256(of: tmp) != target.sha256 { throw DictationError(SharedStore.localized("The download was corrupted; try again.")) }
                    if target.name.hasSuffix(".pack.bin") { try EncoderPack.unpack(tmp, to: dest) } else {
                        try? FileManager.default.removeItem(at: dest)
                        try FileManager.default.moveItem(at: tmp, to: dest)
                        var url = dest; var values = URLResourceValues(); values.isExcludedFromBackup = true
                        try url.setResourceValues(values)
                    }
                    for old in (try? FileManager.default.contentsOfDirectory(atPath: docs.path)) ?? []
                    where family.contains(where: old.hasPrefix) && old != dest.lastPathComponent {
                        try? FileManager.default.removeItem(at: docs.appendingPathComponent(old))
                    }
                } catch { failure = error.localizedDescription }
            } else if failure == nil { failure = String(format: SharedStore.localized("The server answered %lld."), (response as? HTTPURLResponse)?.statusCode ?? 0) }
            let downloadFailure = failure
            Task { @MainActor in
                guard self.downloadID == id else { return }
                self.downloadTask = nil; self.downloadID = nil
                self.downloadProgress = nil; self.progressWatch = nil
                if let downloadFailure { self.error = String(format: SharedStore.localized("Download failed: %@"), downloadFailure) } else {
                    self.hasModel = true; self.update = nil; self.hasEncoder = false
                    self.publishLanguages()
                    Task { await self.checkEncoder() }
                    self.context = nil; self.loading = nil; self.preload()  // switch to the new model
                }
            }
        }
        progressWatch = task.progress.publisher(for: \.fractionCompleted).receive(on: DispatchQueue.main)
            .sink { [weak self] progress in
                guard let self, self.downloadID == id else { return }
                self.downloadProgress = progress
            }
        downloadTask = task
        task.resume()
    }

    /// Looks for an encoder pack for the model on the phone, to offer when the phone doesn't have it.
    func checkEncoder() async {
        guard Self.isKhmer, let model = Self.modelURL, model.pathExtension == "bin" else { encoderMB = nil; return }   // only Whisper has one
        hasEncoder = EncoderPack.isInstalled(for: model)
        guard !hasEncoder else { encoderMB = nil; return }
        var request = URLRequest(url: Self.modelsBase.appendingPathComponent(EncoderPack.packName(forModel: model.lastPathComponent)))
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength > 0 else { encoderMB = nil; return }
        encoderMB = Int(response.expectedContentLength / 1_000_000)
    }

    /// Downloads the encoder pack and unpacks it beside the model, then reloads the model with it.
    func downloadEncoder() {
        guard encoderTask == nil, let model = Self.modelURL, model.pathExtension == "bin", !isRecording, !isBusy else { return }
        error = nil; encoderProgress = 0
        let name = EncoderPack.packName(forModel: model.lastPathComponent)
        let task = URLSession.shared.downloadTask(with: Self.modelsBase.appendingPathComponent(name)) { tmp, response, err in
            var failure = err?.localizedDescription
            if failure == nil, let tmp, (response as? HTTPURLResponse)?.statusCode == 200 {
                do { try EncoderPack.unpack(tmp, to: EncoderPack.directory(for: model)) } catch { failure = error.localizedDescription }
            } else if failure == nil { failure = String(format: SharedStore.localized("The server answered %lld."), (response as? HTTPURLResponse)?.statusCode ?? 0) }
            let encoderFailure = failure
            Task { @MainActor in
                self.encoderTask = nil; self.encoderWatch = nil; self.encoderProgress = nil
                if let encoderFailure, (err as? URLError)?.code != .cancelled {
                    self.error = String(format: SharedStore.localized("Download failed: %@"), encoderFailure)
                } else if encoderFailure == nil {
                    self.hasEncoder = true; self.encoderMB = nil
                    self.context = nil; self.loading = nil; self.preload()   // whisper.cpp finds the encoder when it loads the model
                }
            }
        }
        encoderWatch = task.progress.publisher(for: \.fractionCompleted).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.encoderProgress = $0 }
        encoderTask = task
        task.resume()
    }

    /// Megabytes the model and its encoder take on the phone.
    var installedMB: Int {
        guard let model = Self.modelURL else { return 0 }
        let folder = model.pathExtension == "bin" ? EncoderPack.directory(for: model) : model
        let files = [model] + ((FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? [])
        let bytes = files.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.reduce(0, +)
        return bytes / 1_000_000
    }

    /// Deletes the downloaded model and its encoder to free the space (a model in the bundle stays).
    func removeModel() {
        guard !isRecording, !isBusy, let model = Self.modelURL,
              model.deletingLastPathComponent() != Bundle.main.bundleURL else { return }
        endSession()
        try? FileManager.default.removeItem(at: EncoderPack.directory(for: model))
        try? FileManager.default.removeItem(at: model)
        context = nil; loading = nil
        hasModel = Self.modelURL != nil
        hasEncoder = Self.modelURL.map(EncoderPack.isInstalled) ?? false
        encoderMB = nil
        publishLanguages()
    }

    /// Tells the keyboard which languages can be dictated.
    func publishLanguages() {
        SharedStore.dictationLanguages = (Self.modelURL(khmer: true) != nil ? ["km"] : []) + (Self.modelURL(khmer: false) != nil ? ["en", "fr"] : [])
    }

    /// The language was picked here or on the keyboard: its model replaces the one in memory.
    /// A dictation under way keeps its finished phrases and reads the rest in the new language.
    func setLanguage(_ language: String) {
        guard downloadTask == nil else { return }
        SharedStore.dictationLanguage = language
        context = nil; loading = nil
        latest = nil; update = nil; encoderMB = nil; error = nil
        hasModel = Self.modelURL != nil
        hasEncoder = Self.modelURL.map(EncoderPack.isInstalled) ?? false
        preload()
        Task { await checkForUpdate() }
    }

    /// Dictation was turned off: stop any session and free the model's memory.
    func unload() {
        endSession()
        context = nil; loading = nil
    }

    func cancelEncoderDownload() {
        encoderTask?.cancel()
    }

    func cancelDownload() {
        downloadID = nil
        downloadTask?.cancel()
        downloadTask = nil
        progressWatch = nil
        downloadProgress = nil
    }

    nonisolated private static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 8 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private let engine = AVAudioEngine()
    private var liveSession: LiveDictationSession?
    private var inferenceCancellation: WhisperCancellation?
    private var recordingID: UUID?
    // Made at the first dictation: whisper.cpp sets its backends up (Metal shaders, ~0.3 s) the first
    // time either model loads, and that should happen in the background model load, not on the main thread.
    private lazy var pauses = SpeechPauses()
    private var context: SpeechModel?
    private var loading: Task<SpeechModel?, Never>?

    /// The microphone is held open (the tap just drops audio between dictations),
    /// so the keyboard can start and stop dictating while the app is in the background.
    @Published private(set) var sessionOn = false
    /// A dictation started from the keyboard: the session outlives each recording.
    private(set) var keepSessionAlive = false
    private var heartbeat: Timer?
    private var idleClose: Timer?
    private var commandObserver: DarwinObserver?
    private var textWatch: AnyCancellable?
    private static let idleSeconds: TimeInterval = 300

    /// Starts loading the model once in the background; live decoding awaits it.
    /// `warmUp` (the app opened, or dictation was turned on): load on the CPU, which the keyboard's
    /// background dictation uses. At the default priority: dictation got slow when the model loaded at .utility.
    func preload(warmUp: Bool = false) {
        guard context == nil, loading == nil, let url = Self.modelURL else { return }
        let gpu = warmUp ? false : wantsGPU
        loading = Task.detached {
            let began = Date()
            let loaded = Self.load(url, gpu: gpu)
            DictationLink.log("A", String(format: "model loaded in %.1f s (%@)", Date().timeIntervalSince(began), loaded?.usesGPU == true ? "GPU" : "CPU"))
            return loaded
        }
        Task { if let ctx = await loading?.value { context = ctx } }
    }

    /// A keyboard session is about to run in the background, so it loads on the CPU up front:
    /// loading on the GPU and reloading after the swipe back made the first dictation's words arrive late.
    private var wantsGPU: Bool { !keepSessionAlive && UIApplication.shared.applicationState == .active }

    /// The model on the backend that works now: Metal while the app is in front, the
    /// CPU in the background, where iOS refuses GPU work. Reloads when that changes.
    private func contextForDecode() async -> SpeechModel? {
        await loading?.value
        let gpu = wantsGPU
        if let context, context.usesGPU == gpu || !WhisperContext.hasGPU || context is OmniContext { return context }
        guard let url = Self.modelURL else { return context }
        loading = Task.detached { Self.load(url, gpu: gpu) }
        context = await loading?.value
        return context
    }

    /// The last omni-khm-* model directory (Core ML, OmniContext) in Documents, else the last ggml-khmer-*.bin
    /// (whisper.cpp), else the same in the app bundle, so a test build can swap models without a code change.
    static var modelURL: URL? { modelURL(khmer: isKhmer) }
    static func modelURL(khmer: Bool) -> URL? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for dir in [docs, Bundle.main.bundleURL] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            let last = { (match: (String) -> Bool) in names.filter(match).sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }).last }
            if let name = prefixes(khmer: khmer).lazy.compactMap({ prefix in last { $0.hasPrefix(prefix) && (prefix == "omni-khm-" || $0.hasSuffix(".bin") && !$0.contains("encoder")) } }).first {
                return dir.appendingPathComponent(name)
            }
        }
        return nil
    }

    nonisolated private static func load(_ url: URL, gpu: Bool) -> SpeechModel? {
        url.lastPathComponent.hasPrefix("omni-khm-") ? OmniContext(directory: url)
            : WhisperContext(path: url.path, gpu: gpu, language: url.lastPathComponent.hasPrefix("ggml-khmer-") ? "km" : SharedStore.dictationLanguage)
    }

    func start() {
        guard hasModel, !isRecording, !isBusy, !wantsRecording, downloadProgress == nil else { return }
        wantsRecording = true
        error = nil
        AVAudioSession.sharedInstance().requestRecordPermission { granted in  // iOS 16 target: AVAudioApplication is 17+
            Task { @MainActor in
                guard self.wantsRecording else { return }
                self.wantsRecording = false
                if granted { self.record() }
                else { self.error = SharedStore.localized("Microphone access is off. Turn it on in Settings › Akkhara.") }
            }
        }
    }

    private func record() {
        do {
            try openSession()
            beginCapture()
        } catch {
            closeSession()
            cancelRecording()
            self.error = error.localizedDescription
        }
    }

    private func openSession() throws {
        guard !sessionOn else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw DictationError(SharedStore.localized("No microphone is available. Check your audio input and try again."))
        }
        let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: inFormat, to: outFormat) else { throw DictationError("Can't convert \(inFormat) to 16 kHz") }
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / inFormat.sampleRate) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return buffer
            }
            let chunk = Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
            Task { @MainActor in
                guard let self, self.isRecording else { return }   // between dictations the audio is dropped
                #if DEBUG
                let chunk = self.fileChunk(replacing: chunk)
                #endif
                self.recordedSeconds += Double(chunk.count) / 16_000
                self.liveSession?.append(chunk)
                if self.keepSessionAlive { self.shareLevel(of: chunk) }
                if self.autoStop.hears(chunk) { self.stopByItself() }
            }
        }
        try engine.start()
        sessionOn = true
        NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        if keepSessionAlive { startHeartbeat(); DictationLink.state = .ready; showActivity() }
    }

    private func beginCapture() {
        idleClose?.invalidate()
        autoStop = DictationAutoStop()
        recordingID = UUID()
        beginLiveTranscription()
        recordedSeconds = 0
        #if DEBUG
        fileAt = 0
        #endif
        isRecording = true
        if keepSessionAlive {
            updateActivity()
            DictationLink.loading = !(context.map { $0.usesGPU == wantsGPU || !WhisperContext.hasGPU || $0 is OmniContext } ?? false)
            // Say Listening… once the model is in, not only after the first decode, which waits for speech.
            if DictationLink.loading, let loading {
                Task { [weak self] in
                    _ = await loading.value
                    if self?.keepSessionAlive == true { DictationLink.loading = false }
                }
            }
            DictationLink.committed = ""
            DictationLink.state = .listening
            textWatch = $text.sink { DictationLink.partial = $0 }
        }
    }

    #if DEBUG
    /// UI tests only (-dictationFile <16 kHz mono WAV>): the microphone's audio is swapped for the file's, at the
    /// same pace, then silence, so a simulator dictation runs the real model on known speech.
    private lazy var fileAudio: [Float]? = UserDefaults.standard.string(forKey: "dictationFile").flatMap { path in
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil else { return nil }
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
    private var fileAt = 0

    private func fileChunk(replacing chunk: [Float]) -> [Float] {
        guard let file = fileAudio else { return chunk }
        defer { fileAt += chunk.count }
        return (fileAt..<fileAt + chunk.count).map { $0 < file.count ? file[$0] : 0 }
    }
    #endif

    private var interrupted = false

    /// A call or Siri took the microphone: end the dictation instead of recording silence.
    /// A brief interruption (the screenshot sound) ends within moments with shouldResume: pick the microphone up again.
    @objc private func audioInterrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let resume = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
            .map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
        DictationLink.log("A", "interruption \(type == .began ? "began" : "ended"), resume \(resume)")
        Task { @MainActor in
            if type == .began {
                self.interrupted = true
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if self.interrupted && self.sessionOn { self.cancelRecording(); self.closeSession() }
            } else if self.interrupted {
                self.interrupted = false
                guard resume, self.sessionOn else { self.cancelRecording(); self.closeSession(); return }
                do {
                    try AVAudioSession.sharedInstance().setActive(true)
                    try self.engine.start()
                } catch {
                    self.cancelRecording(); self.closeSession()
                }
            }
        }
    }

    private var autoStop = DictationAutoStop()

    /// A forgotten microphone: finish as if the user had, so the words so far still arrive.
    private func stopByItself() {
        DictationLink.log("A", String(format: "auto-stop after %.0f s of audio", recordedSeconds))
        if keepSessionAlive { finishForKeyboard() } else { stop() }
    }

    private var levelSharedAt = Date.distantPast

    /// The chunk's loudness for the keyboard's bars: -55 dB (quiet room) to -10 dB (close speech) as 0...1.
    private func shareLevel(of chunk: [Float]) {
        guard Date().timeIntervalSince(levelSharedAt) > 0.08, !chunk.isEmpty else { return }
        levelSharedAt = Date()
        DictationLink.level = Double(min(max((DictationAutoStop.decibels(of: chunk) + 55) / 45, 0), 1))
    }

    private func startHeartbeat() {
        heartbeat?.invalidate()
        DictationLink.heartbeat = Date()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DictationLink.heartbeat = Date()
            // Darwin notifications can be missed while the app is in the background.
            // The command stays in the App Group until it is consumed.
            Task { @MainActor in self?.handleCommand() }
        }
    }

    private func closeSession() {
        heartbeat?.invalidate(); heartbeat = nil
        idleClose?.invalidate(); idleClose = nil
        textWatch = nil
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
        if sessionOn {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        sessionOn = false
        if keepSessionAlive { DictationLink.state = .off; DictationLink.partial = ""; DictationLink.loading = false; DictationLink.heartbeat = nil; endActivities() }
        keepSessionAlive = false
    }

    // MARK: Started from the keyboard

    /// The keyboard's mic opened the app: hold the microphone, start dictating, and
    /// answer the keyboard's commands until the session ends.
    func openKeyboardSession() {
        keepSessionAlive = true
        if context?.usesGPU == true, loading != nil { context = nil; loading = nil }   // reload on the CPU while the mic permission and session start
        preload()
        if commandObserver == nil {
            commandObserver = DarwinObserver(DictationLink.commandNotification) { [weak self] in self?.handleCommand() }
        }
        text = ""
        start()
    }

    /// Ending while words are on the way (the Live Activity's ⏻) still hands them to the keyboard.
    func endSession() {
        DictationLink.log("A", "session ended, recording \(isRecording), text \(text.count) chars")
        if keepSessionAlive, isRecording, !text.isEmpty { deliver() }
        cancelRecording()
        closeSession()
    }

    private func handleCommand() {
        DictationDonation.collect()
        guard keepSessionAlive, let command = DictationLink.takeCommand() else { return }
        DictationLink.log("A", "command \(command.rawValue): recording \(isRecording), text \(text.count) chars")
        switch command {
        case .start:
            guard sessionOn, !isRecording, !isBusy else { return }
            text = ""
            error = nil
            beginCapture()
        case .finish:
            finishForKeyboard()
        case .cancel:
            cancelRecording()
            text = ""
            DictationLink.state = .ready
        case .end:
            endSession()
        case .language:
            setLanguage(SharedStore.dictationLanguage)
        }
    }

    /// Hands the text to the keyboard, with the characters to underline unless it was edited here,
    /// and the phrases' audio held for donation while the text is still theirs.
    private func deliver() {
        let kept = phrases.map(\.text).joined(separator: " ") == text ? phrases : []
        phrases = []
        var end = -1
        let ends = kept.map { end += 1 + ($0.text as NSString).length; return end }
        // No closing stop on a short phrase (double space types one); a stop between phrases stays.
        let sent = text.hasSuffix("។") ? String(text.dropLast()) : text
        let length = (sent as NSString).length
        let id = DictationLink.deliver(sent, unsure: heard.text == text ? heard.unsure : [], phraseEnds: ends.map { min($0, length) },
                                      reviewEvidence: heard.text == text ? heard.reviewEvidence : [])
        if !kept.isEmpty { DictationDonation.hold(id, phrases: kept.map(\.audio)) }
    }

    private func beginLiveTranscription() {
        preload()
        let cancellation = WhisperCancellation()
        inferenceCancellation = cancellation
        phrases = []
        let session = LiveDictationSession(text: text, analyze: pauses.map { vad in { vad.analyze($0) } }) { [weak self] audio in
            let context = await self?.contextForDecode()
            await MainActor.run { if self?.keepSessionAlive == true { DictationLink.loading = false } }
            if context == nil { DictationLink.log("A", "no model context") }
            try Task.checkCancellation()
            guard let context else { throw DictationError(SharedStore.localized("Couldn't load the voice model. Try downloading it again.")) }
            let start = Date()
            let experimental = SharedStore.experimentalDictationSuggestions && self?.keepSessionAlive == true
            let text = await Task.detached {
                if let omni = context as? OmniContext {
                    return omni.transcribe(audio, cancellation: cancellation, reviewEnabled: experimental)
                }
                return context.transcribe(audio, cancellation: cancellation)
            }.value
            let wall = Date().timeIntervalSince(start), seconds = Double(audio.count) / 16_000
            let (encode, decode) = context.lastTimings
            await MainActor.run {
                let line = String(format: "Last decode %.1f s for %.1f s of audio (%@, encoder %.1f s, text %.1f s)",
                                  wall, seconds, context.usesGPU ? "GPU" : "CPU", encode / 1000, decode / 1000)
                self?.timing = line
                DictationLink.log("A", line)
            }
            return text
        }
        session.onText = { [weak self] in self?.heard = $0; self?.text = $0.text }
        session.onCommitted = { [weak self] in if self?.keepSessionAlive == true { DictationLink.committed = $0.hasSuffix("។") ? String($0.dropLast()) : $0 } }
        session.keepsPhrases = keepSessionAlive && DictationDonation.isOn && Self.isKhmer
        session.onDecoding = { [weak self] decoding in
            self?.isTranscribing = decoding
            self?.status = SharedStore.localized("Updating live text…")
        }
        session.onError = { [weak self] error in
            DictationLink.log("A", "decode failed: \(error.localizedDescription)")
            self?.error = error.localizedDescription
            self?.cancelRecording()
        }
        liveSession = session
    }

    private func finishForKeyboard() {
        // A second finish must not publish a partial result while the first awaits decoding.
        guard !isBusy, DictationLink.state != .processing else { return }
        guard isRecording else {
            cancelRecording() // also cancel a start still waiting for microphone permission
            return deliver()
        }
        isBusy = true
        DictationLink.state = .processing
        // The final decode gets a few seconds; past that (the CPU is slow in the
        // background) or if it fails, the live text so far is what's delivered, so the
        // keyboard never waits forever.
        Task {
            let giveUp = Task {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                if !Task.isCancelled { cancelRecording() }
            }
            let finished = await finishRecording()
            giveUp.cancel()
            DictationLink.log("A", "final decode \(finished ? "done" : "cut short"), delivering \(text.count) chars, error \(error ?? "none")")
            deliver()
        }
    }

    func stop() {
        guard isRecording else { return }
        endRecording()
        isBusy = true
        Task { _ = await finishRecording() }
    }

    /// Also used by Copy / Use text, so finishing never requires a separate tap.
    func finishRecording() async -> Bool {
        wantsRecording = false
        guard let session = liveSession else { return true }
        if isRecording { endRecording() }
        isBusy = true
        await session.finish()
        guard liveSession === session else { return false }
        phrases = session.phrases
        isBusy = false
        isTranscribing = false
        liveSession = nil
        if !session.recognizedSpeech, error == nil {
            error = SharedStore.localized("No speech was recognized. Try speaking again in a quieter place.")
        }
        return true
    }

    func cancelRecording() {
        wantsRecording = false
        if isRecording { endRecording() }
        inferenceCancellation?.cancel()
        liveSession?.cancel()
        liveSession = nil
        isBusy = false
        isTranscribing = false
    }

    // MARK: Live Activity

    /// Shown while the session holds the microphone, with ⏻ to end it (DictationActivity.swift).
    /// Started here, while the keyboard's mic has the app in front: iOS won't start one from the background.
    private func showActivity() {
        guard #available(iOS 17.0, *) else { return }
        EndDictationIntent.onEnd = { [weak self] in self?.endSession() }
        endActivities()
        let attributes = DictationActivityAttributes(
            readyText: SharedStore.localized("Ready"), listeningText: SharedStore.localized("Listening…"),
            detail: SharedStore.localized("Tap the mic on the keyboard to dictate"),
            endLabel: SharedStore.localized("Turn dictation off"))
        _ = try? Activity.request(attributes: attributes, content: .init(state: .init(listening: isRecording), staleDate: nil))
    }

    private func updateActivity() {
        guard #available(iOS 17.0, *) else { return }
        let state = DictationActivityAttributes.ContentState(listening: isRecording)
        Task { for activity in Activity<DictationActivityAttributes>.activities { await activity.update(.init(state: state, staleDate: nil)) } }
    }

    private func endActivities() {
        guard #available(iOS 17.0, *) else { return }
        // Taken now: one started right after this mustn't be ended with them.
        let activities = Activity<DictationActivityAttributes>.activities
        Task { for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) } }
    }

    private func endRecording() {
        recordingID = nil
        isRecording = false
        guard keepSessionAlive else { return closeSession() }
        updateActivity()
        idleClose?.invalidate()
        idleClose = Timer.scheduledTimer(withTimeInterval: Self.idleSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.endSession() }
        }
    }

}

/// Ends a dictation nobody is using: after 30 s quieter than speech, or 10 minutes in all.
/// (A simulator left listening to the room decoded for 4.5 hours at 250% CPU.)
struct DictationAutoStop {
    /// Calibration knob: a quiet room is about -55 dB, speech at arm's length -35 to -20 dB.
    static let quietBelow: Float = -40
    var silenceLimit = 30.0
    var lengthLimit = 600.0
    private var quiet = 0.0
    private var total = 0.0

    static func decibels(of chunk: [Float]) -> Float {
        guard !chunk.isEmpty else { return -120 }
        let rms = (chunk.reduce(0) { $0 + $1 * $1 } / Float(chunk.count)).squareRoot()
        return 20 * log10(max(rms, 1e-6))
    }

    /// Takes 16 kHz audio; true once the recording should stop.
    mutating func hears(_ chunk: [Float]) -> Bool {
        let seconds = Double(chunk.count) / 16_000
        total += seconds
        quiet = Self.decibels(of: chunk) < Self.quietBelow ? quiet + seconds : 0
        return quiet >= silenceLimit || total >= lengthLimit
    }
}

struct DictationError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// whisper.cpp context. Used from one task at a time.
final class WhisperContext: @unchecked Sendable {
    nonisolated(unsafe) private let ctx: OpaquePointer
    nonisolated private let decodeLock = NSLock()
    /// Encoder and text-decoder milliseconds of the last transcribe().
    nonisolated(unsafe) private(set) var lastTimings: (encode: Float, decode: Float) = (0, 0)

    #if targetEnvironment(simulator)
    nonisolated static let hasGPU = false   // Simulator Metal shared-memory buffers cannot load this large model.
    #else
    nonisolated static let hasGPU = true
    #endif
    nonisolated let usesGPU: Bool
    nonisolated private let language: String

    nonisolated init?(path: String, gpu: Bool = true, language: String = "km") {
        self.language = language
        var params = whisper_context_default_params()
        params.use_gpu = gpu && Self.hasGPU
        usesGPU = params.use_gpu
        guard let ctx = whisper_init_from_file_with_params(path, params) else { return nil }
        self.ctx = ctx
    }

    deinit { whisper_free(ctx) }

    nonisolated func transcribe(_ samples: [Float], cancellation: WhisperCancellation = WhisperCancellation()) -> Transcript {
        decodeLock.lock()
        defer { decodeLock.unlock() }
        guard !cancellation.isCancelled else { return Transcript() }
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(max(1, min(6, ProcessInfo.processInfo.activeProcessorCount - 2)))
        // Full audio context, as in the FLEURS scores: shortening it for short clips costs accuracy.
        params.no_timestamps = true
        params.abort_callback_user_data = Unmanaged.passUnretained(cancellation).toOpaque()
        params.abort_callback = { data in
            guard let data else { return false }
            return Unmanaged<WhisperCancellation>.fromOpaque(data).takeUnretainedValue().isCancelled
        }
        let runnersUp = RunnersUp()
        params.logits_filter_callback_user_data = Unmanaged.passUnretained(runnersUp).toOpaque()
        params.logits_filter_callback = { ctx, _, _, n, logits, data in
            guard let ctx, let logits, let data else { return }
            Unmanaged<RunnersUp>.fromOpaque(data).takeUnretainedValue().record(step: Int(n), logits: logits, count: Int(whisper_token_eot(ctx)))
        }
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.print_special = false
        params.translate = false
        params.temperature_inc = 0  // greedy, no temperature fallback: what the FLEURS scores used
        return withExtendedLifetime((cancellation, runnersUp)) {
            language.withCString { lang in
                params.language = lang
                whisper_reset_timings(ctx)
                let ok = samples.withUnsafeBufferPointer { whisper_full(ctx, params, $0.baseAddress, Int32($0.count)) }
                if let t = whisper_get_timings(ctx)?.pointee { lastTimings = (t.encode_ms, t.decode_ms + t.batchd_ms + t.prompt_ms) }
                guard ok == 0 else { return Transcript() }
                // Raw bytes, as a segment or token boundary can fall inside a multi-byte Khmer character.
                var tokens: [(bytes: [UInt8], p: Float, runnerUp: [UInt8]?)] = []
                let eot = whisper_token_eot(ctx), segments = whisper_full_n_segments(ctx)
                // Each 30 s pass is one segment here; if they don't line up, there are no runners-up.
                let passes = runnersUp.passes.count == Int(segments) ? runnersUp.passes : []
                for i in 0..<segments {
                    for j in 0..<whisper_full_n_tokens(ctx, i) {
                        let id = whisper_full_get_token_id(ctx, i, j)
                        guard id < eot, let s = whisper_token_to_str(ctx, id) else { continue }
                        var runnerUp: [UInt8]?
                        if Int(i) < passes.count, Int(j) < passes[Int(i)].count, passes[Int(i)][Int(j)].best == id,
                           let r = whisper_token_to_str(ctx, passes[Int(i)][Int(j)].second) {
                            runnerUp = Self.bytes(r)
                        }
                        tokens.append((Self.bytes(s), whisper_full_get_token_p(ctx, i, j), runnerUp))
                    }
                }
                var result = Self.transcript(of: tokens)
                if language != "km" { result.unsure = [] }   // the review underlines Khmer
                return result
            }
        }
    }

    nonisolated private static func bytes(_ s: UnsafePointer<CChar>) -> [UInt8] {
        Array(UnsafeBufferPointer(start: UnsafeRawPointer(s).assumingMemoryBound(to: UInt8.self), count: strlen(s)))
    }

    /// Below this, a character is about as likely wrong as right (on FLEURS clips, 57% of them were).
    nonisolated static let unsureBelow: Float = 0.5

    /// The text of decoded tokens, and its characters the model gave under `unsureBelow` (the product
    /// of its tokens' odds), with the character it nearly wrote: the runner-up of a token inside it.
    nonisolated static func transcript(of tokens: [(bytes: [UInt8], p: Float, runnerUp: [UInt8]?)]) -> Transcript {
        var bytes: [UInt8] = [], owner: [Int] = []
        for (t, token) in tokens.enumerated() {
            bytes += token.bytes
            owner += Array(repeating: t, count: token.bytes.count)
        }
        var result = Transcript(), length = 0, i = 0
        while i < bytes.count {
            let lead = bytes[i]
            let n = lead < 0x80 ? 1 : lead >> 5 == 0b110 ? 2 : lead >> 4 == 0b1110 ? 3 : lead >> 3 == 0b11110 ? 4 : 1
            // The model can emit a broken byte sequence: it is dropped.
            guard i + n <= bytes.count, let character = String(bytes: bytes[i..<i + n], encoding: .utf8) else { i += 1; continue }
            if length == 0, character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { i += n; continue }
            let span = i..<i + n
            let inside = Set(owner[span])
            if inside.reduce(Float(1), { $0 * tokens[$1].p }) < unsureBelow {
                var instead = ""
                // The least sure token wholly inside the character, swapped for its runner-up.
                if let t = inside.filter({ owner.firstIndex(of: $0)! >= span.lowerBound && owner.lastIndex(of: $0)! < span.upperBound })
                                 .min(by: { tokens[$0].p < tokens[$1].p }),
                   let runnerUp = tokens[t].runnerUp {
                    let start = owner.firstIndex(of: t)!
                    var swapped = Array(bytes[span])
                    swapped.replaceSubrange(start - i..<start - i + tokens[t].bytes.count, with: runnerUp)
                    instead = String(bytes: swapped, encoding: .utf8) ?? ""
                    if instead.count != 1 || instead == character { instead = "" }
                }
                let utf16 = (character as NSString).length
                result.unsure.append(DictationLink.Unsure(range: NSRange(location: length, length: utf16), instead: instead))
            }
            result.text += character
            length += (character as NSString).length
            i += n
        }
        let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = (trimmed as NSString).length
        return Transcript(text: trimmed, unsure: result.unsure.filter { NSMaxRange($0.range) <= kept })
    }
}

/// The two likeliest text tokens at each decoding step, per 30 s pass, from whisper.cpp's logits
/// callback (greedy, one decoder: each step is the token at that index of the pass's segment).
final class RunnersUp: @unchecked Sendable {
    nonisolated(unsafe) private(set) var passes: [[(best: whisper_token, second: whisper_token)]] = []

    nonisolated init() {}

    nonisolated func record(step: Int, logits: UnsafeMutablePointer<Float>, count: Int) {
        if step == 0 || passes.isEmpty { passes.append([]) }
        var best: (Int32, Float) = (-1, -.infinity), second: (Int32, Float) = (-1, -.infinity)
        for i in 0..<count where logits[i] > second.1 {
            if logits[i] > best.1 { second = best; best = (Int32(i), logits[i]) } else { second = (Int32(i), logits[i]) }
        }
        // ponytail: a step index past what's recorded (a decoder restart) just leaves later tokens without a runner-up.
        if step == passes[passes.count - 1].count { passes[passes.count - 1].append((best.0, second.0)) }
    }
}

/// whisper.cpp reads this from its worker thread; cancellation never races a decode.
final class WhisperCancellation: @unchecked Sendable {
    nonisolated private let lock = NSLock()
    nonisolated(unsafe) private var cancelled = false
    nonisolated var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }
    nonisolated init() {}
    nonisolated func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
    }
}

/// Silero voice activity detection (through whisper.cpp) to find where phrases end.
/// Not thread-safe: call from one actor.
final class SpeechPauses {
    private let vad: OpaquePointer

    init?() {
        guard let path = Bundle.main.path(forResource: "silero-vad", ofType: "bin") else { return nil }
        var params = whisper_vad_default_context_params()
        params.use_gpu = false
        params.n_threads = 2
        guard let vad = whisper_vad_init_from_file_with_params(path, params) else { return nil }
        self.vad = vad
    }

    deinit { whisper_vad_free(vad) }

    /// A phrase ends where speech stops for 0.6 s; cut a little into that silence.
    func analyze(_ samples: [Float]) -> (speech: Bool, cut: Int?) {
        var params = whisper_vad_default_params()
        params.min_silence_duration_ms = 600
        params.speech_pad_ms = 100
        guard let segments = samples.withUnsafeBufferPointer({
            whisper_vad_segments_from_samples(vad, params, $0.baseAddress, Int32($0.count))
        }) else { return (true, nil) }   // unsure: treat as speech, never drop audio
        defer { whisper_vad_free_segments(segments) }
        let count = Int(whisper_vad_segments_n_segments(segments))
        guard count > 0 else { return (false, nil) }
        // Segment times are in centiseconds.
        func sample(_ t: Float) -> Int { Int(t * 160) }
        var cut: Int?
        for i in 0..<count {
            let end = sample(whisper_vad_segments_get_segment_t1(segments, Int32(i)))
            let next = i + 1 < count ? sample(whisper_vad_segments_get_segment_t0(segments, Int32(i + 1))) : samples.count
            if next - end >= 9_600 { cut = min(end + 4_800, next) }
        }
        return (true, cut)
    }
}
