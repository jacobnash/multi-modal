import XCTest
@testable import BayTripKit

/// The contract agreed with the backend: on each step of a bike leg the trip-proxy adds `bikeFacility`
/// ("PATH" | "LANE" | "ROUTE" | "ROAD" | "UNKNOWN") and optionally `surface` ("PAVED" | "UNPAVED"), and may
/// add `bikeFacilityMeters` per leg. Neither is in the router's schema. No captured sample exists yet;
/// these tests use answers written to that contract.
final class BikeFacilityTests: XCTestCase {
    private func leg(mode: String = "BICYCLE", steps: [(Double, String?, String?)], totals: String? = nil) throws -> Leg {
        let stepJSON = steps.map { distance, facility, surface in
            var json = #"{"distance":\#(distance),"relativeDirection":"CONTINUE","streetName":"X","lat":37.7,"lon":-122.4"#
            if let facility { json += #","bikeFacility":"\#(facility)""# }
            if let surface { json += #","surface":"\#(surface)""# }
            return json + "}"
        }.joined(separator: ",")
        let json = #"{"mode":"\#(mode)","startTime":0,"endTime":600000,"transitLeg":false,"from":{"lat":1,"lon":2},"to":{"lat":3,"lon":4},"steps":[\#(stepJSON)]\#(totals.map { #","bikeFacilityMeters":\#($0)"# } ?? "")}"#
        return try JSONDecoder().decode(Leg.self, from: Data(json.utf8))
    }

    func testTheQueryNeverAsksForTheProxyFields() {
        // The router checks the query against its own schema and would reject the whole request.
        for name in ["bikeFacility", "surface", "bikeFacilityMeters"] {
            XCTAssertFalse(PlanQuery.text.contains(name), name)
        }
        // What the proxy needs in the query to add them.
        XCTAssertTrue(PlanQuery.text.contains("steps { distance relativeDirection absoluteDirection streetName lat lon }"))
        XCTAssertTrue(PlanQuery.text.contains("legGeometry { length points }"))
    }

    func testStepsDecodeWithAndWithoutTheFields() throws {
        let ridden = try leg(steps: [(700, "PATH", "PAVED"), (500, "LANE", nil), (300, "ROUTE", nil), (100, "ROAD", "UNPAVED"), (50, "SOMETHING_NEW", nil), (40, nil, nil)])
        XCTAssertEqual(ridden.steps?.map(\.facility), [.path, .lane, .route, .road, .unknown, .unknown])
        XCTAssertEqual(ridden.steps?.map(\.isUnpaved), [false, false, false, true, false, false])
        XCTAssertEqual(BikeFacility.path.label, "Bike path")
        XCTAssertTrue(BikeFacility.lane.isDedicated)
        XCTAssertFalse(BikeFacility.route.isDedicated)
    }

    func testSharesFromSteps() throws {
        let shares = BikeFacilityShares(leg: try leg(steps: [(700, "PATH", nil), (500, "LANE", nil), (300, "ROUTE", nil), (100, "ROAD", nil), (400, nil, nil)]))
        XCTAssertEqual(shares.total, 2000)
        XCTAssertEqual(shares.known, 1600)
        XCTAssertTrue(shares.isKnown)
        // Shares are of the distance that is known, so an unlabelled stretch does not count for or against.
        XCTAssertEqual(shares.share(of: .path), 700.0 / 1600, accuracy: 1e-9)
        XCTAssertEqual(shares.dedicatedShare, 0.75, accuracy: 1e-9)
        XCTAssertEqual(shares.share(of: .unknown), 0)
        XCTAssertEqual(shares.summary, "75% on bike paths and lanes")
        XCTAssertEqual(shares.detail(units: .imperial), "Bike path 0.4 mi · Bike lane 0.3 mi · Bike route 1000 ft · Road 350 ft")
        XCTAssertEqual(shares.breakdown.map(\.facility), [.path, .lane, .route, .road, .unknown])
    }

    func testTheLegTotalsWinOverTheSteps() throws {
        // A step is one street name and can cover several kinds of way; the per-leg totals are exact.
        let totals = #"{"PATH":1200,"LANE":800,"ROUTE":300,"ROAD":150,"UNKNOWN":0}"#
        let shares = BikeFacilityShares(leg: try leg(steps: [(2450, "ROAD", nil)], totals: totals))
        XCTAssertEqual(shares.meters[.path], 1200)
        XCTAssertEqual(shares.total, 2450)
        XCTAssertNil(shares.meters[.unknown], "zero is left out")
        XCTAssertEqual(shares.summary, "82% on bike paths and lanes")

        // Totals that say nothing fall back to the steps.
        let empty = BikeFacilityShares(leg: try leg(steps: [(100, "LANE", nil)], totals: #"{"UNKNOWN":0}"#))
        XCTAssertEqual(empty.meters, [.lane: 100])
    }

    func testNothingIsShownWhenTheBackendSaysNothing() throws {
        // An older proxy: no fields at all.
        let old = BikeFacilityShares(leg: try leg(steps: [(700, nil, nil), (300, nil, nil)]))
        XCTAssertFalse(old.isKnown)
        XCTAssertNil(old.summary)
        XCTAssertNil(old.detail(units: .metric))
        XCTAssertEqual(old.dedicatedShare, 0)
        // Walking is not a bike leg, whatever its steps say.
        XCTAssertEqual(BikeFacilityShares(leg: try leg(mode: "WALK", steps: [(700, "PATH", nil)])).total, 0)
        // The captured samples predate the fields.
        for name in ["plan-bike-transit.json", "plan-ebike-only.json", "plan-walk-transit.json"] {
            for itinerary in try Fixtures.plan(name).itineraries {
                XCTAssertNil(ItineraryPresentation(itinerary).bikeFacilitySummary, name)
            }
        }
    }

    func testATripAddsUpItsBikeLegs() throws {
        let first = try leg(steps: [(600, "PATH", nil), (400, "ROAD", nil)])
        let train = try leg(mode: "RAIL", steps: [])
        let last = try leg(steps: [(1000, "LANE", nil)])
        let trip = Itinerary(startTime: 0, endTime: 1, duration: 1, legs: [first, train, last])
        let shares = BikeFacilityShares(itinerary: trip)
        XCTAssertEqual(shares.total, 2000)
        XCTAssertEqual(shares.dedicatedShare, 0.8, accuracy: 1e-9)
        XCTAssertEqual(ItineraryPresentation(trip).bikeFacilitySummary, "80% on bike paths and lanes")
        // The fields survive a live-time update of the trip.
        XCTAssertEqual(first.retimed(startTime: 5, endTime: 6).steps?.first?.facility, .path)
    }
}
