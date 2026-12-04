// swift-tools-version:6.0
import PackageDescription
import Foundation

// CommandLineTools-only toolchains do not expose the Swift Testing macro plugin to SwiftPM's build system;
// pointing the compiler at it makes plain `swift test` work. The flag is added only where that directory exists,
// so Xcode toolchains and CI runners are unaffected.
let clt = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: clt) ? [.unsafeFlags(["-plugin-path", clt])] : []

let package = Package(
    name: "SarathiPulse",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "SarathiPulse", targets: ["SarathiPulse"])],
    targets: [
        .target(name: "PulseCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "SarathiPulse", dependencies: ["PulseCore"]),
        .testTarget(name: "PulseCoreTests", dependencies: ["PulseCore"], swiftSettings: testSettings),
    ]
)
