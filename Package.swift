// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ReFocus",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "RefocusCore", targets: ["RefocusCore"]),
        .executable(name: "ReFocus", targets: ["RefocusApp"]),
        .executable(name: "ReFocusWorkspace", targets: ["RefocusWorkspace"]),
        .executable(name: "ReFocusPlusEnforcer", targets: ["RefocusPlusEnforcer"]),
        .executable(name: "RefocusCoreChecks", targets: ["RefocusCoreChecks"]),
    ],
    targets: [
        .target(name: "WorkspaceSpaces", linkerSettings: [.linkedFramework("Foundation")]),
        .executableTarget(name: "RefocusWorkspace", dependencies: ["RefocusCore", "WorkspaceSpaces"]),
        .executableTarget(name: "RefocusPlusEnforcer", dependencies: ["RefocusCore"]),
        .systemLibrary(name: "CSQLite"),
        .target(name: "RefocusCore", dependencies: ["CSQLite"]),
        .executableTarget(
            name: "RefocusApp",
            dependencies: ["RefocusCore"],
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("AVFoundation"),
            ]
        ),
        .executableTarget(
            name: "RefocusCoreChecks",
            dependencies: ["RefocusCore"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
