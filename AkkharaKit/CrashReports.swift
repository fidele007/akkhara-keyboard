//
//  CrashReports.swift
//  AkkharaKit
//
//  Local crash and hang details from the system (MetricKit), kept in the App
//  Group by the app and the keyboard, and exported only when the user shares
//  them (Android: CrashReports.kt). The system hands them over some time after
//  the crash, at the latest a day later, and never on the simulator.
//

#if canImport(MetricKit) && canImport(UIKit)
import MetricKit
import UIKit

final class CrashReports: NSObject, MXMetricManagerSubscriber {
    private static var shared: CrashReports?
    private static let limit = 5
    private let folder: URL

    private init(folder: URL) { self.folder = folder }

    /// Saves what the system reports into `folder` from now on.
    static func start(folder: URL?) {
        guard shared == nil, let folder else { return }
        let reports = CrashReports(folder: folder)
        shared = reports
        MXMetricManager.shared.add(reports)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads where payload.crashDiagnostics?.isEmpty == false || payload.hangDiagnostics?.isEmpty == false {
            try? Self.save(payload.jsonRepresentation(), received: Date(), in: folder)
        }
    }

    /// Oldest first; the names start with the time they arrived.
    private static func saved(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Keeps the newest few.
    static func save(_ report: Data, received: Date, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = String(format: "%013.0f-", received.timeIntervalSince1970 * 1000) + UUID().uuidString + ".json"
        try report.write(to: folder.appendingPathComponent(name), options: .atomic)
        for old in saved(in: folder).dropLast(limit) { try? FileManager.default.removeItem(at: old) }
    }

    /// The device and the saved reports, newest first, as one text to share.
    static func text(folder: URL?) -> String {
        let info = Bundle.main.infoDictionary
        let device = UIDevice.current
        let header = """
        Akkhara Keyboard \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?"))
        \(device.systemName) \(device.systemVersion), \(device.model)
        """
        let reports = folder.map(saved)?.reversed().compactMap { try? String(contentsOf: $0, encoding: .utf8) } ?? []
        return ([header] + (reports.isEmpty ? ["No crash reported yet. iOS can take a day to report one."] : reports))
            .joined(separator: "\n\n")
    }

    /// `text` in a temporary file, for the share sheet.
    static func export(folder: URL?) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Akkhara-crash-report.txt")
        try text(folder: folder).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
#endif
