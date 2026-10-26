//
//  HostReturn.swift
//  AkkharaKeyboard
//
//  Takes you back to the app you were typing in once the keyboard's mic has
//  opened Akkhara and it is listening, as Superwhisper and Wispr Flow do.
//
//  iOS has no API for this, and since iOS 26.4 the keyboard can't learn its
//  host. UIKit in this app still hears it, in the private
//  _UIRemoteKeyboards.currentState.sourceBundleIdentifier, about a second
//  after the keyboard opens the app (found by OpenWhispr, MIT). That app is
//  then opened by its URL scheme, or failing that by bundle ID through the
//  private LSApplicationWorkspace. Every private step is checked first: when
//  one is missing nothing happens, and the swipe-back hint stays.
//

import UIKit
import ObjectiveC
import Darwin

final class HostReturn: NSObject {
    static let shared = HostReturn()

    private var remoteKeyboards: NSObject?
    private var seen: (bundle: String, at: Date)?
    private var waiter: (since: Date, done: (String?) -> Void)?

    /// Observes the remote keyboard's host from launch: the value comes and goes.
    @MainActor func start() {
        guard remoteKeyboards == nil else { return }
        guard let type = NSClassFromString("_UIRemoteKeyboards") as? NSObject.Type,
              type.responds(to: NSSelectorFromString("sharedRemoteKeyboards")),
              let shared = type.perform(NSSelectorFromString("sharedRemoteKeyboards"))?.takeUnretainedValue() as? NSObject,
              shared.responds(to: NSSelectorFromString("currentState")) else {
            return DictationLink.log("R", "return: _UIRemoteKeyboards unavailable")
        }
        DictationLink.log("R", "return: observing")
        remoteKeyboards = shared
        shared.addObserver(self, forKeyPath: "currentState", options: [.new, .initial], context: nil)
        Self.dump("shared", shared)
        // The value may arrive without a KVO change: look again for a few seconds.
        for delay in [0.5, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let shared = self.remoteKeyboards else { return }
                Self.dump("shared+\(delay)s", shared)
            }
        }
    }

    /// Debug: every property of `object` (and, for strings and numbers, its value) in the dictation log.
    static func dump(_ label: String, _ object: NSObject) {
        var count: UInt32 = 0
        var parts: [String] = []
        var cls: AnyClass? = type(of: object)
        while let current = cls, current != NSObject.self {
            if let list = class_copyPropertyList(current, &count) {
                for i in 0..<Int(count) {
                    let name = String(cString: property_getName(list[i]))
                    let attrs = String(cString: property_getAttributes(list[i])!)
                    var shown = ""
                    if attrs.contains("NSString") || attrs.hasPrefix("T@\"NSString"),
                       object.responds(to: NSSelectorFromString(name)),
                       let v = object.perform(NSSelectorFromString(name))?.takeUnretainedValue() { shown = "=\(v)" }
                    parts.append(name + shown)
                }
                free(list)
            }
            cls = class_getSuperclass(current)
        }
        if label.hasSuffix("+0.5s") || label == "currentState" || label == "shared" {
            let keys = ["hostBundleIdentifier", "hostProcessIdentifier", "processIdentifier", "sourceSceneIdentityString",
                        "sourceDisplayIdentifier", "applicationIdentifier", "bundleIdentifier", "currentHostedPIDs",
                        "focusedSceneIdentityStringOrIdentifier", "lastEventSource", "currentKeyboard", "requiredScene", "connection"]
            let values = keys.filter { object.responds(to: NSSelectorFromString($0)) }
                .map { "\($0)=\(object.value(forKey: $0).map { "\($0)" } ?? "nil")" }
            DictationLink.log("R", "keys \(label): \(values.joined(separator: " | "))")
            return
        }
        DictationLink.log("R", "dump \(label) \(type(of: object)): \(parts.joined(separator: ", "))")
    }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                           change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        let state = change?[.newKey] as? NSObject   // NSNull when cleared doesn't respond: nil
        if let state { Self.dump("currentState", state) }
        let selector = NSSelectorFromString("sourceBundleIdentifier")
        var bundle = state?.responds(to: selector) == true ? state?.perform(selector)?.takeUnretainedValue() as? String : nil
        // iOS 26.4 leaves the bundle ID nil; the host's process ID is still there, and its .app folder has the Info.plist.
        if bundle == nil, let state, state.responds(to: NSSelectorFromString("processIdentifier")),
           let pid = state.value(forKey: "processIdentifier") as? Int32, pid > 0, pid != getpid() {
            bundle = Self.bundleID(ofPID: pid)
        }
        DispatchQueue.main.async { self.record(bundle) }
    }

    private static func bundleID(ofPID pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        // libproc isn't in the iOS SDK headers, but the symbol is in libSystem.
        typealias PidPath = @convention(c) (Int32, UnsafeMutablePointer<CChar>, UInt32) -> Int32
        let length = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_pidpath")
            .map { unsafeBitCast($0, to: PidPath.self)(pid, &buffer, UInt32(buffer.count)) } ?? 0
        let path = length > 0 ? String(cString: buffer) : ""
        let app = path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
        let id = app.flatMap { Bundle(path: $0)?.bundleIdentifier }
        DictationLink.log("R", "return: pid \(pid) path \(path.isEmpty ? "unreadable" : path) bundle \(id ?? "nil")")
        return id
    }

    @MainActor private func record(_ bundle: String?) {
        DictationLink.log("R", "return: sourceBundleIdentifier \(bundle ?? "nil")")
        guard let bundle, !bundle.isEmpty, !bundle.hasPrefix(Bundle.main.bundleIdentifier ?? "-") else { return }
        seen = (bundle, Date())
        if let waiter, Date() >= waiter.since { self.waiter = nil; waiter.done(bundle) }
    }

    /// Opens the app seen in the last five seconds, waiting up to two for it on a cold launch.
    /// `done` says whether it switched.
    @MainActor func returnToHost(done: @escaping (Bool) -> Void) {
        let open: (String?) -> Void = { bundle in
            guard let bundle else { DictationLink.log("R", "return: no host seen"); return done(false) }
            Self.open(bundle) { opened in DictationLink.log("R", "return: \(bundle) opened=\(opened)"); done(opened) }
        }
        if let seen, Date().timeIntervalSince(seen.at) < 5 { return open(seen.bundle) }
        guard remoteKeyboards != nil else { return done(false) }
        waiter = (Date(), open)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard let waiter = self.waiter else { return }
            self.waiter = nil
            waiter.done(nil)
        }
    }

    @MainActor private static func open(_ bundle: String, done: @escaping (Bool) -> Void) {
        if let scheme = schemes[bundle], let url = URL(string: scheme) {
            UIApplication.shared.open(url, options: [:]) { opened in
                DictationLink.log("R", "return: \(scheme) opened=\(opened)")
                done(opened || openByBundleID(bundle))
            }
        } else {
            done(openByBundleID(bundle))
        }
    }

    private static func openByBundleID(_ bundle: String) -> Bool {
        let selector = NSSelectorFromString("openApplicationWithBundleID:")
        guard let type = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
              let workspace = type.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject,
              workspace.responds(to: selector) else { return false }
        typealias Open = @convention(c) (NSObject, Selector, NSString) -> Bool
        return unsafeBitCast(workspace.method(for: selector), to: Open.self)(workspace, selector, bundle as NSString)
    }

    /// Apps people type in, by bundle ID, and the URL that brings each to the front.
    private static let schemes: [String: String] = [
        "com.apple.MobileSMS": "sms://",
        "com.apple.mobilenotes": "mobilenotes://",
        "com.apple.mobilemail": "message://",
        "com.apple.mobilesafari": "x-web-search://",
        "com.apple.reminders": "x-apple-reminderkit://",
        "ph.telegra.Telegraph": "tg://",
        "com.facebook.Messenger": "fb-messenger://",
        "com.facebook.Facebook": "fb://",
        "net.whatsapp.WhatsApp": "whatsapp://send",
        "net.whatsapp.WhatsAppSMB": "whatsapp-business://",
        "com.burbn.instagram": "instagram://",
        "com.zhiliaoapp.musically": "snssdk1128://",
        "jp.naver.line": "line://",
        "com.atebits.Tweetie2": "twitter://",
        "com.google.Gmail": "googlegmail://",
        "com.google.chrome.ios": "googlechrome://",
        "com.google.Docs": "googledocs://",
        "com.microsoft.Office.Outlook": "ms-outlook://",
        "com.tinyspeck.chatlyio": "slack://",
        "com.hammerandchisel.discord": "discord://",
        "org.whispersystems.signal": "sgnl://",
        "com.viber": "viber://",
        "notion.id": "notion://",
        "com.openai.chat": "chatgpt://",
        "com.linkedin.LinkedIn": "linkedin://",
        "com.toyopagroup.picaboo": "snapchat://",
    ]
}
