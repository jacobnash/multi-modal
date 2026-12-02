import XCTest
@testable import BayTripKit

final class LegSwapTests: XCTestCase {
    private let millbrae = LegSwap(
        a: .init(name: "Stern Grove", lat: 37.7362, lon: -122.4788),
        b: .init(name: "Millbrae Caltrain Station Southbound", lat: 37.600271, lon: -122.386702, stop: "1:70062"),
        mode: .car)

    func testDecodesTheSampleCursor() throws {
        let cursor = try XCTUnwrap(try Fixtures.requestVariables("plan-leg-swap-drive-to-millbrae.json", "variables").pageCursor)
        XCTAssertEqual(LegSwap(pageCursor: cursor), millbrae)
        // The sample also carries the payload in clear.
        let clear = try JSONDecoder().decode(LegSwap.self, from: try Fixtures.part("plan-leg-swap-drive-to-millbrae.json", "request", "decodedLegSwap"))
        XCTAssertEqual(clear, millbrae)
    }

    func testCursorIsPrefixPlusBase64URLWithoutPadding() throws {
        let cursor = millbrae.pageCursor
        XCTAssertTrue(cursor.hasPrefix("legswap:"))
        let payload = String(cursor.dropFirst("legswap:".count))
        XCTAssertNil(payload.rangeOfCharacter(from: CharacterSet(charactersIn: "+/= \n")))
        // What the trip-proxy does: add the padding back, decode, read the JSON.
        let padded = payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            + String(repeating: "=", count: (4 - payload.count % 4) % 4)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(Data(base64Encoded: padded))) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["a", "b", "mode"])
        XCTAssertEqual(json["mode"] as? String, "CAR")
        let a = try XCTUnwrap(json["a"] as? [String: Any])
        XCTAssertEqual(Set(a.keys), ["name", "lat", "lon"], "no stop key when the place is not a stop")
        XCTAssertEqual(a["lat"] as? Double, 37.7362)
        XCTAssertEqual(a["lon"] as? Double, -122.4788)
        let b = try XCTUnwrap(json["b"] as? [String: Any])
        XCTAssertEqual(b["stop"] as? String, "1:70062")
        XCTAssertEqual(b["name"] as? String, "Millbrae Caltrain Station Southbound")
    }

    func testRoundTripWithNamesThatNeedURLSafeCharacters() {
        for name in ["Café Zoë – 24th & Mission", "???>>>~~~", "東京", ""] {
            let swap = LegSwap(a: .init(name: name, lat: 37.7, lon: -122.4, stop: "1:901901"), b: .init(name: "B", lat: 37.6, lon: -122.3), mode: .bicycle)
            XCTAssertEqual(LegSwap(pageCursor: swap.pageCursor), swap)
            XCTAssertNil(swap.pageCursor.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
        }
    }

    func testBase64URL() {
        XCTAssertEqual(Base64URL.encode(Data([0xFB, 0xFF])), "-_8")
        XCTAssertEqual(Base64URL.decode("-_8"), Data([0xFB, 0xFF]))
        XCTAssertEqual(Base64URL.encode(Data("a".utf8)), "YQ")
        XCTAssertEqual(Base64URL.decode("YQ"), Data("a".utf8))
        XCTAssertNil(Base64URL.decode("%%%"))
    }

    func testInvalidCursors() {
        XCTAssertNil(LegSwap(pageCursor: "eyJhIjp7fX0"), "no prefix")
        XCTAssertNil(LegSwap(pageCursor: "legswap:not base64"))
        XCTAssertNil(LegSwap(pageCursor: "legswap:" + Base64URL.encode(Data(#"{"a":{"name":"A","lat":1,"lon":2},"b":{"name":"B","lat":1,"lon":2},"mode":"TELEPORT"}"#.utf8))))
        XCTAssertNil(LegSwap(pageCursor: "legswap:" + Base64URL.encode(Data(#"{"a":{"name":"A"},"b":{"name":"B","lat":1,"lon":2},"mode":"CAR"}"#.utf8))))
    }

    // MARK: Helpers

    /// The sample cursor was captured with slightly different coordinates for the Caltrain platform than the
    /// plan sample has (about 50 m apart). The stop id, which is what the proxy routes by, is the same.
    private func assertIsTheSampleSwap(_ swap: LegSwap?, file: StaticString = #filePath, line: UInt = #line) throws {
        let swap = try XCTUnwrap(swap, file: file, line: line)
        XCTAssertEqual(swap.a, millbrae.a, file: file, line: line)
        XCTAssertEqual(swap.b.name, millbrae.b.name, file: file, line: line)
        XCTAssertEqual(swap.b.stop, "1:70062", file: file, line: line)
        XCTAssertEqual(swap.mode, .car, file: file, line: line)
        let distance = Coordinate(lat: swap.b.lat, lon: swap.b.lon).distance(to: Coordinate(lat: millbrae.b.lat, lon: millbrae.b.lon))
        XCTAssertLessThan(distance, 100, file: file, line: line)
    }

    func testDriveToHereOnTheCaltrainLegIsTheSampleSwap() throws {
        let itinerary = try Fixtures.plan("plan-walk-transit.json").itineraries[0]
        let caltrain = itinerary.legs[5]
        XCTAssertEqual(caltrain.mode, "RAIL")
        let swap = LegSwap.travelToStart(of: caltrain, from: Fixtures.sternGrove, by: .car)
        try assertIsTheSampleSwap(swap)
        XCTAssertEqual(swap.b.lat, caltrain.from.lat)
        XCTAssertEqual(swap.b.lon, caltrain.from.lon)

        let options = LegSwap.options(forLegAt: 5, of: itinerary, origin: Fixtures.sternGrove, destination: Fixtures.grantStreet)
        XCTAssertEqual(options.first { $0.kind == .driveToHere }?.swap, swap)
        XCTAssertEqual(swap.bannerText, millbrae.bannerText)
    }

    func testDoThisLegDifferentlyUsesTheEndsOfTheLegWithStopIds() throws {
        let itinerary = try Fixtures.plan("plan-walk-transit.json").itineraries[0]
        let bart = itinerary.legs[3]
        let swap = LegSwap.doLegDifferently(bart, by: .bicycle)
        XCTAssertEqual(swap.a, .init(name: "Daly City", lat: bart.from.lat, lon: bart.from.lon, stop: "1:901901"))
        XCTAssertEqual(swap.b, .init(name: "Millbrae (Caltrain Transfer Platform)", lat: bart.to.lat, lon: bart.to.lon, stop: "1:906403"))
        XCTAssertEqual(swap.mode, .bicycle)
    }

    func testMenuOffersWhatTheWebUIOffers() throws {
        let itinerary = try Fixtures.plan("plan-walk-transit.json").itineraries[0]
        func kinds(_ index: Int) -> [LegSwapOption.Kind] {
            LegSwap.options(forLegAt: index, of: itinerary, origin: Fixtures.sternGrove, destination: Fixtures.grantStreet).map(\.kind)
        }
        // First leg, a walk: not its own mode, and no "to here".
        XCTAssertEqual(kinds(0), [.bikeThis, .driveThis])
        // A bus leg in the middle: everything.
        XCTAssertEqual(kinds(1), [.bikeThis, .driveThis, .walkThis, .driveToHere, .bikeToHere])
        // A walk in the middle and the walk at the end.
        XCTAssertEqual(kinds(2), [.bikeThis, .driveThis, .driveToHere, .bikeToHere])
        XCTAssertEqual(kinds(6), [.bikeThis, .driveThis, .driveToHere, .bikeToHere])
        XCTAssertEqual(kinds(99), [])

        let bike = try Fixtures.plan("plan-bike-transit.json").itineraries[0]
        XCTAssertEqual(LegSwap.options(forLegAt: 0, of: bike, origin: Fixtures.sternGrove, destination: Fixtures.grantStreet).map(\.kind), [.driveThis, .walkThis])
        let car = try Fixtures.plan("plan-leg-swap-drive-to-millbrae.json").itineraries[0]
        XCTAssertEqual(LegSwap.options(forLegAt: 0, of: car, origin: Fixtures.sternGrove, destination: Fixtures.grantStreet).map(\.kind), [.bikeThis, .walkThis])
    }

    func testMenuTitlesAndBanner() throws {
        let itinerary = try Fixtures.plan("plan-walk-transit.json").itineraries[0]
        let options = LegSwap.options(forLegAt: 1, of: itinerary, origin: Fixtures.sternGrove, destination: Fixtures.grantStreet)
        XCTAssertEqual(options.map(\.title), ["Bike this part instead", "Drive this part instead", "Walk this part instead", "Drive to here", "Bike to here"])
        XCTAssertEqual(LegSwap.menuTitle, "Change this part")
        XCTAssertEqual(LegSwap.undoTitle, "Back to original")
        XCTAssertEqual(millbrae.bannerText, "Adjusted trip: drive from Stern Grove to Millbrae Caltrain Station Southbound.")
        XCTAssertEqual(options[0].swap.bannerText, "Adjusted trip: bike from 19th Ave & Sloat Blvd to Daly City BART Stop D4.")
        XCTAssertEqual(options[2].swap.bannerText, "Adjusted trip: walk from 19th Ave & Sloat Blvd to Daly City BART Stop D4.")
    }

    func testEndsOfTheTripUseTheNamesTheRiderSearchedFor() throws {
        let itinerary = try Fixtures.plan("plan-walk-transit.json").itineraries[0]
        let home = TripPlace(name: "Home", lat: 37.7362, lon: -122.4788)
        let work = TripPlace(name: "Work", lat: 37.553958, lon: -122.30001)
        let first = LegSwap.options(forLegAt: 0, of: itinerary, origin: home, destination: work)[0].swap
        XCTAssertEqual(first.a.name, "Home")
        XCTAssertEqual(first.b.name, "19th Ave & Sloat Blvd")
        let last = LegSwap.options(forLegAt: 6, of: itinerary, origin: home, destination: work)
        XCTAssertEqual(last[0].swap.b.name, "Work")
        XCTAssertNil(last[0].swap.b.stop)
        XCTAssertEqual(last.first { $0.kind == .bikeToHere }?.swap.a, .init(name: "Home", lat: 37.7362, lon: -122.4788))
    }
}
