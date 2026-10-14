//
//  TouchLog.swift
//  AkkharaKeyboardExtension
//
//  TEMPORARY diagnostics: every key touch and what it did to the text, to
//  find the presses lost in fast typing on a real device. Copied out from
//  the app's Typing settings. Remove once that is found.
//

import UIKit

enum TouchLog {

    /// "Record touch log", read as the keyboard appears: off by default,
    /// since the log holds what is typed.
    static var enabled = false

    /// Off in password, one-time code and card number fields, so none of
    /// those is ever written down.
    private static var paused = false

    static func pause(for proxy: UITextDocumentProxy) {
        paused = proxy.isSecureTextEntry == true
            || [.password, .newPassword, .oneTimeCode, .creditCardNumber].contains(proxy.textContentType ?? .name)
    }

    private static var pending: [String] = []
    private static var flushScheduled = false
    private static let queue = DispatchQueue(label: "com.forcefidele.akkhara-keyboard.touch-log", qos: .utility)

    /// Seconds since boot to the millisecond: the clock UITouch.timestamp
    /// uses, so a touch's delivery delay reads straight off the log.
    static func time(_ seconds: TimeInterval = CACurrentMediaTime()) -> String {
        String(format: "%.3f", seconds.truncatingRemainder(dividingBy: 10_000))
    }

    /// Main thread. Buffered, and written out off the main thread at most
    /// twice a second, so logging never holds up a key.
    static func add(_ line: @autoclosure () -> String) {
        guard enabled, !paused else { return }
        pending.append(time() + " " + line())
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let batch = pending
            pending = []
            flushScheduled = false
            queue.async { SharedStore.touchLog = Array((SharedStore.touchLog + batch).suffix(1500)) }
        }
    }

    /// The last characters of `text`, newlines shown, for a compact line.
    static func tail(_ text: String?) -> String {
        "…" + String((text ?? "").suffix(12)).replacingOccurrences(of: "\n", with: "⏎")
    }
}
