// swift-tools-version:6.0
//
// The Akkhara engine for Android: AkkharaKit and the keyboard extension's
// engine files, built unchanged by the Swift SDK for Android into
// libAkkharaCore.so, which the Kotlin keyboard calls through JNI
// (Android/JNI.swift). Build with ../build-core.sh.
import PackageDescription

let package = Package(
    name: "AkkharaCore",
    products: [.library(name: "AkkharaCore", type: .dynamic, targets: ["AkkharaCore"])],
    targets: [
        // Android gives native code no SQLite of its own.
        .target(name: "SQLite3", cSettings: [.define("SQLITE_THREADSAFE", to: "1"), .define("SQLITE_OMIT_LOAD_EXTENSION")]),
        .target(name: "CJNI"),
        .target(
            name: "AkkharaCore",
            dependencies: [.target(name: "SQLite3", condition: .when(platforms: [.android])),
                           .target(name: "CJNI", condition: .when(platforms: [.android]))],
            exclude: [
                // UIKit and os only, and the Core ML models; Android/ stands in where the engine needs them.
                "AkkharaKit/KeyboardFont.swift", "AkkharaKit/TypingSignposts.swift",
                "AkkharaKit/NeuralLM/EnglishWordLSTM.mlpackage", "AkkharaKit/NeuralLM/KhmerWordLSTM.mlpackage",
                "AkkharaKit/NeuralLM/EnglishWordLSTM_vocab.txt", "AkkharaKit/NeuralLM/KhmerWordLSTM_vocab.txt",
                "AkkharaKit/Fonts", "AkkharaKit/emoji.tsv", "AkkharaKit/emoji-keywords.tsv",
            ],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("dispatch", .when(platforms: [.android])),
                             .linkedLibrary("BlocksRuntime", .when(platforms: [.android])),
                             .linkedLibrary("log", .when(platforms: [.android]))]),
    ]
)
