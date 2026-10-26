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
        // Load the voice model as soon as the app starts (on the CPU, which the keyboard's
        // background dictation uses), so a dictation started from the keyboard doesn't wait for it.
        // ponytail: iOS frees it once the suspended app is reclaimed; the next launch loads it again.
        if SharedStore.dictationEnabled { KhmerDictation.shared.preload() }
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
