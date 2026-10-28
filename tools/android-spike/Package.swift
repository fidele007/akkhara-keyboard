// swift-tools-version:6.0
import PackageDescription
let package = Package(
    name: "AkkharaSpike",
    targets: [
        .target(name: "SQLite3", cSettings: [.define("SQLITE_THREADSAFE", to: "1"), .define("SQLITE_OMIT_LOAD_EXTENSION")]),
        .executableTarget(name: "parity", dependencies: [.target(name: "SQLite3", condition: .when(platforms: [.android]))],
                          swiftSettings: [.swiftLanguageMode(.v5)],
                          linkerSettings: [.linkedLibrary("dispatch", .when(platforms: [.android])), .linkedLibrary("BlocksRuntime", .when(platforms: [.android]))]),
    ]
)
