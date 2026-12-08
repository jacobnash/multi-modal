import BayTripKit
import XCTest
@testable import BayTripAppModel
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor
final class TripPlannerModelTests: XCTestCase {
    private func makeModel(_ backend: FakeBackend, location: LocationProviding? = nil, store: KeyValueStore = InMemoryStore()) throws -> TripPlannerModel {
        let configuration = try AppConfiguration(configPlist: try Samples.appResource("Config.plist"), operatorsJSON: try Samples.appResource("operators.json"))
        let model = TripPlannerModel(configuration: configuration, transport: backend, location: location, store: store, now: { Samples.sampleTime })
        model.origin = .place(Samples.sternGrove)
        model.destination = .place(Samples.grantStreet)
        return model
    }

    func testBundledConfiguration() async throws {
        let configuration = try AppConfiguration(configPlist: try Samples.appResource("Config.plist"), operatorsJSON: try Samples.appResource("operators.json"))
        // One address for both services; the app adds the paths the server routes on.
        XCTAssertEqual(configuration.defaultEndpoints, .hosted)
        XCTAssertEqual(try configuration.defaultEndpoints.graphQLURL().absoluteString, "https://trip.nash.engineering/otp/routers/default/index/graphql")
        XCTAssertEqual(try configuration.defaultEndpoints.geocoderURL().absoluteString, "https://trip.nash.engineering/v1")
        XCTAssertEqual(configuration.operators.count, 12)
        XCTAssertEqual(configuration.operators.map(\.name).prefix(3), ["BART", "Caltrain", "Muni"])
        XCTAssertEqual(configuration.vehiclePositionInterval, 150, "from Config.plist")
        // A config without the key (an older one) falls back to the default.
        let old = Data(#"<plist version="1.0"><dict><key>TripPlanningBaseURL</key><string>https://a.example</string><key>GeocoderBaseURL</key><string>https://a.example</string></dict></plist>"#.utf8)
        XCTAssertEqual(try AppConfiguration(configPlist: old, operatorsJSON: Data("[]".utf8)).vehiclePositionInterval, LiveVehicles.defaultPositionInterval)
        XCTAssertEqual(configuration.bounds, .bayArea)
    }

    func testPlanShowsItinerariesAndSendsTheSettings() async throws {
        let backend = FakeBackend()
        let model = try makeModel(backend)
        XCTAssertEqual(model.state, .idle)
        XCTAssertTrue(model.canPlan)
        model.settings.bannedOperatorIDs = ["1:SF"]

        await model.plan()

        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.itineraries.count, 2)
        XCTAssertNil(model.emptyMessage)
        XCTAssertNil(model.swapBanner)
        XCTAssertEqual(model.trip?.origin, Samples.sternGrove)
        XCTAssertEqual(model.trip?.time, .leaveAt(Samples.sampleTime), "leave now is fixed to the moment of the search")

        let sent = try XCTUnwrap(backend.planVariables.first)
        XCTAssertEqual(backend.requests.first?.url?.absoluteString, "https://trip.nash.engineering/otp/routers/default/index/graphql")
        XCTAssertEqual(sent.fromPlace, "Stern Grove::37.7362,-122.4788")
        XCTAssertEqual([sent.date, sent.time], ["2026-12-03", "08:30:00"])
        XCTAssertFalse(sent.arriveBy)
        XCTAssertEqual(sent.banned, BannedInput(agencies: "1:SF"))
        XCTAssertNil(sent.pageCursor)
    }

    func testArriveByUsesThePickedDate() async throws {
        let backend = FakeBackend()
        let model = try makeModel(backend)
        model.timeChoice = .arriveBy
        model.date = Samples.sampleTime.addingTimeInterval(3600)
        await model.plan()
        let sent = try XCTUnwrap(backend.planVariables.first)
        XCTAssertTrue(sent.arriveBy)
        XCTAssertEqual(sent.time, "09:30:00")
    }

    func testLegSwapShowsAdjustedTripAndBackToOriginalRestoresWithoutAskingAgain() async throws {
        let backend = FakeBackend()
        let model = try makeModel(backend)
        await model.plan()
        let original = model.itineraries
        let versionAfterPlan = model.resultsVersion

        // "Drive to here" on the Caltrain leg of the first itinerary.
        let options = model.swapOptions(forLegAt: 5, of: original[0])
        XCTAssertEqual(options.map(\.title), ["Bike this part instead", "Drive this part instead", "Walk this part instead", "Drive to here", "Bike to here"])
        let driveToHere = try XCTUnwrap(options.first { $0.kind == .driveToHere })
        await model.apply(driveToHere.swap)

        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.swapBanner, "Adjusted trip: drive from Stern Grove to Millbrae Caltrain Station Southbound.")
        XCTAssertEqual(model.itineraries.first?.legs.first?.mode, "CAR")
        XCTAssertGreaterThan(model.resultsVersion, versionAfterPlan)

        // The same trip and time were sent again, plus the cursor.
        let sent = backend.planVariables
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(LegSwap(pageCursor: try XCTUnwrap(sent[1].pageCursor)), driveToHere.swap)
        var withoutCursor = sent[1]
        withoutCursor.pageCursor = nil
        XCTAssertEqual(withoutCursor, sent[0])

        model.backToOriginal()
        XCTAssertNil(model.swapBanner)
        XCTAssertEqual(model.itineraries, original)
        XCTAssertEqual(backend.planVariables.count, 2, "no new request")
    }

    func testFailedLegSwapKeepsWhatWasOnScreen() async throws {
        let backend = FakeBackend()
        let model = try makeModel(backend)
        await model.plan()
        let original = model.itineraries
        backend.fail(with: BackendError.graphQL(messages: ["Invalid leg swap: mode"]))

        await model.apply(model.swapOptions(forLegAt: 1, of: original[0])[0].swap)

        XCTAssertEqual(model.state, .failed("Invalid leg swap: mode"))
        XCTAssertEqual(model.itineraries, original)
        XCTAssertNil(model.swapBanner)
        model.dismissError()
        XCTAssertEqual(model.state, .loaded)
    }

    func testNewSearchLeavesTheAdjustedTrip() async throws {
        let backend = FakeBackend()
        let model = try makeModel(backend)
        await model.plan()
        await model.apply(model.swapOptions(forLegAt: 5, of: model.itineraries[0])[3].swap)
        XCTAssertNotNil(model.swapBanner)
        await model.plan()
        XCTAssertNil(model.swapBanner)
        XCTAssertNil(backend.planVariables.last?.pageCursor)
    }

    func testReplanFromWhereTheRiderIsKeepsDestinationAndSettings() async throws {
        let backend = FakeBackend()
        let model = try makeModel(backend)
        let nothing = try await model.replan(from: Coordinate(lat: 37.72, lon: -122.47), now: Samples.sampleTime)
        XCTAssertNil(nothing, "no trip planned yet")
        XCTAssertTrue(backend.requests.isEmpty)

        model.settings.ownBike = true
        await model.plan()
        let later = Samples.sampleTime.addingTimeInterval(600)
        let route = try await model.replan(from: Coordinate(lat: 37.72, lon: -122.47), now: later)
        XCTAssertNotNil(route)
        let sent = try XCTUnwrap(backend.planVariables.last)
        XCTAssertEqual(sent.fromPlace, "Current location::37.72,-122.47")
        XCTAssertEqual(sent.toPlace, backend.planVariables.first?.toPlace)
        XCTAssertEqual([sent.date, sent.time], ["2026-12-03", "08:40:00"])
        XCTAssertFalse(sent.arriveBy)
        XCTAssertEqual(sent.modes, backend.planVariables.first?.modes)
        XCTAssertEqual(sent.bikeSpeed, 5.55)
        XCTAssertNil(sent.pageCursor)
        XCTAssertEqual(model.itineraries.count, 2, "the list of results is left alone")
    }

    func testNoItinerariesGivesAnExplanation() async throws {
        let backend = FakeBackend()
        backend.queuePlanResponse(HTTPResponse(statusCode: 200, body: Data(
            #"{"data":{"plan":{"routingErrors":[{"code":"WALKING_BETTER_THAN_TRANSIT","description":"x"}],"itineraries":[]}}}"#.utf8)))
        let model = try makeModel(backend)
        await model.plan()
        XCTAssertEqual(model.state, .loaded)
        XCTAssertTrue(model.itineraries.isEmpty)
        XCTAssertEqual(model.emptyMessage, "Walking is faster than transit for this trip.")
    }

    func testServerNotReachable() async throws {
        let backend = FakeBackend()
        backend.fail(with: URLError(.cannotConnectToHost))
        let model = try makeModel(backend)
        await model.plan()
        XCTAssertEqual(model.state, .failed("The trip planner server can not be reached. Check the server addresses in Settings."))
        XCTAssertTrue(model.itineraries.isEmpty)
        model.dismissError()
        XCTAssertEqual(model.state, .idle)
    }

    func testPlacesOutsideTheBayAreaAreNotSentToTheRouter() async throws {
        let backend = FakeBackend()
        let model = try makeModel(backend)
        model.destination = .place(TripPlace(name: "Los Angeles", lat: 34.05, lon: -118.24))
        await model.plan()
        XCTAssertEqual(model.state, .failed("Los Angeles is outside the San Francisco Bay Area, which is the area this planner covers."))
        XCTAssertTrue(backend.requests.isEmpty)
    }

    func testCurrentLocationAsOrigin() async throws {
        let backend = FakeBackend()
        let model = try makeModel(backend, location: FixedLocation(result: .success(Coordinate(lat: 37.7605, lon: -122.4009))))
        XCTAssertTrue(model.canUseCurrentLocation)
        model.origin = .currentLocation
        await model.plan()
        XCTAssertEqual(backend.planVariables.first?.fromPlace, "Current location::37.7605,-122.4009")
        XCTAssertEqual(model.trip?.origin.name, "Current location")

        let denied = try makeModel(FakeBackend(), location: FixedLocation(result: .failure(.denied)))
        denied.origin = .currentLocation
        await denied.plan()
        guard case .failed(let message) = denied.state else { return XCTFail("\(denied.state)") }
        XCTAssertTrue(message.contains("Location access is switched off"))
    }

    func testFormRules() async throws {
        let withLocation = TripPlannerModel(configuration: AppConfiguration(), transport: FakeBackend(),
                                            location: FixedLocation(result: .failure(.unavailable)))
        XCTAssertEqual(withLocation.origin, .currentLocation, "current location is the default origin")
        XCTAssertFalse(withLocation.canPlan, "no destination yet")

        let model = try makeModel(FakeBackend())
        XCTAssertFalse(model.canUseCurrentLocation)
        model.swapEnds()
        XCTAssertEqual(model.origin, .place(Samples.grantStreet))
        XCTAssertEqual(model.destination, .place(Samples.sternGrove))
        model.destination = model.origin
        XCTAssertFalse(model.canPlan, "same place twice")
        XCTAssertEqual(TimeChoice.allCases.map(\.label), ["Leave now", "Leave at", "Arrive by"])
        XCTAssertEqual(TripEndpoint.currentLocation.title, "Current location")
    }

    func testSettingsAndServerAddressesAreStored() async throws {
        let store = InMemoryStore()
        let model = try makeModel(FakeBackend(), store: store)
        XCTAssertTrue(model.usesDefaultEndpoints)
        model.settings.ownBike = true
        model.settings.selectBikeType(.ebike)
        model.settings.units = .metric
        // Pointing the simulator at a stack on the same Mac.
        model.endpoints = .localStack
        XCTAssertFalse(model.usesDefaultEndpoints)

        let restarted = try makeModel(FakeBackend(), store: store)
        XCTAssertEqual(restarted.settings, model.settings)
        XCTAssertEqual(restarted.settings.bikeSpeed, 6.94)
        XCTAssertEqual(try restarted.makePlanner().endpoint.absoluteString, "http://localhost:8085/otp/routers/default/index/graphql")
        XCTAssertEqual(try restarted.makeGeocoder().baseURL.absoluteString, "http://localhost:4000/v1")

        restarted.resetEndpoints()
        XCTAssertEqual(try makeModel(FakeBackend(), store: store).endpoints, .hosted)
    }

    func testASavedAddressWinsOverTheDefaultUntilReset() async throws {
        // A phone that was pointed at a temporary address keeps it when the app's default changes.
        let store = InMemoryStore()
        let tunnel = ServiceEndpoints(tripPlanningBaseURL: "https://tunnel.example.net:10000/trip", geocoderBaseURL: "https://tunnel.example.net:10000/geo")
        let old = TripPlannerModel(configuration: AppConfiguration(defaultEndpoints: .localStack), transport: FakeBackend(), store: store)
        old.endpoints = tunnel

        let updated = try makeModel(FakeBackend(), store: store)
        XCTAssertEqual(updated.endpoints, tunnel, "the saved address is used, not the new default")
        XCTAssertFalse(updated.usesDefaultEndpoints)
        updated.resetEndpoints()
        XCTAssertEqual(updated.endpoints, .hosted)
        XCTAssertNil(store.data(forKey: "serviceEndpoints"), "nothing is stored for the default")

        // Without a stored address the default is followed, also when it changes with a later version.
        let later = TripPlannerModel(configuration: AppConfiguration(defaultEndpoints: tunnel), transport: FakeBackend(), store: store)
        XCTAssertEqual(later.endpoints, tunnel)
        XCTAssertTrue(later.usesDefaultEndpoints)
    }

    func testInvalidServerAddressIsReported() async throws {
        let model = try makeModel(FakeBackend())
        model.endpoints.tripPlanningBaseURL = "not a url"
        await model.plan()
        XCTAssertEqual(model.state, .failed("\"not a url\" is not a valid server address."))
    }

    func testOnlyTheLatestSearchIsShown() async throws {
        let backend = FakeBackend()
        backend.delay = .milliseconds(50)
        // The first search (from "Slow Street") is answered with one itinerary, any other with two.
        backend.setPlanResponse(try Samples.response("plan-ebike-only.json"), forRequestsContaining: "Slow Street")
        let model = try makeModel(backend)
        model.origin = .place(TripPlace(name: "Slow Street", coordinate: Samples.sternGrove.coordinate))
        let first = Task { await model.plan() }
        // Let the first search get under way, then change the origin and search again while it is out.
        while backend.requests.isEmpty { await Task.yield() }
        model.origin = .place(Samples.sternGrove)
        let second = Task { await model.plan() }
        await first.value
        await second.value
        XCTAssertEqual(backend.planVariables.count, 2)
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.itineraries.count, 2, "the result of the second search")
        XCTAssertEqual(model.trip?.origin.name, "Stern Grove")
    }
}
