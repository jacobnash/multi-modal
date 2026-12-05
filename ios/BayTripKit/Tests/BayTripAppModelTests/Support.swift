import BayTripKit
import Foundation
import XCTest
@testable import BayTripAppModel
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum Samples {
    static let repositoryRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    /// The `response` of a file in docs/api-samples.
    static func response(_ name: String) throws -> HTTPResponse {
        let data = try Data(contentsOf: repositoryRoot.appendingPathComponent("docs/api-samples/\(name)"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return HTTPResponse(statusCode: 200, body: try JSONSerialization.data(withJSONObject: try XCTUnwrap(json["response"])))
    }

    static func appResource(_ name: String) throws -> Data {
        try Data(contentsOf: repositoryRoot.appendingPathComponent("ios/App/Resources/\(name)"))
    }

    static let sternGrove = TripPlace(name: "Stern Grove", lat: 37.7362, lon: -122.4788)
    static let grantStreet = TripPlace(name: "1825 South Grant Street, San Mateo", lat: 37.553958, lon: -122.30001)
    static let sampleTime = Date(timeIntervalSince1970: 1_796_315_400)
}

/// A fake backend: answers by the kind of request and records what was asked.
final class FakeBackend: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private var failure: Error?
    private var planResponses: [HTTPResponse] = []
    private var planResponsesByText: [(text: String, response: HTTPResponse)] = []
    var delay: Duration = .zero

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func fail(with error: Error?) {
        lock.lock()
        failure = error
        lock.unlock()
    }

    /// Answers to plan requests without a leg swap, used in order before the default sample.
    func queuePlanResponse(_ response: HTTPResponse) {
        lock.lock()
        planResponses.append(response)
        lock.unlock()
    }

    /// The answer to plan requests whose body contains a text (for example the name of a place),
    /// whatever order the requests arrive in.
    func setPlanResponse(_ response: HTTPResponse, forRequestsContaining text: String) {
        lock.lock()
        planResponsesByText.append((text, response))
        lock.unlock()
    }

    /// The variables of every plan request so far.
    var planVariables: [PlanVariables] {
        requests.compactMap { request in
            struct Body: Decodable {
                let variables: PlanVariables
            }
            return request.httpBody.flatMap { try? JSONDecoder().decode(Body.self, from: $0) }?.variables
        }
    }

    var geocoderQueries: [String] {
        requests.compactMap { request in
            guard let url = request.url, url.path.contains("/v1/") else { return nil }
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "text" }?.value
        }
    }

    /// Records the request and decides the answer at the moment the request arrives, so that answers
    /// are given out in the order of the requests however long each one then takes.
    private func record(_ request: URLRequest) -> (failure: Error?, queued: HTTPResponse?) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(request)
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        let isPlainPlan = body.contains("query Plan(") && !body.contains("legswap:")
        var queued: HTTPResponse?
        if isPlainPlan, let match = planResponsesByText.first(where: { body.contains($0.text) }) {
            queued = match.response
        } else if isPlainPlan, !planResponses.isEmpty {
            queued = planResponses.removeFirst()
        }
        return (failure, queued)
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (failure, queued) = record(request)
        if delay > .zero { try await Task.sleep(for: delay) }
        if let failure { throw failure }

        if request.url?.path.contains("/v1/") == true {
            return try Samples.response("geocode-autocomplete-station.json")
        }
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        if body.contains("bikeRentalStations") { return try Samples.response("bikeshare-stations.json") }
        if body.contains("vehiclePositions") {
            return HTTPResponse(statusCode: 200, body: Data(#"{"data":{"trip":{"gtfsId":"x","pattern":{"vehiclePositions":[]}}}}"#.utf8))
        }
        if body.contains("stoptimesWithoutPatterns") { return try Samples.response("stop-departures.json") }
        if body.contains("legswap:") { return try Samples.response("plan-leg-swap-drive-to-millbrae.json") }
        return try queued ?? Samples.response("plan-walk-transit.json")
    }
}

struct FixedLocation: LocationProviding {
    var result: Result<Coordinate, LocationError>

    func currentCoordinate() async throws -> Coordinate {
        try result.get()
    }
}
