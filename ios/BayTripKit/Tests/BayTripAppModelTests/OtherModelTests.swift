import BayTripKit
import XCTest
@testable import BayTripAppModel
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor
final class PlaceSearchModelTests: XCTestCase {
    private func makeModel(_ backend: FakeBackend, debounce: Duration = .milliseconds(20)) -> PlaceSearchModel {
        PlaceSearchModel(geocoder: { try GeocoderClient(endpoints: .localStack, transport: backend) }, debounce: debounce)
    }

    func testTypingQuicklySendsOneRequestForTheFinalText() async {
        let backend = FakeBackend()
        let model = makeModel(backend, debounce: .milliseconds(80))
        for text in ["E", "Em", "Emb", "Emba", "Embarcadero"] {
            model.updateQuery(text)
        }
        XCTAssertTrue(model.isSearching)
        await model.waitForPendingSearch()
        XCTAssertEqual(backend.geocoderQueries, ["Embarcadero"])
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(model.results.map(\.name), ["Embarcadero BART", "Embarcadero", "Embarcadero Center West"])
        XCTAssertNil(model.errorMessage)
    }

    func testRequestGoesToAutocompleteWithFocusAndBounds() async throws {
        let backend = FakeBackend()
        let model = makeModel(backend)
        model.focus = Coordinate(lat: 37.7749, lon: -122.4194)
        model.updateQuery("  Embarcadero ")
        await model.waitForPendingSearch()
        let url = try XCTUnwrap(backend.requests.first?.url)
        XCTAssertEqual(url.path, "/v1/autocomplete")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["text"], "Embarcadero")
        XCTAssertEqual(items["focus.point.lat"], "37.7749")
        XCTAssertEqual(items["boundary.rect.min_lon"], "-123.1")
    }

    func testShortOrClearedTextAsksNothing() async {
        let backend = FakeBackend()
        let model = makeModel(backend)
        model.updateQuery("E")
        await model.waitForPendingSearch()
        XCTAssertTrue(backend.requests.isEmpty)
        XCTAssertFalse(model.showsNoResults)

        model.updateQuery("Embarcadero")
        await model.waitForPendingSearch()
        XCTAssertEqual(model.results.count, 3)
        model.updateQuery("")
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(backend.requests.count, 1)
    }

    func testGeocoderFailureIsShownAndRecovers() async {
        let backend = FakeBackend()
        backend.fail(with: URLError(.timedOut))
        let model = makeModel(backend)
        model.updateQuery("Embarcadero")
        await model.waitForPendingSearch()
        XCTAssertEqual(model.errorMessage, "The server took too long to answer.")
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertFalse(model.showsNoResults)

        backend.fail(with: nil)
        model.updateQuery("Embarcadero B")
        await model.waitForPendingSearch()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.results.count, 3)
    }
}

@MainActor
final class BikeshareAndDeparturesModelTests: XCTestCase {
    private let folsom = Coordinate(lat: 37.78711, lon: -122.39485)

    func testDocksLoadOnlyWhenZoomedInAndAreCached() async {
        let backend = FakeBackend()
        let model = BikeshareModel(planner: { try TripPlannerClient(endpoints: .localStack, transport: backend) }, maximumAge: 60)
        let start = Date(timeIntervalSince1970: 1_796_315_400)

        await model.regionChanged(BoundingBox(center: folsom, latitudeDelta: 0.3, longitudeDelta: 0.3), now: start)
        XCTAssertTrue(backend.requests.isEmpty, "zoomed out: nothing is loaded")
        XCTAssertTrue(model.visibleStations.isEmpty)

        await model.regionChanged(BoundingBox(center: folsom, latitudeDelta: 0.01, longitudeDelta: 0.01), now: start)
        XCTAssertEqual(backend.requests.count, 1)
        XCTAssertEqual(model.allStations.count, 3)
        XCTAssertEqual(model.visibleStations.map(\.name), ["Folsom St at 1st St"])
        XCTAssertNotNil(model.visibleStations.first?.bikesAvailable)

        // Panning shortly after uses the loaded docks.
        let funston = Coordinate(lat: 37.76393402521409, lon: -122.47065067291258)
        await model.regionChanged(BoundingBox(center: funston, latitudeDelta: 0.01, longitudeDelta: 0.01), now: start.addingTimeInterval(30))
        XCTAssertEqual(backend.requests.count, 1)
        XCTAssertEqual(model.visibleStations.map(\.name), ["Funston Ave at Irving St"])

        // Counts older than a minute are refreshed.
        await model.regionChanged(BoundingBox(center: funston, latitudeDelta: 0.01, longitudeDelta: 0.01), now: start.addingTimeInterval(90))
        XCTAssertEqual(backend.requests.count, 2)

        await model.regionChanged(BoundingBox(center: funston, latitudeDelta: 0.3, longitudeDelta: 0.3), now: start.addingTimeInterval(95))
        XCTAssertTrue(model.visibleStations.isEmpty)
    }

    func testDocksAreSimplyMissingWhenTheBackendFails() async {
        let backend = FakeBackend()
        backend.fail(with: URLError(.cannotConnectToHost))
        let model = BikeshareModel(planner: { try TripPlannerClient(endpoints: .localStack, transport: backend) })
        await model.regionChanged(BoundingBox(center: folsom, latitudeDelta: 0.01, longitudeDelta: 0.01))
        XCTAssertTrue(model.visibleStations.isEmpty)
    }

    func testDepartures() async throws {
        let backend = FakeBackend()
        let model = DeparturesModel(stopID: "1:901901", planner: { try TripPlannerClient(endpoints: .localStack, transport: backend) })
        XCTAssertEqual(model.state, .loading)
        await model.load()
        guard case .loaded(let stop) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(stop.name, "Daly City")
        let first = try XCTUnwrap(stop.stoptimesWithoutPatterns.first)
        XCTAssertEqual(first.title, "\(first.trip?.route?.shortName ?? "") to \(first.headsign ?? "")")
        XCTAssertFalse(first.title.hasPrefix(" "))
        XCTAssertEqual(first.liveStatus, first.isLive ? Formatting.delay(Double(first.departureDelay ?? 0)) : nil)

        backend.fail(with: URLError(.notConnectedToInternet))
        await model.load()
        XCTAssertEqual(model.state, .failed("No internet connection."))
    }

    func testVehiclesModelShowsNoneWhileTheBackendHasNoFeed() async throws {
        // The fake backend, like the public server today, knows no vehicle positions.
        let backend = FakeBackend()
        let model = VehiclesModel(planner: { try TripPlannerClient(endpoints: .localStack, transport: backend) })
        let plan = try TripPlannerClient.decode(PlanData.self, from: try Samples.response("plan-walk-transit.json"))
        let itinerary = try XCTUnwrap(plan.plan?.itineraries.first)
        await model.refresh(itinerary, now: Samples.sampleTime)
        XCTAssertEqual(model.vehicles, [])
        XCTAssertEqual(model.updatedAt, Samples.sampleTime)
        // One request per transit leg, each with the trip's id.
        let bodies = backend.requests.compactMap { $0.httpBody.map { String(decoding: $0, as: UTF8.self) } }.filter { $0.contains("vehiclePositions") }
        XCTAssertEqual(bodies.count, 3)
        XCTAssertTrue(bodies[0].contains("1:SF:"))
    }
}
