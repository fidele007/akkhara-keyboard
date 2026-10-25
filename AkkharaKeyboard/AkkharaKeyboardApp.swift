//
//  AkkharaKeyboardApp.swift
//  AkkharaKeyboard
//
//  Created by Sreang Rathanak on 11/7/26.
//

import SwiftUI

@main
struct AkkharaKeyboardApp: App {
    /// "en" / "km" force the app UI language; defaults to Khmer. A stray
    /// "system" value left over from an older app version still falls back
    /// to the device locale rather than an invalid Locale identifier.
    @AppStorage("appLanguage", store: SharedStore.defaults)
    private var appLanguage = UserDefaults.standard.string(forKey: "appLanguage") ?? "km"

    init() {
        // The first model load after an update is slow (Core ML sets the encoder up again): do it
        // once at launch, so a dictation started from the keyboard doesn't wait for it.
        let build = (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970
        if let build, UserDefaults.standard.double(forKey: "warmedBuild") != build {
            UserDefaults.standard.set(build, forKey: "warmedBuild")
            KhmerDictation.shared.preload()
        }
        #if DEBUG
        FakeDictationSession.startIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.locale, appLanguage == "system" ? .current : Locale(identifier: appLanguage))
        }
    }
}
