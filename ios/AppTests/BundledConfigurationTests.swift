// NOT YET COMPILED, see ios/README.md.

import BayTripAppModel
import BayTripKit
import XCTest
@testable import BayTrip

/// Runs inside the app on the simulator: checks what only exists there, the app bundle.
/// The logic itself is tested in the BayTripKit package (`swift test`).
final class BundledConfigurationTests: XCTestCase {
    func testConfigAndOperatorListAreInTheAppBundle() {
        let configuration = AppConfiguration.bundled(in: .main)
        XCTAssertEqual(configuration.defaultEndpoints, .localStack)
        XCTAssertEqual(configuration.operators.count, 12)
        XCTAssertEqual(configuration.operators.first?.name, "BART")
    }

    func testOptionsSummary() {
        var settings = RiderSettings()
        XCTAssertEqual(OptionsSummary.text(settings), "Walk + all transit")
        settings.ownBike = true
        settings.selectBikeType(.ebike)
        settings.transitModes = [.subway, .rail]
        XCTAssertEqual(OptionsSummary.text(settings), "E-bike + Train, BART")
        settings.transitModes = []
        XCTAssertEqual(OptionsSummary.text(settings), "E-bike + no transit")
    }

    func testInfoPlistAllowsLocalHTTPAndExplainsLocationUse() {
        let info = Bundle.main.infoDictionary ?? [:]
        let transport = info["NSAppTransportSecurity"] as? [String: Any]
        XCTAssertEqual(transport?["NSAllowsLocalNetworking"] as? Bool, true)
        XCTAssertFalse((info["NSLocationWhenInUseUsageDescription"] as? String ?? "").isEmpty)
    }
}
