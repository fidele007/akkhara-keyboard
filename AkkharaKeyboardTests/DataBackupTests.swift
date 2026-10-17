import XCTest
@testable import AkkharaKeyboard

final class DataBackupTests: XCTestCase {

    func testRoundTripKeepsSettingsAndFiles() throws {
        let data = try DataBackup.encode(settings: ["key_swipe_mode": true, "appLanguage": "km"],
                                         files: ["learned-words.json": Data("{\"ជា\":3}".utf8)])
        let backup = try DataBackup.decode(data)
        XCTAssertEqual(backup.settings["key_swipe_mode"] as? Bool, true)
        XCTAssertEqual(backup.settings["appLanguage"] as? String, "km")
        XCTAssertEqual(backup.files["learned-words.json"], Data("{\"ជា\":3}".utf8))
    }

    func testDropsFileNamesThatLeaveTheFolder() throws {
        let data = try DataBackup.encode(settings: [:], files: ["../evil.json": Data(), ".hidden": Data(),
                                                                "kept-words.json": Data()])
        XCTAssertEqual(Array(try DataBackup.decode(data).files.keys), ["kept-words.json"])
    }

    func testRejectsOtherFiles() {
        XCTAssertThrowsError(try DataBackup.decode(Data("not a backup".utf8)))
        let otherPlist = try! PropertyListSerialization.data(fromPropertyList: ["a": 1], format: .xml, options: 0)
        XCTAssertThrowsError(try DataBackup.decode(otherPlist))
    }

    /// A sideloaded build finds its renamed group in the profile it embeds,
    /// whose plist sits between the signature's binary bytes.
    func testReadsAppGroupsFromAnEmbeddedProfile() throws {
        let plist = try PropertyListSerialization.data(fromPropertyList: ["Entitlements": [
            "com.apple.security.application-groups": ["group.com.forcefidele.akkhara-keyboard.MGD466TY8N"]]],
                                                       format: .xml, options: 0)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("embedded.mobileprovision")
        try (Data([0x30, 0x82, 0x00]) + plist + Data([0xA0, 0x82, 0x3C])).write(to: url)
        XCTAssertEqual(SharedStore.embeddedAppGroups(url), ["group.com.forcefidele.akkhara-keyboard.MGD466TY8N"])
        XCTAssertEqual(SharedStore.embeddedAppGroups(nil), [])
    }

    /// Through the real App Group: a backed-up setting comes back, one added
    /// since goes, the reset counter stays this install's, and of the clipboard
    /// only pinned snippets are kept.
    func testExportThenRestoreThroughTheAppGroup() throws {
        let defaults = try XCTUnwrap(SharedStore.defaults)
        defer { ["test_backup_kept", "test_backup_added"].forEach(defaults.removeObject) }
        let clipboard = SharedStore.clipboardItems
        defer { SharedStore.clipboardItems = clipboard }
        SharedStore.clipboardItems = [AkkharaKeyboard.ClipboardItem(text: "hunter2", date: Date()),
                                      AkkharaKeyboard.ClipboardItem(text: "snippet", date: Date(), pinned: true)]
        defaults.set("before", forKey: "test_backup_kept")
        let resets = SharedStore.learnedWordsResetCount
        let restores = SharedStore.keyboardRestoreCount
        let backup = try Data(contentsOf: DataBackup.export())

        defaults.set("after", forKey: "test_backup_kept")
        defaults.set(true, forKey: "test_backup_added")
        SharedStore.learnedWordsResetCount = resets + 1
        try DataBackup.restore(backup)

        XCTAssertEqual(defaults.string(forKey: "test_backup_kept"), "before")
        XCTAssertNil(defaults.object(forKey: "test_backup_added"))
        XCTAssertEqual(SharedStore.learnedWordsResetCount, resets + 1)
        XCTAssertEqual(SharedStore.keyboardRestoreCount, restores + 1)
        XCTAssertEqual(SharedStore.clipboardItems.map(\.text), ["snippet"], "copied text isn't backed up, pinned snippets are")
    }
}
