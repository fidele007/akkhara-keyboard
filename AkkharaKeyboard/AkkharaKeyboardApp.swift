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
        SharedStore.excludePrivateDataFromBackup()
        DictationDonation.retire()
        CrashReports.start(folder: SharedStore.crashReportsURL)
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
