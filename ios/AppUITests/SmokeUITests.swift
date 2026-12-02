// NOT YET COMPILED OR RUN, see ios/README.md. A scaffold: the flow is written against the labels
// the views use today and will need adjusting once the app has been seen on a simulator.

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

    func testOptionsAreKeptWhileTheAppRuns() {
        app.buttons.containing(.staticText, identifier: "Options").firstMatch.tap()
        let ownBike = app.switches["Bring my own bike"].firstMatch
        XCTAssertTrue(ownBike.waitForExistence(timeout: 5))
        ownBike.tap()
        XCTAssertTrue(app.staticTexts["Biking speed"].waitForExistence(timeout: 2), "bike choices appear with the own bike")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Bike +'")).firstMatch.waitForExistence(timeout: 2))
    }

    func testSettingsCanReachTheBackend() {
        app.buttons["Settings"].tap()
        app.buttons["Test connection"].tap()
        let answer = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Trip planning answers'")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 20), "the backend on localhost did not answer")
    }
}
