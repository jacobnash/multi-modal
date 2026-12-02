import XCTest
@testable import BayTripKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ClientTests: XCTestCase {
    private let endpoint = URL(string: "http://localhost:8085/otp/routers/default/index/graphql")!

    // MARK: Trip planning

    func testPlanSendsTheQueryAndVariablesAndReadsTheAnswer() async throws {
        let transport = StubTransport(try Fixtures.response("plan-walk-transit.json"))
        let client = TripPlannerClient(endpoint: endpoint, transport: transport)
        let variables = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet,
                                                     time: .leaveAt(Fixtures.sampleTime), settings: RiderSettings(), numItineraries: 3)
        let plan = try await client.plan(variables)
        XCTAssertEqual(plan.itineraries.count, 2)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(request.url, endpoint)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")

        struct Body: Decodable {
            let query: String
            let variables: PlanVariables
        }
        let body = try JSONDecoder().decode(Body.self, from: try XCTUnwrap(request.httpBody))
        XCTAssertEqual(body.query, PlanQuery.text)
        XCTAssertEqual(body.variables, try Fixtures.requestVariables("plan-walk-transit.json"))
    }

    func testFieldErrorsNextToDataAreNotFatal() async throws {
        // OpenTripPlanner reports an error for a single field and still delivers the rest (it did so for
        // `trip.bikesAllowed`, which the query no longer selects). Such an answer must not fail the call.
        var answer = try XCTUnwrap(JSONSerialization.jsonObject(with: try Fixtures.part("plan-walk-transit.json", "response")) as? [String: Any])
        XCTAssertNil(answer["errors"], "the samples are clean now")
        answer["errors"] = [["message": "Can't serialize value (/plan/itineraries[0]/legs[1]/trip/x)", "path": ["plan"]]]
        let response = HTTPResponse(statusCode: 200, body: try JSONSerialization.data(withJSONObject: answer))
        let client = TripPlannerClient(endpoint: endpoint, transport: StubTransport(response))
        let plan = try await client.plan(try Fixtures.requestVariables("plan-walk-transit.json"))
        XCTAssertEqual(plan.itineraries.first?.legs.count, 7)
    }

    func testQueryDoesNotAskForTheBrokenField() {
        XCTAssertFalse(PlanQuery.text.contains("bikesAllowed"))
        XCTAssertTrue(PlanQuery.text.contains("fareProducts"))
    }

    func testLegSwapPlanSendsTheCursor() async throws {
        let transport = StubTransport(try Fixtures.response("plan-leg-swap-drive-to-millbrae.json"))
        let client = TripPlannerClient(endpoint: endpoint, transport: transport)
        let original = try Fixtures.plan("plan-walk-transit.json").itineraries[0]
        let option = try XCTUnwrap(LegSwap.options(forLegAt: 5, of: original, origin: Fixtures.sternGrove, destination: Fixtures.grantStreet)
            .first { $0.kind == .driveToHere })
        let variables = PlanRequestBuilder.variables(from: Fixtures.sternGrove, to: Fixtures.grantStreet, time: .leaveAt(Fixtures.sampleTime),
                                                     settings: RiderSettings(), numItineraries: 3, legSwap: option.swap)
        let plan = try await client.plan(variables)
        XCTAssertEqual(plan.itineraries[0].legs.first?.kind, .car)

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(transport.requests.first?.httpBody)) as? [String: Any])
        let sent = try XCTUnwrap((json["variables"] as? [String: Any])?["pageCursor"] as? String)
        XCTAssertTrue(sent.hasPrefix("legswap:"))
        XCTAssertEqual(LegSwap(pageCursor: sent), option.swap)
        // Same request as the sample: same ends (by name and stop id) and mode.
        let sample = try XCTUnwrap(LegSwap(pageCursor: try XCTUnwrap(try Fixtures.requestVariables("plan-leg-swap-drive-to-millbrae.json", "variables").pageCursor)))
        XCTAssertEqual(option.swap.a, sample.a)
        XCTAssertEqual([option.swap.b.name, option.swap.b.stop], [sample.b.name, sample.b.stop])
        XCTAssertEqual(option.swap.mode, sample.mode)
    }

    func testInvalidLegSwapAnswer() async throws {
        let body = Data(#"{"errors": [{"message": "Invalid leg swap: mode"}]}"#.utf8)
        let client = TripPlannerClient(endpoint: endpoint, transport: StubTransport(HTTPResponse(statusCode: 400, body: body)))
        do {
            _ = try await client.plan(try Fixtures.requestVariables("plan-walk-transit.json"))
            XCTFail("expected an error")
        } catch let error as BackendError {
            XCTAssertEqual(error, .graphQL(messages: ["Invalid leg swap: mode"]))
            XCTAssertEqual(error.errorDescription, "Invalid leg swap: mode")
        }
    }

    func testProxyCanNotReachTheRouter() async throws {
        let body = Data("OpenTripPlanner is not reachable: timed out".utf8)
        let client = TripPlannerClient(endpoint: endpoint, transport: StubTransport(HTTPResponse(statusCode: 502, body: body)))
        do {
            _ = try await client.bikeRentalStations()
            XCTFail("expected an error")
        } catch let error as BackendError {
            XCTAssertEqual(error, .http(status: 502, message: "OpenTripPlanner is not reachable: timed out"))
        }
    }

    func testErrorsWithoutDataAndUnreadableAnswers() {
        let errors = HTTPResponse(statusCode: 200, body: Data(#"{"errors":[{"message":"Validation error"}],"data":null}"#.utf8))
        XCTAssertThrowsError(try TripPlannerClient.decode(PlanData.self, from: errors)) {
            XCTAssertEqual($0 as? BackendError, .graphQL(messages: ["Validation error"]))
        }
        let html = HTTPResponse(statusCode: 503, body: Data("<html>Bad gateway</html>".utf8))
        XCTAssertThrowsError(try TripPlannerClient.decode(PlanData.self, from: html)) {
            XCTAssertEqual($0 as? BackendError, .http(status: 503, message: nil))
            XCTAssertEqual(($0 as? BackendError)?.errorDescription, "The server answered with an error (HTTP 503).")
        }
        let garbage = HTTPResponse(statusCode: 200, body: Data("not json".utf8))
        XCTAssertThrowsError(try TripPlannerClient.decode(PlanData.self, from: garbage)) {
            guard case .invalidResponse = $0 as? BackendError else { return XCTFail("\($0)") }
        }
        let empty = HTTPResponse(statusCode: 200, body: Data("{}".utf8))
        XCTAssertThrowsError(try TripPlannerClient.decode(PlanData.self, from: empty))
    }

    func testTransportErrorsArePassedOn() async {
        let client = TripPlannerClient(endpoint: endpoint, transport: StubTransport { _ in throw URLError(.cannotConnectToHost) })
        do {
            _ = try await client.agencies()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .cannotConnectToHost)
        }
    }

    func testBikeshareStationsAgenciesAndDepartures() async throws {
        let transport = StubTransport { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            if body.contains("bikeRentalStations") { return try Fixtures.response("bikeshare-stations.json") }
            if body.contains("agencies") { return try Fixtures.response("agencies.json") }
            return try Fixtures.response("stop-departures.json")
        }
        let client = TripPlannerClient(endpoint: endpoint, transport: transport)
        let stations = try await client.bikeRentalStations()
        XCTAssertEqual(stations.count, 3)
        let agencies = try await client.agencies()
        XCTAssertEqual(agencies.count, 41)
        let departures = try await client.departures(stopID: "1:901901", count: 4)
        XCTAssertEqual(departures?.stoptimesWithoutPatterns.count, 4)

        let bodies = try transport.requests.map { try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap($0.httpBody)) as? [String: Any]) }
        XCTAssertEqual(bodies[0]["query"] as? String, "{ bikeRentalStations { stationId name lat lon bikesAvailable spacesAvailable capacity networks state } }")
        XCTAssertEqual(bodies[1]["query"] as? String, "{ agencies { gtfsId name } }")
        let variables = try XCTUnwrap(bodies[2]["variables"] as? [String: Any])
        XCTAssertEqual(variables["id"] as? String, "1:901901")
        XCTAssertEqual(variables["numberOfDepartures"] as? Int, 4)
    }

    func testUnknownStopHasNoDepartures() async throws {
        let client = TripPlannerClient(endpoint: endpoint, transport: StubTransport(HTTPResponse(statusCode: 200, body: Data(#"{"data":{"stop":null}}"#.utf8))))
        let departures = try await client.departures(stopID: "1:nope")
        XCTAssertNil(departures)
    }

    // MARK: Endpoints

    func testServiceEndpoints() throws {
        XCTAssertEqual(try ServiceEndpoints.localStack.graphQLURL().absoluteString, "http://localhost:8085/otp/routers/default/index/graphql")
        XCTAssertEqual(try ServiceEndpoints.localStack.geocoderURL().absoluteString, "http://localhost:4000/v1")
        let typed = ServiceEndpoints(tripPlanningBaseURL: " https://trips.example.org/ ", geocoderBaseURL: "https://geocoder.example.org/v1/")
        XCTAssertEqual(try typed.graphQLURL().absoluteString, "https://trips.example.org/otp/routers/default/index/graphql")
        XCTAssertEqual(try typed.geocoderURL().absoluteString, "https://geocoder.example.org/v1")
        for bad in ["", "localhost:8085", "ftp://example.org", "http://"] {
            XCTAssertThrowsError(try ServiceEndpoints(tripPlanningBaseURL: bad, geocoderBaseURL: bad).graphQLURL(), bad) {
                XCTAssertEqual($0 as? BackendError, .invalidURL(bad))
            }
        }
    }

    // MARK: Geocoder

    private func requestLine(_ url: URL) -> String {
        "GET \(url.path)?\(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? "")"
    }

    func testGeocoderURLsMatchTheSampleRequests() throws {
        let client = try GeocoderClient(endpoints: .localStack, bounds: nil, transport: StubTransport(HTTPResponse(statusCode: 200, body: Data())))
        func sample(_ name: String) throws -> String {
            try JSONDecoder().decode(String.self, from: try Fixtures.part(name, "request"))
        }
        XCTAssertEqual(requestLine(try client.autocompleteURL("1825 s grant", focus: Coordinate(lat: 37.55, lon: -122.31), size: 3)),
                       try sample("geocode-autocomplete.json"))
        XCTAssertEqual(requestLine(try client.autocompleteURL("Embarcadero", focus: Coordinate(lat: 37.7749, lon: -122.4194), size: 3)),
                       try sample("geocode-autocomplete-station.json"))
        XCTAssertEqual(requestLine(try client.reverseURL(Coordinate(lat: 37.7955, lon: -122.3937), size: 1)),
                       try sample("geocode-reverse.json"))
        XCTAssertEqual(try client.autocompleteURL("x").host, "localhost")
        XCTAssertEqual(try client.autocompleteURL("x").port, 4000)
    }

    func testGeocoderRestrictsResultsToTheCoveredArea() throws {
        let client = GeocoderClient(baseURL: URL(string: "https://geocoder.example.org/v1")!, transport: StubTransport(HTTPResponse(statusCode: 200, body: Data())))
        let url = try client.searchURL("Caltrain 4th & King + B/C", size: 5)
        XCTAssertEqual(url.path, "/v1/search")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["text"], "Caltrain 4th & King + B/C")
        XCTAssertEqual(items["size"], "5")
        XCTAssertEqual(items["boundary.rect.min_lat"], "36.9")
        XCTAssertEqual(items["boundary.rect.max_lat"], "38.6")
        XCTAssertEqual(items["boundary.rect.min_lon"], "-123.1")
        XCTAssertEqual(items["boundary.rect.max_lon"], "-121.5")
        XCTAssertNil(items["focus.point.lat"])
        let query = try XCTUnwrap(url.query)
        XCTAssertTrue(query.contains("%26") && query.contains("%2B"), "& and + are escaped: \(query)")
    }

    func testAutocompleteThroughTheTransport() async throws {
        let transport = StubTransport(try Fixtures.response("geocode-autocomplete-station.json"))
        let client = try GeocoderClient(endpoints: .localStack, transport: transport)
        let features = try await client.autocomplete("Embarcadero", focus: Coordinate(lat: 37.7749, lon: -122.4194), size: 3)
        XCTAssertEqual(features.first?.name, "Embarcadero BART")
        XCTAssertEqual(transport.requests.first?.url?.path, "/v1/autocomplete")
        XCTAssertEqual(transport.requests.first?.httpMethod ?? "GET", "GET")
    }

    func testGeocoderErrors() {
        XCTAssertThrowsError(try GeocoderClient.decode(HTTPResponse(statusCode: 500, body: Data()))) {
            XCTAssertEqual($0 as? BackendError, .http(status: 500, message: nil))
        }
        XCTAssertThrowsError(try GeocoderClient.decode(HTTPResponse(statusCode: 200, body: Data("nope".utf8))))
    }
}
