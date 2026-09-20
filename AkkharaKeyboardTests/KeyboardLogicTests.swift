import XCTest
@testable import AkkharaKeyboard

final class KeyboardLogicTests: XCTestCase {

    override func setUp() {
        super.setUp()
        SharedStore.swipeEnabled = false
    }

    override func tearDown() {
        SharedStore.swipeEnabled = false
        super.tearDown()
    }

    func testSwipeIsOffByDefault() {
        SharedStore.defaults?.removeObject(forKey: "key_swipe_mode")
        XCTAssertFalse(SharedStore.swipeEnabled,
                       "swipe changes what every drag does; it must not ship on before it is measured")
    }

    func testSwipeSettingPersists() {
        SharedStore.swipeEnabled = true
        XCTAssertTrue(SharedStore.swipeEnabled)
        SharedStore.swipeEnabled = false
        XCTAssertFalse(SharedStore.swipeEnabled)
    }

    /// A fork must not transmit keystrokes to Khmerlang's servers.
    func testNoKhmerlangEndpointRemainsInTheKeyboardSource() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // AkkharaKeyboardTests/
            .deletingLastPathComponent()      // repo root

        for dir in ["AkkharaKeyboard", "AkkharaKeyboardExtension", "AkkharaKit"] {
            let files = FileManager.default.enumerator(
                at: root.appendingPathComponent(dir), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "swift" else { continue }
                let text = try String(contentsOf: file, encoding: .utf8)
                XCTAssertFalse(text.contains("khmerlang.com"),
                               "\(file.lastPathComponent) points at Khmerlang's servers")
            }
        }
    }
}
