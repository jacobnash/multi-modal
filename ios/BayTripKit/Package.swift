// swift-tools-version: 5.9
import PackageDescription

// All logic of the Bay Area Trip Planner iPhone app, kept out of the SwiftUI layer
// so that it builds and is tested on Linux as well as on Apple platforms.
//
// BayTripKit:      Foundation only. Models, request building, leg swap, clients, formatting.
// BayTripAppModel: the app's state (search, planning, leg swap flow) as @Observable classes.
//                  Uses the Observation module of the Swift toolchain, no UI framework.
let package = Package(
    name: "BayTripKit",
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v10)],
    products: [
        .library(name: "BayTripKit", targets: ["BayTripKit"]),
        .library(name: "BayTripAppModel", targets: ["BayTripAppModel"]),
        .library(name: "BayTripGuidance", targets: ["BayTripGuidance"]),
        .library(name: "BayTripRecording", targets: ["BayTripRecording"]),
        .library(name: "BayTripWearables", targets: ["BayTripWearables"]),
        .library(name: "BayTripVoice", targets: ["BayTripVoice"]),
        .library(name: "BayTripNavigation", targets: ["BayTripNavigation"]),
    ],
    targets: [
        .target(name: "BayTripKit"),
        .target(name: "BayTripAppModel", dependencies: ["BayTripKit"]),
        // Sub-projects, each with the logic that can be tested without a device (see ios/README.md).
        .target(name: "BayTripGuidance", dependencies: ["BayTripKit"]),
        .target(name: "BayTripRecording", dependencies: ["BayTripKit", "BayTripGuidance"]),
        .target(name: "BayTripWearables", dependencies: ["BayTripKit", "BayTripGuidance", "BayTripRecording"]),
        .target(name: "BayTripVoice", dependencies: ["BayTripKit", "BayTripGuidance", "BayTripRecording"]),
        .target(name: "BayTripFixtures", dependencies: ["BayTripKit"]),
        // The navigation screen's state: follows the trip, speaks, reroutes. No UI framework.
        .target(name: "BayTripNavigation", dependencies: ["BayTripKit", "BayTripGuidance", "BayTripVoice"]),
        .testTarget(name: "BayTripNavigationTests", dependencies: ["BayTripNavigation", "BayTripFixtures"]),
        .testTarget(name: "BayTripGuidanceTests", dependencies: ["BayTripGuidance", "BayTripFixtures"]),
        .testTarget(name: "BayTripRecordingTests", dependencies: ["BayTripRecording", "BayTripFixtures"]),
        .testTarget(name: "BayTripWearablesTests", dependencies: ["BayTripWearables", "BayTripFixtures"]),
        .testTarget(name: "BayTripVoiceTests", dependencies: ["BayTripVoice", "BayTripFixtures"]),
        // Against a running backend over real HTTP; skipped unless ios/scripts/e2e.sh sets the addresses.
        .testTarget(name: "BayTripE2ETests", dependencies: ["BayTripKit", "BayTripAppModel", "BayTripGuidance"]),
        .testTarget(name: "BayTripKitTests", dependencies: ["BayTripKit"]),
        .testTarget(name: "BayTripAppModelTests", dependencies: ["BayTripAppModel"]),
    ]
)
