import Foundation
import XCTest
@testable import BayTripKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The captured requests and responses in docs/api-samples are the fixtures. They are read
/// from the repository by path, so there is one source of truth. (This works wherever the
/// tests run on the machine that holds the checkout: Linux, macOS and the iOS simulator.)
enum Fixtures {
    static let repositoryRoot: URL = {
        // .../ios/BayTripKit/Tests/BayTripKitTests/Fixtures.swift -> repository root
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    static let samples = repositoryRoot.appendingPathComponent("docs/api-samples")

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: samples.appendingPathComponent(name))
    }

    static func text(_ name: String) throws -> String {
        String(decoding: try data(name), as: UTF8.self)
    }

    /// The value under `key` of a sample, re-encoded, e.g. the `response` of a plan sample.
    static func part(_ name: String, _ keys: String...) throws -> Data {
        var node = try JSONSerialization.jsonObject(with: try data(name))
        for key in keys {
            guard let dictionary = node as? [String: Any], let next = dictionary[key] else {
                throw NSError(domain: "Fixtures", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(name) has no \(key)"])
            }
            node = next
        }
        return try JSONSerialization.data(withJSONObject: node, options: [.fragmentsAllowed])
    }

    static func response(_ name: String) throws -> HTTPResponse {
        HTTPResponse(statusCode: 200, body: try part(name, "response"))
    }

    static func plan(_ name: String) throws -> Plan {
        let data = try TripPlannerClient.decode(PlanData.self, from: try response(name))
        return try XCTUnwrap(data.plan)
    }

    static func requestVariables(_ name: String, _ keys: String...) throws -> PlanVariables {
        var node = try JSONSerialization.jsonObject(with: try data(name))
        for key in ["request"] + keys {
            node = try XCTUnwrap((node as? [String: Any])?[key])
        }
        return try JSONDecoder().decode(PlanVariables.self, from: try JSONSerialization.data(withJSONObject: node))
    }

    // The trip of most samples.
    static let sternGrove = TripPlace(name: "Stern Grove", lat: 37.7362, lon: -122.4788)
    static let grantStreet = TripPlace(name: "1825 South Grant Street, San Mateo", lat: 37.553958, lon: -122.30001)
    static let potreroHill = TripPlace(name: "Potrero Hill", lat: 37.7605, lon: -122.4009)
    static let ferryBuilding = TripPlace(name: "Ferry Building", lat: 37.7955, lon: -122.3937)
    /// 2026-12-03 08:30:00 in America/Los_Angeles, the time of the samples.
    static let sampleTime = Date(timeIntervalSince1970: 1_796_315_400)

    /// `OPERATOR_FILTERS` from the repository's `.env`.
    static func operatorsFromEnv() throws -> [OperatorFilter] {
        let env = String(decoding: try Data(contentsOf: repositoryRoot.appendingPathComponent(".env")), as: UTF8.self)
        let line = try XCTUnwrap(env.split(separator: "\n").first { $0.hasPrefix("OPERATOR_FILTERS=") })
        let json = line.dropFirst("OPERATOR_FILTERS=".count).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
        return try JSONDecoder().decode([OperatorFilter].self, from: Data(json.utf8))
    }
}

/// Answers every request with a canned response and remembers what was asked.
final class StubTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let answer: @Sendable (URLRequest) throws -> HTTPResponse

    init(_ answer: @escaping @Sendable (URLRequest) throws -> HTTPResponse) {
        self.answer = answer
    }

    convenience init(_ response: HTTPResponse) {
        self.init { _ in response }
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    private func record(_ request: URLRequest) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(request)
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        record(request)
        return try answer(request)
    }
}
