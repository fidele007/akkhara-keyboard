import SwiftUI
import XCTest
@testable import AkkharaKeyboard

/// Renders the Live Activity panel to PNGs (AKKHARA_SNAPSHOT_DIR) for a visual check.
@available(iOS 17.0, *)
@MainActor
final class DictationPanelSnapshotTests: XCTestCase {
    func testRenderPanel() throws {
        guard let dir = ProcessInfo.processInfo.environment["AKKHARA_SNAPSHOT_DIR"] else { throw XCTSkip("no snapshot dir") }
        let english = DictationActivityAttributes(readyText: "Ready", listeningText: "Listening…", detail: "Tap the mic on the keyboard to dictate",
                                                  endLabel: "Turn dictation off")
        let khmer = DictationActivityAttributes(readyText: "រួចរាល់", listeningText: "កំពុងស្ដាប់", detail: "ចុចរូបមេក្រូលើក្ដារចុចដើម្បីសរសេរតាមអាន",
                                                endLabel: "បិទការសរសេរតាមអាន")
        for (name, a, listening) in [("en-ready", english, false), ("en-listening", english, true), ("km-ready", khmer, false), ("km-listening", khmer, true)] {
            let view = DictationPanel.lockScreen(a, listening: listening, logo: Image("TipLogo"))
                .frame(width: 360).background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(.black))
                .padding(20).environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            let png = try XCTUnwrap(renderer.uiImage?.pngData())
            try png.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}
