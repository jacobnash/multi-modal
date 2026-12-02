// swift-tools-version: 5.9
import PackageDescription

// All logic of the Bay Area Trip Planner iPhone app. Foundation only, so it
// builds and is tested on Linux as well as on Apple platforms.
let package = Package(
    name: "BayTripKit",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "BayTripKit", targets: ["BayTripKit"]),
    ],
    targets: [
        .target(name: "BayTripKit"),
        .testTarget(name: "BayTripKitTests", dependencies: ["BayTripKit"]),
    ]
)
