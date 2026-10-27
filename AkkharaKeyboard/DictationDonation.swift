//
//  DictationDonation.swift
//  AkkharaKeyboard
//
//  Opt-in: each phrase dictated from the keyboard is kept as audio until the
//  keyboard inserts the text, then sent with the text as inserted (the review's
//  fixes included) to the khmer-voice Worker, where it waits for review before
//  it trains the voice model. Dictations cancelled in review are never sent.
//  Needs DonationKey.txt (the Worker's DICTATION_KEY, not in git) in the app.
//

import Foundation

enum DictationDonation {
    static let enabledKey = "donateDictations"
    private static let speakerKey = "donationSpeaker"
    private static let upload = URL(string: "https://khmer-voice.forcefidele.workers.dev/api/upload")!

    private static let key = Bundle.main.url(forResource: "DonationKey", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)

    /// False in a build without DonationKey.txt: the setting is hidden.
    static var isAvailable: Bool { !(key ?? "").isEmpty }
    static var isOn: Bool { isAvailable && SharedStore.defaults?.bool(forKey: enabledKey) == true }

    /// The random id the clips go under; its start is the code to ask for their deletion.
    static var speaker: String {
        if let id = SharedStore.defaults?.string(forKey: speakerKey) { return id }
        let id = UUID().uuidString.lowercased()
        SharedStore.defaults?.set(id, forKey: speakerKey)
        return id
    }

    private static let folder: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Donations")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Keeps the audio of dictation `id`'s phrases until the keyboard says how they went in.
    static func hold(_ id: String, phrases: [[Float]]) {
        for (n, audio) in phrases.enumerated() {
            try? wav(audio).write(to: folder.appendingPathComponent("\(id)-\(n).wav"))
        }
    }

    /// Takes the keyboard's inserted phrases, if any, and sends what's ready.
    static func collect() {
        if let (id, phrases) = DictationLink.takeInserted() {
            for (n, text) in phrases.enumerated() {
                let clip = folder.appendingPathComponent("\(id)-\(n).wav")
                let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard FileManager.default.fileExists(atPath: clip.path) else { continue }
                if said.isEmpty || !isOn { try? FileManager.default.removeItem(at: clip); continue }
                try? said.write(to: clip.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
            }
        }
        send()
    }

    /// Uploads the clips that have their text; a clip whose text never came (cancelled, or a day old) is deleted.
    private static func send() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for clip in files where clip.pathExtension == "wav" {
            let label = clip.deletingPathExtension().appendingPathExtension("txt")
            guard let text = try? String(contentsOf: label, encoding: .utf8) else {
                let made = (try? clip.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                if Date().timeIntervalSince(made) > 86_400 { try? FileManager.default.removeItem(at: clip) }
                continue
            }
            guard isOn, let key, let audio = try? Data(contentsOf: clip) else {
                if !isOn { try? FileManager.default.removeItem(at: clip); try? FileManager.default.removeItem(at: label) }
                continue
            }
            let meta: [String: Any] = ["speaker": speaker, "id": clip.deletingPathExtension().lastPathComponent, "text": text,
                                       "dur": Double(audio.count - 44) / 32_000, "consent": "akkhara-app-1"]
            guard let json = try? JSONSerialization.data(withJSONObject: meta),
                  let header = String(data: json, encoding: .utf8)?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { continue }
            var request = URLRequest(url: upload)
            request.httpMethod = "POST"
            request.setValue("audio/wav", forHTTPHeaderField: "content-type")
            request.setValue(key, forHTTPHeaderField: "x-invite")
            request.setValue(header, forHTTPHeaderField: "x-meta")
            // ponytail: no retry timer; whatever fails is sent the next time the app collects.
            URLSession.shared.uploadTask(with: request, from: audio) { _, response, _ in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                DictationLink.log("A", "donated \(clip.lastPathComponent): HTTP \(status)")
                // Sent, or refused for good (4xx): either way not tried again.
                guard (200..<500).contains(status) else { return }
                try? FileManager.default.removeItem(at: clip)
                try? FileManager.default.removeItem(at: label)
            }.resume()
        }
    }

    /// 16 kHz mono 16-bit WAV.
    static func wav(_ samples: [Float]) -> Data {
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(16_000)); put(UInt32(32_000)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(bytes)
        for sample in samples { put(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}
