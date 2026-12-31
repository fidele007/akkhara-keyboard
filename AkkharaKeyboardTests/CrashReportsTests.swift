import XCTest
@testable import AkkharaKeyboard

final class CrashReportsTests: XCTestCase {
    func testKeepsTheNewestFiveAndExportsThemNewestFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertTrue(AkkharaKeyboard.CrashReports.text(folder: folder).contains("No crash reported yet"))
        for i in 1...7 {
            try AkkharaKeyboard.CrashReports.save(Data("crash-\(i)".utf8), received: Date(timeIntervalSince1970: Double(i)), in: folder)
        }
        let text = AkkharaKeyboard.CrashReports.text(folder: folder)
        XCTAssertEqual(text.components(separatedBy: "\n\n").dropFirst(), ["crash-7", "crash-6", "crash-5", "crash-4", "crash-3"])
        XCTAssertTrue(text.hasPrefix("Akkhara Keyboard"))
    }

    /// Off until turned on: it needs Full Access, and iOS has no system switch for it.
    func testKeyVibrationIsOffByDefault() throws {
        let saved = SharedStore.keyVibrationEnabled
        defer { SharedStore.keyVibrationEnabled = saved }
        SharedStore.defaults?.removeObject(forKey: "key_key_vibration")
        XCTAssertFalse(SharedStore.keyVibrationEnabled)
        SharedStore.keyVibrationEnabled = true
        XCTAssertTrue(SharedStore.keyVibrationEnabled)
    }
}
