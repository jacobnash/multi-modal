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
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "BayTripKit", targets: ["BayTripKit"]),
        .library(name: "BayTripAppModel", targets: ["BayTripAppModel"]),
    ],
    targets: [
        .target(name: "BayTripKit"),
        .target(name: "BayTripAppModel", dependencies: ["BayTripKit"]),
        .testTarget(name: "BayTripKitTests", dependencies: ["BayTripKit"]),
        .testTarget(name: "BayTripAppModelTests", dependencies: ["BayTripAppModel"]),
    ]
)
