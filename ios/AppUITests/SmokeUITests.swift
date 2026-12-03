import XCTest

/// Drives the real app in the simulator through its main flow.
///
/// Needs a backend on localhost:8085 and localhost:4000. The mock is enough and makes the
/// results predictable:  python3 ios/tools/mock_backend.py
final class SmokeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // Start from a clean state: no stored settings, no location prompt (see BayTripApp).
        app.launchArguments = ["-uiTesting"]
        app.launch()
    }

    private func pickPlace(field placeholder: String, typing text: String, choosing result: String) {
        app.buttons.containing(.staticText, identifier: placeholder).firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(text)
        let suggestion = app.staticTexts[result].firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10), "no suggestion \"\(result)\": is the backend running?")
        suggestion.tap()
    }

    func testSearchPlanAndChangeAPartOfTheTrip() {
        pickPlace(field: "Where from?", typing: "1825 s grant", choosing: "1825 South Grant Street")
        pickPlace(field: "Where to?", typing: "Embarcadero", choosing: "Embarcadero BART")

        app.buttons["Plan trip"].tap()

        // Results: times, duration and the fare of the first suggestion.
        let firstTrip = app.cells.firstMatch
        XCTAssertTrue(firstTrip.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '$'")).firstMatch.exists, "a fare is shown")
        firstTrip.tap()

        // Details: the legs and "Change this part".
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 5))
        let change = app.buttons["Change this part"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
        app.buttons["Drive this part instead"].firstMatch.tap()

        // Back on the list with the adjusted trip and the way back.
        let undo = app.buttons["Back to original"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Adjusted trip: drive from'")).firstMatch.exists)
        undo.tap()
        XCTAssertFalse(app.buttons["Back to original"].waitForExistence(timeout: 2))
    }

    /// Needs location permission for the app; grant it up front so no system alert gets in the way:
    ///   xcrun simctl privacy booted grant location <bundle id>
    func testStartAndEndNavigation() {
        pickPlace(field: "Where from?", typing: "1825 s grant", choosing: "1825 South Grant Street")
        pickPlace(field: "Where to?", typing: "Embarcadero", choosing: "Embarcadero BART")
        app.buttons["Plan trip"].tap()
        let firstTrip = app.cells.firstMatch
        XCTAssertTrue(firstTrip.waitForExistence(timeout: 30))
        firstTrip.tap()

        let start = app.buttons["Start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()

        // The instruction banner, the mute switch and the way out.
        XCTAssertTrue(app.descendants(matching: .any)["navigation-instruction"].waitForExistence(timeout: 10))
        let mute = app.buttons["Mute voice"].firstMatch
        XCTAssertTrue(mute.waitForExistence(timeout: 5))
        mute.tap()
        XCTAssertTrue(app.buttons["Unmute voice"].waitForExistence(timeout: 2))
        app.buttons["End"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 5))
    }

    func testOptionsAreKeptWhileTheAppRuns() {
        app.buttons.containing(.staticText, identifier: "Options").firstMatch.tap()
        let ownBike = app.switches["Bring my own bike"].firstMatch
        // The Bike section is at the bottom of the list, below the operators: scroll to it.
        for _ in 0..<5 where !ownBike.exists { app.swipeUp() }
        XCTAssertTrue(ownBike.waitForExistence(timeout: 5))
        // Tapping the middle of the row does not flip a SwiftUI Toggle: tap the switch itself.
        ownBike.switches.firstMatch.tap()
        let bikingSpeed = app.staticTexts["Biking speed"].firstMatch
        for _ in 0..<3 where !bikingSpeed.exists { app.swipeUp() } // the bike choices appear below the switch
        XCTAssertTrue(bikingSpeed.waitForExistence(timeout: 2), "bike choices appear with the own bike")
        let done = app.buttons["Done"].firstMatch
        for _ in 0..<5 where !done.exists { app.swipeDown() } // the navigation bar scrolls away with the list
        done.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Bike +'")).firstMatch.waitForExistence(timeout: 2))
    }

    func testSettingsCanReachTheBackend() {
        app.buttons["Settings"].tap()
        app.buttons["Test connection"].tap()
        let answer = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Trip planning answers'")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 20), "the backend on localhost did not answer")
    }
}
