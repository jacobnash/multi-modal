import BayTripAppModel
import BayTripGuidance
import BayTripKit
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// End-to-end: the real clients over real HTTP against a running backend.
///
/// Skipped unless `BAYTRIP_E2E_TRIP_URL` and `BAYTRIP_E2E_GEOCODER_URL` are set; `ios/scripts/e2e.sh`
/// sets them, for the mock backend, a local stack or a hosted one. The checks are written to hold for
/// a real backend (any date, live data) as well as for the mock, so they assert what must always be
/// true rather than particular values.
final class EndToEndTests: XCTestCase {
    static let sternGrove = TripPlace(name: "Stern Grove", lat: 37.7362, lon: -122.4788)
    static let grantStreet = TripPlace(name: "1825 South Grant Street, San Mateo", lat: 37.553958, lon: -122.30001)
    static let potreroHill = TripPlace(name: "Potrero Hill", lat: 37.7605, lon: -122.4009)
    static let ferryBuilding = TripPlace(name: "Ferry Building", lat: 37.7955, lon: -122.3937)

    private func endpoints() throws -> ServiceEndpoints {
        let environment = ProcessInfo.processInfo.environment
        guard let trip = environment["BAYTRIP_E2E_TRIP_URL"], let geocoder = environment["BAYTRIP_E2E_GEOCODER_URL"] else {
            throw XCTSkip("Set BAYTRIP_E2E_TRIP_URL and BAYTRIP_E2E_GEOCODER_URL, or run ios/scripts/e2e.sh")
        }
        return ServiceEndpoints(tripPlanningBaseURL: trip, geocoderBaseURL: geocoder)
    }

    private var isMock: Bool { ProcessInfo.processInfo.environment["BAYTRIP_E2E_MOCK"] != nil }

    private func planner() throws -> TripPlannerClient { try TripPlannerClient(endpoints: try endpoints()) }
    private func geocoder() throws -> GeocoderClient { try GeocoderClient(endpoints: try endpoints()) }

    /// 8:30 in the morning in California on the next weekday: service is running then.
    static func nextWeekdayMorning(after now: Date = Date()) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = PlanRequestBuilder.timeZone
        var day = calendar.startOfDay(for: now)
        repeat {
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        } while calendar.isDateInWeekend(day)
        return calendar.date(bySettingHour: 8, minute: 30, second: 0, of: day) ?? day
    }

    private func plan(from: TripPlace = sternGrove, to: TripPlace = grantStreet, _ change: (inout RiderSettings) -> Void = { _ in },
                      legSwap: LegSwap? = nil) async throws -> Plan {
        var settings = RiderSettings()
        change(&settings)
        let variables = PlanRequestBuilder.variables(from: from, to: to, time: .leaveAt(Self.nextWeekdayMorning()), settings: settings,
                                                     numItineraries: 3, legSwap: legSwap)
        return try await planner().plan(variables)
    }

    /// What must hold for any itinerary the backend returns.
    private func assertWellFormed(_ itinerary: Itinerary, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(itinerary.legs.isEmpty, file: file, line: line)
        XCTAssertLessThan(itinerary.startTime, itinerary.endTime, file: file, line: line)
        var previousEnd = itinerary.startTime
        for leg in itinerary.legs {
            XCTAssertGreaterThanOrEqual(leg.startTime, previousEnd, "legs follow each other in time", file: file, line: line)
            XCTAssertLessThanOrEqual(leg.startTime, leg.endTime, file: file, line: line)
            previousEnd = leg.endTime
            XCTAssertFalse(leg.coordinates.isEmpty, "\(leg.mode) leg has geometry", file: file, line: line)
            XCTAssertTrue(BoundingBox.bayArea.contains(leg.from.coordinate) && BoundingBox.bayArea.contains(leg.to.coordinate), file: file, line: line)
            if leg.isTransit {
                XCTAssertNotNil(leg.route, file: file, line: line)
                XCTAssertNotNil(leg.from.stop?.gtfsId, "transit legs start at a stop", file: file, line: line)
            }
        }
    }

    // MARK: Geocoder

    func testAutocompleteFindsEmbarcadero() async throws {
        let features = try await geocoder().autocomplete("Embarcadero", focus: Coordinate(lat: 37.7749, lon: -122.4194), size: 5)
        XCTAssertFalse(features.isEmpty)
        for feature in features {
            let place = try XCTUnwrap(feature.tripPlace)
            XCTAssertTrue(BoundingBox.bayArea.contains(place.coordinate), "\(place.name) is inside the covered area")
        }
        XCTAssertTrue(features.contains { $0.name.localizedCaseInsensitiveContains("Embarcadero") })
        XCTAssertTrue(features.contains(where: \.isTransitStop), "stations are part of the results")
    }

    func testAutocompleteFindsAnAddressAndReverseFindsAPlace() async throws {
        let features = try await geocoder().autocomplete("1825 s grant", focus: Self.grantStreet.coordinate, size: 3)
        let first = try XCTUnwrap(features.first?.tripPlace)
        XCTAssertLessThan(first.coordinate.distance(to: Self.grantStreet.coordinate), 500)

        let here = try await geocoder().reverse(Self.ferryBuilding.coordinate)
        let place = try XCTUnwrap(here.first?.tripPlace)
        XCTAssertLessThan(place.coordinate.distance(to: Self.ferryBuilding.coordinate), 300)
    }

    // MARK: Trip planning

    func testWalkAndTransitTripWithFares() async throws {
        let plan = try await plan()
        XCTAssertFalse(plan.itineraries.isEmpty, plan.emptyResultMessage)
        plan.itineraries.forEach { assertWellFormed($0) }
        let itinerary = try XCTUnwrap(plan.itineraries.first { $0.legs.contains(where: \.isTransit) }, "a trip across the peninsula uses transit")
        XCTAssertEqual(itinerary.legs.first?.from.name, "Stern Grove", "the name of the origin is echoed back")
        XCTAssertFalse(itinerary.legs.contains { $0.kind == .bicycle || $0.kind == .car })

        // Fares come from the trip-proxy: a price for cash and for Clipper, never more with Clipper.
        let fares = Fares.summary(of: itinerary)
        let cash = try XCTUnwrap(fares.cash, "the backend prices transit legs")
        let clipper = try XCTUnwrap(fares.clipper)
        XCTAssertGreaterThan(cash.cents, 0)
        XCTAssertLessThanOrEqual(clipper.cents, cash.cents)
        XCTAssertNotNil(ItineraryPresentation(itinerary).fare)
    }

    func testOwnBikeStaysOffMuniLightRail() async throws {
        let plan = try await plan { $0.ownBike = true }
        XCTAssertFalse(plan.itineraries.isEmpty, plan.emptyResultMessage)
        plan.itineraries.forEach { assertWellFormed($0) }
        for itinerary in plan.itineraries {
            XCTAssertFalse(itinerary.legs.contains { $0.kind == .walk }, "with a bike the street legs are ridden")
            XCTAssertFalse(itinerary.legs.contains { $0.kind == .tram || $0.kind == .cableCar }, "no bikes on light rail, streetcars or cable cars")
        }
        XCTAssertTrue(plan.itineraries.contains { $0.legs.contains { $0.kind == .bicycle } })
    }

    func testOperatorCanBeLeftOut() async throws {
        let plan = try await plan { $0.bannedOperatorIDs = ["1:SF"] }
        XCTAssertFalse(plan.itineraries.isEmpty, plan.emptyResultMessage)
        for leg in plan.itineraries.flatMap(\.legs) {
            XCTAssertNotEqual(leg.route?.agency?.gtfsId, "1:SF", "Muni was switched off")
        }
    }

    func testBayWheelsDocksAndTrip() async throws {
        let stations = try await planner().bikeRentalStations()
        XCTAssertFalse(stations.isEmpty)
        XCTAssertTrue(stations.contains { $0.networks?.contains(RiderSettings.bayWheelsNetwork) == true })
        XCTAssertTrue(stations.allSatisfy { BoundingBox.bayArea.contains($0.coordinate) })

        let plan = try await plan(from: Self.potreroHill, to: Self.ferryBuilding) { $0.bayWheels = true }
        XCTAssertFalse(plan.itineraries.isEmpty, plan.emptyResultMessage)
        plan.itineraries.forEach { assertWellFormed($0) }
        for leg in plan.itineraries.flatMap(\.legs) where leg.isRentedBike {
            XCTAssertNotNil(leg.from.bikeRentalStation, "a rented ride starts at a dock")
        }
    }

    func testLegSwapDriveToTheFirstStation() async throws {
        let original = try await plan()
        let itinerary = try XCTUnwrap(original.itineraries.first)
        // "Drive to here" on the last transit leg of the first suggestion.
        let index = try XCTUnwrap(itinerary.legs.lastIndex(where: \.isTransit))
        let option = try XCTUnwrap(LegSwap.options(forLegAt: index, of: itinerary, origin: Self.sternGrove, destination: Self.grantStreet)
            .first { $0.kind == .driveToHere })
        let adjusted = try await plan(legSwap: option.swap)
        XCTAssertFalse(adjusted.itineraries.isEmpty, adjusted.emptyResultMessage)
        adjusted.itineraries.forEach { assertWellFormed($0) }
        let first = try XCTUnwrap(adjusted.itineraries.first)
        XCTAssertEqual(first.legs.first?.kind, .car, "the trip now starts with a drive")
        XCTAssertTrue(first.legs.contains(where: \.isTransit), "and continues by transit")
    }

    func testInvalidLegSwapIsRejectedWithAMessage() async throws {
        var variables = PlanRequestBuilder.variables(from: Self.sternGrove, to: Self.grantStreet, time: .leaveAt(Self.nextWeekdayMorning()),
                                                     settings: RiderSettings(), numItineraries: 3)
        variables.pageCursor = "legswap:not-a-leg-swap"
        do {
            _ = try await planner().plan(variables)
            XCTFail("expected an error")
        } catch let error as BackendError {
            guard case .graphQL(let messages) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(messages.first?.contains("Invalid leg swap") == true, "\(messages)")
        }
    }

    func testDeparturesOfAStopOnTheTrip() async throws {
        let plan = try await plan()
        let leg = try XCTUnwrap(plan.itineraries.flatMap(\.legs).first(where: \.isTransit))
        let stopID = try XCTUnwrap(leg.from.stop?.gtfsId)
        let answer = try await planner().departures(stopID: stopID, count: 5)
        let departures = try XCTUnwrap(answer, "the stop of a planned leg is known to the backend")
        XCTAssertFalse(departures.name.isEmpty)
        if !isMock {
            XCTAssertEqual(departures.gtfsId, stopID)
        }
        for time in departures.stoptimesWithoutPatterns {
            XCTAssertGreaterThan(time.serviceDay, 1_600_000_000)
            XCTAssertFalse(time.title.isEmpty)
        }
    }

    func testLiveTimesOfTheVehiclesOnATrip() async throws {
        try XCTSkipIf(isMock, "the mock backend has no vehicle times")
        let plan = try await plan()
        let itinerary = try XCTUnwrap(plan.itineraries.first { $0.legs.contains(where: \.isTransit) })
        let (index, leg) = try XCTUnwrap(itinerary.legs.enumerated().first { $0.element.isTransit })
        XCTAssertNotNil(leg.serviceDate, "the router names the service day of a transit leg")
        let tripID = try XCTUnwrap(leg.trip?.gtfsId)
        let date = try XCTUnwrap(LiveTimes.serviceDateCandidates(for: leg).first)

        let answer = try await planner().tripTimes(tripID: tripID, serviceDate: date)
        let times = try XCTUnwrap(answer, "the vehicle of a planned leg is known")
        XCTAssertTrue(times.contains { $0.stop?.gtfsId == leg.from.stop?.gtfsId })
        XCTAssertTrue(times.contains { $0.stop?.gtfsId == leg.to.stop?.gtfsId })

        // Its times fit the leg: the same scheduled departure, and a leg that still makes sense.
        let live = try XCTUnwrap(LiveTimes.updated(leg, with: times), "the stop times match the leg's stops and scheduled time")
        XCTAssertEqual(LiveTimes.scheduledStart(of: live), LiveTimes.scheduledStart(of: leg), accuracy: 1)
        XCTAssertLessThan(live.startTime, live.endTime)
        XCTAssertLessThan(abs(live.startTime - leg.startTime), 3_600_000, "within an hour of what the plan said")

        // The whole trip brought up to date in one go, as navigation does once a minute.
        let client = try planner()
        let refreshed = await LiveTimes.refreshed(itinerary) { try await client.tripTimes(tripID: $0, serviceDate: $1) }
        XCTAssertEqual(refreshed.legs.count, itinerary.legs.count)
        XCTAssertEqual(refreshed.legs[index].trip?.gtfsId, tripID)
        assertWellFormed(refreshed)
    }

    func testVehiclePositionsQueryIsAccepted() async throws {
        try XCTSkipIf(isMock, "the mock backend has no vehicle positions")
        let plan = try await plan()
        let leg = try XCTUnwrap(plan.itineraries.flatMap(\.legs).first(where: \.isTransit))
        // Whether any vehicle reports depends on the backend reading a vehicle positions feed; the
        // query itself must be accepted, and whatever comes back must be usable.
        let positions = try await planner().vehiclePositions(tripID: try XCTUnwrap(leg.trip?.gtfsId))
        for position in positions {
            if let coordinate = position.coordinate {
                XCTAssertTrue(BoundingBox.bayArea.contains(coordinate))
            }
        }
    }

    func testOperatorsThatCanBeSwitchedOffExist() async throws {
        let agencies = try await planner().agencies()
        let ids = Set(agencies.compactMap(\.gtfsId))
        for id in ["1:BA", "1:CT", "1:SF", "1:AC", "1:SM", "1:SC", "1:GG", "1:GF", "1:SB", "1:SA", "1:AM", "1:CE"] {
            XCTAssertTrue(ids.contains(id), "\(id) is in OPERATOR_FILTERS but not in the feed")
        }
    }

    // MARK: The app's own flow

    @MainActor
    func testSearchPlanChangeAndGoBackThroughTheAppModel() async throws {
        let configuration = AppConfiguration(defaultEndpoints: try endpoints())
        let model = TripPlannerModel(configuration: configuration, now: { Self.nextWeekdayMorning() })

        // Type a destination, pick the first suggestion.
        let search = PlaceSearchModel(geocoder: { try model.makeGeocoder() }, debounce: .milliseconds(10))
        search.updateQuery("Embarcadero")
        await search.waitForPendingSearch()
        XCTAssertNil(search.errorMessage)
        let destination = try XCTUnwrap(search.results.first?.tripPlace)

        model.origin = .place(Self.sternGrove)
        model.destination = .place(destination)
        await model.plan()
        XCTAssertEqual(model.state, .loaded)
        let itinerary = try XCTUnwrap(model.itineraries.first, model.emptyMessage ?? "no itineraries")

        // A guide can follow what came back.
        var guide = TripGuide(itinerary: itinerary)
        let first = guide.update(position: itinerary.legs[0].from.coordinate, time: itinerary.startDate)
        XCTAssertEqual(first.status.legIndex, 0)
        XCTAssertFalse(first.status.headline.isEmpty)

        // "Change this part" on the last leg that offers "Drive to here", then back.
        let legIndex = try XCTUnwrap(itinerary.legs.indices.last { index in
            model.swapOptions(forLegAt: index, of: itinerary).contains { $0.kind == .driveToHere }
        }, "a trip with more than one leg")
        let option = try XCTUnwrap(model.swapOptions(forLegAt: legIndex, of: itinerary).first { $0.kind == .driveToHere })
        await model.apply(option.swap)
        XCTAssertEqual(model.state, .loaded)
        XCTAssertTrue(model.swapBanner?.hasPrefix("Adjusted trip: drive from Stern Grove to ") == true, model.swapBanner ?? "no banner")

        model.backToOriginal()
        XCTAssertNil(model.swapBanner)
        XCTAssertEqual(model.itineraries.first, itinerary)
    }
}
