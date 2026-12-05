import XCTest
@testable import BayTripKit

/// Settings + origin + destination + time must give exactly the variables of the captured requests.
final class PlanRequestTests: XCTestCase {
    private func variables(_ settings: RiderSettings, from: TripPlace = Fixtures.sternGrove, to: TripPlace = Fixtures.grantStreet,
                           legSwap: LegSwap? = nil) throws -> PlanVariables {
        PlanRequestBuilder.variables(from: from, to: to, time: .leaveAt(Fixtures.sampleTime), settings: settings,
                                     operators: try Fixtures.operatorsFromEnv(), numItineraries: 3, legSwap: legSwap)
    }

    func testWalkAndTransitMatchesSample() throws {
        XCTAssertEqual(try variables(RiderSettings()), try Fixtures.requestVariables("plan-walk-transit.json"))
    }

    func testOwnBikeAndTransitMatchesSample() throws {
        var settings = RiderSettings()
        settings.ownBike = true
        let built = try variables(settings)
        XCTAssertEqual(built, try Fixtures.requestVariables("plan-bike-transit.json"))
        XCTAssertEqual(built.bikeSpeed, 5.55)
        XCTAssertEqual(built.optimize, "GREENWAYS")
        XCTAssertNil(built.triangle)
    }

    func testEbikeOnlyMatchesSample() throws {
        var settings = RiderSettings()
        settings.ownBike = true
        settings.selectBikeType(.ebike)
        settings.transitModes = []
        let built = try variables(settings)
        XCTAssertEqual(built, try Fixtures.requestVariables("plan-ebike-only.json"))
        XCTAssertEqual(built.modes, [TransportModeInput(mode: "BICYCLE")])
        XCTAssertEqual(built.triangle, TriangleInput(safetyFactor: 0.5, slopeFactor: 0.1, timeFactor: 0.4))
    }

    func testBayWheelsMatchesSample() throws {
        var settings = RiderSettings()
        settings.bayWheels = true
        let built = try variables(settings, from: Fixtures.potreroHill, to: Fixtures.ferryBuilding)
        XCTAssertEqual(built, try Fixtures.requestVariables("plan-bikeshare.json"))
        XCTAssertEqual(built.modes.first, TransportModeInput(mode: "BICYCLE", qualifier: "RENT"))
        XCTAssertEqual(built.allowedVehicleRentalNetworks, ["lyft_bay"])
        XCTAssertNil(built.bikeSpeed, "rented bikes are not affected by the bike settings")
    }

    func testWithoutMuniMatchesSample() throws {
        var settings = RiderSettings()
        settings.bannedOperatorIDs = ["1:SF"]
        XCTAssertEqual(try variables(settings), try Fixtures.requestVariables("plan-without-muni.json"))
    }

    func testLegSwapRequestMatchesSample() throws {
        var sample = try Fixtures.requestVariables("plan-leg-swap-drive-to-millbrae.json", "variables")
        let sampleSwap = try XCTUnwrap(LegSwap(pageCursor: try XCTUnwrap(sample.pageCursor)))
        let built = try variables(RiderSettings(), legSwap: sampleSwap)
        // The cursor is the same payload; the bytes differ because the sample was encoded by another JSON writer.
        XCTAssertEqual(LegSwap(pageCursor: try XCTUnwrap(built.pageCursor)), sampleSwap)
        sample.pageCursor = built.pageCursor
        XCTAssertEqual(built, sample)
    }

    func testOwnBikeTakesPrecedenceOverBayWheels() {
        var settings = RiderSettings()
        settings.ownBike = true
        settings.bayWheels = true
        let built = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet, time: .leaveNow, settings: settings)
        XCTAssertEqual(built.modes.first, TransportModeInput(mode: "BICYCLE"))
        XCTAssertFalse(built.modes.contains(TransportModeInput(mode: "WALK")))
        XCTAssertNil(built.allowedVehicleRentalNetworks)
    }

    func testTransitModesKeepTheRouterOrderAndCanBeSwitchedOff() {
        var settings = RiderSettings()
        settings.transitModes = [.cableCar, .subway, .bus]
        XCTAssertEqual(PlanRequestBuilder.modes(for: settings).map(\.mode), ["WALK", "BUS", "SUBWAY", "CABLE_CAR"])
        settings.transitModes = []
        XCTAssertEqual(PlanRequestBuilder.modes(for: settings).map(\.mode), ["WALK"])
    }

    func testBannedAgenciesAreCommaSeparatedInOperatorOrder() throws {
        var settings = RiderSettings()
        settings.bannedOperatorIDs = ["1:SF", "1:BA", "1:ZZ"]
        XCTAssertEqual(PlanRequestBuilder.bannedAgencies(for: settings, operators: try Fixtures.operatorsFromEnv()), "1:BA,1:SF,1:ZZ")
        XCTAssertNil(PlanRequestBuilder.bannedAgencies(for: RiderSettings(), operators: []))
    }

    func testOptionalRiderSettings() {
        var settings = RiderSettings()
        var built = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet, time: .leaveNow, settings: settings)
        XCTAssertNil(built.walkSpeed)
        XCTAssertNil(built.walkReluctance)
        XCTAssertNil(built.wheelchair)
        XCTAssertNil(built.pageCursor)
        XCTAssertEqual(built.numItineraries, 5)

        settings.walkSpeed = 1.67
        settings.avoidWalking = true
        settings.wheelchair = true
        built = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet, time: .leaveNow, settings: settings)
        XCTAssertEqual(built.walkSpeed, 1.67)
        XCTAssertEqual(built.walkReluctance, 5)
        XCTAssertEqual(built.wheelchair, true)
    }

    func testNilVariablesAreLeftOutOfTheJSON() throws {
        let built = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet,
                                                 time: .leaveAt(Fixtures.sampleTime), settings: RiderSettings(), numItineraries: 3)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(built)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["fromPlace", "toPlace", "date", "time", "arriveBy", "numItineraries", "modes"])
        XCTAssertEqual(json["fromPlace"] as? String, "Stern Grove::37.7362,-122.4788")
        let modes = try XCTUnwrap(json["modes"] as? [[String: Any]])
        XCTAssertEqual(modes.first?.keys.sorted(), ["mode"], "no null qualifier")
    }

    // MARK: Time

    func testLeaveAtArriveByAndNow() {
        let settings = RiderSettings()
        let leave = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet, time: .leaveAt(Fixtures.sampleTime), settings: settings)
        XCTAssertEqual([leave.date, leave.time], ["2026-12-03", "08:30:00"])
        XCTAssertFalse(leave.arriveBy)

        let arrive = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet, time: .arriveBy(Fixtures.sampleTime), settings: settings)
        XCTAssertEqual([arrive.date, arrive.time], ["2026-12-03", "08:30:00"])
        XCTAssertTrue(arrive.arriveBy)

        let now = Fixtures.sampleTime.addingTimeInterval(3 * 3600 + 5)
        let leaveNow = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet, time: .leaveNow, settings: settings, now: now)
        XCTAssertEqual([leaveNow.date, leaveNow.time], ["2026-12-03", "11:30:05"])
        XCTAssertFalse(leaveNow.arriveBy)
    }

    func testDateAndTimeAreInLosAngelesWhateverTheDeviceZone() {
        // 2026-07-01 06:59:59 UTC is still June 30 in California (daylight time, UTC-7).
        let summer = Date(timeIntervalSince1970: 1_782_889_199)
        XCTAssertEqual(PlanRequestBuilder.dateAndTime(summer).date, "2026-06-30")
        XCTAssertEqual(PlanRequestBuilder.dateAndTime(summer).time, "23:59:59")
        // One second later it is midnight.
        let next = PlanRequestBuilder.dateAndTime(summer.addingTimeInterval(1))
        XCTAssertEqual([next.date, next.time], ["2026-07-01", "00:00:00"])
        // Winter is UTC-8: 2026-01-01 07:59:59 UTC is New Year's Eve.
        let winter = PlanRequestBuilder.dateAndTime(Date(timeIntervalSince1970: 1_767_254_399))
        XCTAssertEqual([winter.date, winter.time], ["2025-12-31", "23:59:59"])
    }

    func testPlaceString() {
        XCTAssertEqual(Fixtures.grantStreet.placeString, "1825 South Grant Street, San Mateo::37.553958,-122.30001")
        XCTAssertEqual(TripPlace(name: "A::B", lat: 37.5, lon: -122).placeString, "A B::37.5,-122.0")
        XCTAssertEqual(TripPlace(name: "  ", lat: 37.5, lon: -122.25).placeString, "Place::37.5,-122.25")
    }

    // MARK: Query and settings

    func testQueryIsTheSampleQueryPlusRiderSettings() throws {
        func normalized(_ text: String) -> String {
            text.split(whereSeparator: { $0 == " " || $0 == "\n" }).joined(separator: " ")
        }
        XCTAssertEqual(normalized(PlanQuery.sample), normalized(try Fixtures.text("plan-query.graphql")))
        for name in ["walkSpeed", "walkReluctance", "wheelchair"] {
            XCTAssertTrue(PlanQuery.text.contains("$\(name): "), "\(name) is declared")
            XCTAssertTrue(PlanQuery.text.contains("\(name): $\(name)"), "\(name) is passed to plan")
        }
        // Two more fields of a leg, for live times: both exist on `Leg` in the router's schema.
        XCTAssertTrue(PlanQuery.text.contains("headsign realtimeState serviceDate"))
        let additions = [", $walkSpeed: Float, $walkReluctance: Float, $wheelchair: Boolean",
                         ", walkSpeed: $walkSpeed, walkReluctance: $walkReluctance, wheelchair: $wheelchair",
                         " realtimeState serviceDate"]
        XCTAssertEqual(additions.reduce(PlanQuery.text) { $0.replacingOccurrences(of: $1, with: "") }, PlanQuery.sample)
    }

    func testEveryVariableIsDeclaredInTheQuery() throws {
        var settings = RiderSettings()
        settings.ownBike = true
        settings.selectBikeType(.ebike)
        settings.bannedOperatorIDs = ["1:SF"]
        settings.walkSpeed = 0.97
        settings.avoidWalking = true
        settings.wheelchair = true
        var built = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet, time: .leaveNow, settings: settings,
                                                 legSwap: LegSwap(a: .init(Fixtures.sternGrove), b: .init(Fixtures.grantStreet), mode: .car))
        built.allowedVehicleRentalNetworks = ["lyft_bay"]
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(built)) as? [String: Any])
        XCTAssertEqual(json.count, 16)
        for key in json.keys {
            XCTAssertTrue(PlanQuery.text.contains("$\(key): "), "$\(key) is not declared in the query")
        }
    }

    func testSettingsSurviveStorageAndTolerateOldData() throws {
        var settings = RiderSettings()
        settings.ownBike = true
        settings.selectBikeType(.ebike)
        settings.transitModes = [.bus, .subway]
        settings.bannedOperatorIDs = ["1:SF"]
        settings.units = .metric
        let restored = try JSONDecoder().decode(RiderSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(restored, settings)
        XCTAssertEqual(restored.bikeSpeed, 6.94)

        let old = try JSONDecoder().decode(RiderSettings.self, from: Data(#"{"ownBike": true, "units": "furlongs"}"#.utf8))
        var expected = RiderSettings()
        expected.ownBike = true
        XCTAssertEqual(old, expected)
    }

    func testSelectingABikeTypeSelectsItsSpeed() {
        var settings = RiderSettings()
        settings.selectBikeType(.ebike)
        XCTAssertEqual(settings.bikeSpeed, 6.94)
        settings.selectBikeType(.regular)
        XCTAssertEqual(settings.bikeSpeed, 5.55)
        XCTAssertTrue(RiderSettings.bikeSpeedOptions.contains(5.55) && RiderSettings.bikeSpeedOptions.contains(6.94))
    }

    func testBundledOperatorListIsTheOneInEnv() throws {
        let bundled = Fixtures.repositoryRoot.appendingPathComponent("ios/App/Resources/operators.json")
        let operators = try JSONDecoder().decode([OperatorFilter].self, from: Data(contentsOf: bundled))
        XCTAssertEqual(operators, try Fixtures.operatorsFromEnv())
        XCTAssertEqual(operators.count, 12)
        XCTAssertEqual(operators.first, OperatorFilter(id: "1:BA", name: "BART"))
    }
}
