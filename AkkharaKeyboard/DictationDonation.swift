import Foundation

/// Remove locally queued donations from older versions. Keep the speaker code
/// so past contributors can still request deletion of previously sent clips.
enum DictationDonation {
    static var deletionCode: String? {
        SharedStore.defaults?.string(forKey: "donationSpeaker").map { String($0.prefix(8)) }
    }

    static func retire(defaults: UserDefaults? = SharedStore.defaults,
                       support: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) {
        defaults?.removeObject(forKey: "donateDictations")
        defaults?.removeObject(forKey: "dictation_inserted")
        try? FileManager.default.removeItem(at: support.appendingPathComponent("Donations"))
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
