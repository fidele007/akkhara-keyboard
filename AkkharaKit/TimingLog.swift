//
//  TimingLog.swift
//  AkkharaKit
//
//  Timing lines from the typing path for the Developer page's "Record
//  timing". The keyboard sets `sink` to append them to a file in the App
//  Group while that switch is on; with no sink, a call costs nothing.
//

nonisolated enum TimingLog {
    static var sink: ((String) -> Void)?

    static func record(_ line: @autoclosure () -> String) {
        sink?(line())
    }
}
