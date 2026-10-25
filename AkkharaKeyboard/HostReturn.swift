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

final class HostReturn: NSObject {
    static let shared = HostReturn()

    private var remoteKeyboards: NSObject?
    private var seen: (bundle: String, at: Date)?
    private var waiter: (since: Date, done: (String?) -> Void)?

    /// Observes the remote keyboard's host from launch: the value comes and goes.
    @MainActor func start() {
        guard remoteKeyboards == nil,
              let type = NSClassFromString("_UIRemoteKeyboards") as? NSObject.Type,
              type.responds(to: NSSelectorFromString("sharedRemoteKeyboards")),
              let shared = type.perform(NSSelectorFromString("sharedRemoteKeyboards"))?.takeUnretainedValue() as? NSObject,
              shared.responds(to: NSSelectorFromString("currentState")) else { return }
        remoteKeyboards = shared
        shared.addObserver(self, forKeyPath: "currentState", options: [.new, .initial], context: nil)
    }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                           change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        let state = change?[.newKey] as? NSObject   // NSNull when cleared doesn't respond: nil
        let selector = NSSelectorFromString("sourceBundleIdentifier")
        let bundle = state?.responds(to: selector) == true ? state?.perform(selector)?.takeUnretainedValue() as? String : nil
        DispatchQueue.main.async { self.record(bundle) }
    }

    @MainActor private func record(_ bundle: String?) {
        guard let bundle, !bundle.isEmpty, !bundle.hasPrefix(Bundle.main.bundleIdentifier ?? "-") else { return }
        seen = (bundle, Date())
        if let waiter, Date() >= waiter.since { self.waiter = nil; waiter.done(bundle) }
    }

    /// Opens the app seen in the last five seconds, waiting up to two for it on a cold launch.
    /// `done` says whether it switched.
    @MainActor func returnToHost(done: @escaping (Bool) -> Void) {
        let open: (String?) -> Void = { bundle in
            guard let bundle else { return done(false) }
            Self.open(bundle, done: done)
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
            UIApplication.shared.open(url, options: [:]) { opened in done(opened || openByBundleID(bundle)) }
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
