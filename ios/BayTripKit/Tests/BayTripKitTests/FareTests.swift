import XCTest
@testable import BayTripKit

final class FareTests: XCTestCase {
    /// The totals, computed independently from the raw JSON of a sample: per medium the sum over the legs.
    private func expectedCents(_ name: String, itinerary: Int, medium: String) throws -> (cents: Int, complete: Bool, priced: Int) {
        let data = try Fixtures.part(name, "response", "data", "plan", "itineraries")
        let itineraries = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let legs = try XCTUnwrap(itineraries[itinerary]["legs"] as? [[String: Any]])
        var cents = 0, complete = true, priced = 0
        for leg in legs {
            let uses = (leg["fareProducts"] as? [[String: Any]] ?? []).filter {
                (($0["product"] as? [String: Any])?["medium"] as? [String: Any])?["id"] as? String == medium
            }
            if uses.isEmpty {
                if leg["transitLeg"] as? Bool == true { complete = false }
                continue
            }
            priced += 1
            for use in uses {
                let amount = try XCTUnwrap((((use["product"] as? [String: Any])?["price"] as? [String: Any])?["amount"] as? NSNumber)?.doubleValue)
                cents += Int((amount * 100).rounded())
            }
        }
        return (cents, complete, priced)
    }

    func testTotalsOfEverySampleAreTheSumOverTheLegs() throws {
        for name in ["plan-walk-transit.json", "plan-bike-transit.json", "plan-ebike-only.json", "plan-bikeshare.json",
                     "plan-without-muni.json", "plan-leg-swap-drive-to-millbrae.json"] {
            for (index, itinerary) in try Fixtures.plan(name).itineraries.enumerated() {
                for medium in FareMedium.allCases {
                    let expected = try expectedCents(name, itinerary: index, medium: medium.rawValue)
                    let total = Fares.total(of: itinerary, medium: medium)
                    if expected.priced == 0 {
                        XCTAssertNil(total, "\(name) \(index) \(medium)")
                    } else {
                        XCTAssertEqual(total, FareTotal(cents: expected.cents, complete: expected.complete), "\(name) \(index) \(medium)")
                    }
                }
            }
        }
    }

    func testWalkAndTransitSample() throws {
        // Muni bus $3.00 cash / $2.85 Clipper, BART $5.20, Caltrain $4.00.
        let itinerary = try Fixtures.plan("plan-walk-transit.json").itineraries[0]
        let summary = Fares.summary(of: itinerary)
        XCTAssertEqual(summary.cash, FareTotal(cents: 1220, complete: true))
        XCTAssertEqual(summary.clipper, FareTotal(cents: 1205, complete: true))
        XCTAssertEqual(summary[.clipper]?.cents, 1205)
        XCTAssertEqual(summary.text, "$12.20 · Clipper $12.05")
        XCTAssertEqual(ItineraryPresentation(itinerary).fare, "$12.20 · Clipper $12.05")

        XCTAssertNil(Fares.text(for: itinerary.legs[0]), "walking has no fare")
        XCTAssertEqual(Fares.text(for: itinerary.legs[1]), "$3.00 · Clipper $2.85")
        XCTAssertEqual(Fares.text(for: itinerary.legs[3]), "$5.20", "one value when cash and Clipper are equal")
        XCTAssertEqual(Fares.cents(of: itinerary.legs[1], medium: .clipper), 285)
        XCTAssertNil(Fares.cents(of: itinerary.legs[0], medium: .cash))

        let product = try XCTUnwrap(itinerary.legs[1].fareProducts?.first?.product)
        XCTAssertEqual(product.name, "single ride")
        XCTAssertEqual(product.medium?.id, "cash")
        XCTAssertEqual(product.medium?.name, "Cash or ticket")
        XCTAssertEqual(product.price?.amount, 3.0)
        XCTAssertEqual(product.price?.currency?.code, "USD")
        XCTAssertEqual(product.price?.currency?.digits, 2)
        XCTAssertEqual(product.riderCategory?.name, "Adult")
    }

    func testFreeTransferAndFreeRide() throws {
        // Muni bus, then Muni Metro within the transfer window: the second leg costs nothing.
        let muni = try Fixtures.plan("plan-bikeshare.json").itineraries[1]
        XCTAssertEqual(Fares.summary(of: muni).text, "$3.00 · Clipper $2.85")
        XCTAssertEqual(Fares.cents(of: muni.legs[3], medium: .cash), 0)
        XCTAssertEqual(Fares.text(for: muni.legs[3]), "Free transfer from Muni within 120 min")

        // A shuttle that is simply free.
        let shuttle = try Fixtures.plan("plan-leg-swap-drive-to-millbrae.json").itineraries[1].legs[2]
        XCTAssertEqual(shuttle.route?.shortName, "NFC Shuttle")
        XCTAssertEqual(Fares.text(for: shuttle), "Free")
    }

    func testTripsWithoutTransitHaveNoFare() throws {
        let ebike = try Fixtures.plan("plan-ebike-only.json").itineraries[0]
        XCTAssertEqual(Fares.summary(of: ebike), FareSummary())
        XCTAssertNil(Fares.summary(of: ebike).text)
        XCTAssertNil(ItineraryPresentation(ebike).fare)
        // Bay Wheels rides are not priced by the backend, so nothing is claimed.
        XCTAssertNil(ItineraryPresentation(try Fixtures.plan("plan-bikeshare.json").itineraries[0]).fare)
    }

    private func leg(transit: Bool, fares: String?) throws -> Leg {
        let products = fares.map { #","fareProducts":\#($0)"# } ?? ""
        let json = #"{"mode":"\#(transit ? "BUS" : "WALK")","startTime":0,"endTime":60000,"transitLeg":\#(transit)\#(products),"from":{"lat":1,"lon":2},"to":{"lat":3,"lon":4}}"#
        return try JSONDecoder().decode(Leg.self, from: Data(json.utf8))
    }

    private func use(_ medium: String, _ amount: String, name: String = "single ride") -> String {
        #"{"id":"u","product":{"id":"p","name":"\#(name)","price":{"amount":\#(amount),"currency":{"code":"USD","digits":2}},"medium":{"id":"\#(medium)","name":"x"}}}"#
    }

    private func itinerary(_ legs: [Leg]) -> Itinerary {
        Itinerary(startTime: 0, endTime: 1, duration: 1, walkDistance: nil, elevationGained: nil, elevationLost: nil, legs: legs)
    }

    func testUnpricedTransitLegMakesTheTotalALowerBound() throws {
        let trip = itinerary([
            try leg(transit: false, fares: "[]"),
            try leg(transit: true, fares: "[\(use("cash", "2.25")),\(use("clipper", "2.05"))]"),
            try leg(transit: true, fares: "[]"),
            try leg(transit: true, fares: "[\(use("clipper", "4.75"))]"),
        ])
        let summary = Fares.summary(of: trip)
        XCTAssertEqual(summary.cash, FareTotal(cents: 225, complete: false))
        XCTAssertEqual(summary.clipper, FareTotal(cents: 680, complete: false))
        XCTAssertEqual(summary.text, "from $2.25 · Clipper from $6.80")

        // Old backend without fares: the field is missing altogether.
        let unknown = itinerary([try leg(transit: true, fares: nil), try leg(transit: false, fares: nil)])
        XCTAssertEqual(Fares.summary(of: unknown), FareSummary())
        XCTAssertNil(Fares.text(for: unknown.legs[0]))
    }

    func testCentsAreExact() throws {
        // Amounts that are not exact in binary floating point must not drift when summed.
        let legs = try (0..<10).map { _ in try leg(transit: true, fares: "[\(use("cash", "0.1")),\(use("clipper", "2.85"))]") }
        let summary = Fares.summary(of: itinerary(legs))
        XCTAssertEqual(summary.cash, FareTotal(cents: 100, complete: true))
        XCTAssertEqual(summary.clipper, FareTotal(cents: 2850, complete: true))
        XCTAssertEqual(Fares.cents(1.15), 115)
        XCTAssertEqual(Fares.cents(2.675), 268)
        XCTAssertEqual(Fares.cents(0), 0)
    }

    func testTexts() throws {
        XCTAssertEqual(Fares.money(cents: 0), "$0.00")
        XCTAssertEqual(Fares.money(cents: 5), "$0.05")
        XCTAssertEqual(Fares.money(cents: 1220), "$12.20")
        XCTAssertEqual(Fares.money(cents: 123456), "$1234.56")
        XCTAssertEqual(FareTotal(cents: 700, complete: false).text, "from $7.00")
        XCTAssertEqual(FareSummary(cash: FareTotal(cents: 400, complete: true), clipper: FareTotal(cents: 400, complete: true)).text, "$4.00")
        XCTAssertEqual(FareSummary(cash: nil, clipper: FareTotal(cents: 400, complete: true)).text, "Clipper $4.00")
        XCTAssertEqual(FareSummary(cash: FareTotal(cents: 400, complete: false), clipper: nil).text, "from $4.00")
        // Equal amounts but only one of them complete are two different statements.
        XCTAssertEqual(FareSummary(cash: FareTotal(cents: 400, complete: true), clipper: FareTotal(cents: 400, complete: false)).text, "$4.00 · Clipper from $4.00")
        XCTAssertEqual(Fares.text(for: try leg(transit: true, fares: "[\(use("cash", "0", name: "same ride as the previous leg"))]")), "Free: same ride as the previous leg")
        XCTAssertEqual(Fares.disclaimer, "Regular adult single-ride fares. Passes and discounts are not included.")
    }
}
