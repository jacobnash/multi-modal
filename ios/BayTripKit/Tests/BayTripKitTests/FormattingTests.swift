import XCTest
@testable import BayTripKit

final class FormattingTests: XCTestCase {
    func testImperialDistance() {
        // Feet rounded to tens below 100 ft
        XCTAssertEqual(Formatting.imperialDistance(0), "0 ft")
        XCTAssertEqual(Formatting.imperialDistance(5.42), "20 ft")       // 17.8 ft
        XCTAssertEqual(Formatting.imperialDistance(20), "70 ft")         // 65.6 ft
        XCTAssertEqual(Formatting.imperialDistance(29), "100 ft")        // 95.1 ft
        // ... to 50 below 1000 ft
        XCTAssertEqual(Formatting.imperialDistance(49.02), "150 ft")     // 160.8 ft
        XCTAssertEqual(Formatting.imperialDistance(75.83), "250 ft")     // 248.8 ft
        XCTAssertEqual(Formatting.imperialDistance(115.57), "400 ft")    // 379.2 ft
        XCTAssertEqual(Formatting.imperialDistance(162.12), "550 ft")    // 531.9 ft
        XCTAssertEqual(Formatting.imperialDistance(300), "1000 ft")      // 984.3 ft, as in the web UI
        // ... then miles with one decimal
        XCTAssertEqual(Formatting.imperialDistance(305), "0.2 mi")       // 1000.7 ft
        XCTAssertEqual(Formatting.imperialDistance(444.75), "0.3 mi")
        XCTAssertEqual(Formatting.imperialDistance(1609.344), "1.0 mi")
        XCTAssertEqual(Formatting.imperialDistance(4315.79), "2.7 mi")
        XCTAssertEqual(Formatting.imperialDistance(31141.42), "19.4 mi")     // 19.3504 mi, 193.504 tenths
        XCTAssertEqual(Formatting.imperialDistance(160_000), "99.4 mi")
        XCTAssertEqual(Formatting.imperialDistance(170_000), "106 mi")
        XCTAssertEqual(Formatting.imperialDistance(-5), "0 ft")
    }

    func testMetricDistance() {
        XCTAssertEqual(Formatting.metricDistance(5.42), "10 m")
        XCTAssertEqual(Formatting.metricDistance(75.83), "80 m")
        XCTAssertEqual(Formatting.metricDistance(115.57), "100 m")
        XCTAssertEqual(Formatting.metricDistance(444.75), "450 m")
        XCTAssertEqual(Formatting.metricDistance(974), "950 m")
        XCTAssertEqual(Formatting.metricDistance(980), "1.0 km")
        XCTAssertEqual(Formatting.metricDistance(1712.78), "1.7 km")
        XCTAssertEqual(Formatting.metricDistance(9940), "9.9 km")
        XCTAssertEqual(Formatting.metricDistance(31141.42), "31 km")
        XCTAssertEqual(Formatting.metricDistance(123_456), "120 km")
    }

    func testDistanceFollowsTheUnitsSetting() {
        XCTAssertEqual(Formatting.distance(1076.63, units: .imperial), "0.7 mi")
        XCTAssertEqual(Formatting.distance(1076.63, units: .metric), "1.1 km")
    }

    func testSpeed() {
        XCTAssertEqual(Formatting.speed(5.55, units: .imperial), "12.4 mph")
        XCTAssertEqual(Formatting.speed(6.94, units: .imperial), "15.5 mph")
        XCTAssertEqual(Formatting.speed(1.33, units: .imperial), "3.0 mph")
        XCTAssertEqual(Formatting.speed(5.55, units: .metric), "20.0 km/h")
        XCTAssertEqual(Formatting.speed(6.94, units: .metric), "25.0 km/h")
        XCTAssertEqual(Formatting.speed(0.69, units: .metric), "2.5 km/h")
    }

    func testDuration() {
        XCTAssertEqual(Formatting.duration(0), "< 1 min")
        XCTAssertEqual(Formatting.duration(49), "< 1 min")
        XCTAssertEqual(Formatting.duration(60), "1 min")
        XCTAssertEqual(Formatting.duration(521), "9 min")
        XCTAssertEqual(Formatting.duration(2003), "33 min")
        XCTAssertEqual(Formatting.duration(3570), "1 h")
        XCTAssertEqual(Formatting.duration(3600), "1 h")
        XCTAssertEqual(Formatting.duration(5325), "1 h 29 min")
        XCTAssertEqual(Formatting.duration(6891), "1 h 55 min")
        XCTAssertEqual(Formatting.duration(7274), "2 h 1 min")
    }

    func testDelay() {
        XCTAssertEqual(Formatting.delay(0), "on time")
        XCTAssertEqual(Formatting.delay(20), "on time")
        XCTAssertEqual(Formatting.delay(84), "1 min late")
        XCTAssertEqual(Formatting.delay(229), "4 min late")
        XCTAssertEqual(Formatting.delay(-120), "2 min early")
    }

    func testClockTimeIsCaliforniaTime() {
        XCTAssertEqual(Formatting.clockTime(Fixtures.sampleTime), "8:30 AM")
        XCTAssertEqual(Formatting.clockTime(epochMilliseconds: 1_796_316_055_000), "8:40 AM")
        XCTAssertEqual(Formatting.clockTime(epochMilliseconds: 1_796_321_380_000), "10:09 AM")
        XCTAssertEqual(Formatting.clockTime(Fixtures.sampleTime.addingTimeInterval(3.5 * 3600)), "12:00 PM")
        XCTAssertEqual(Formatting.clockTime(Fixtures.sampleTime.addingTimeInterval(8.5 * 3600 + 5 * 60)), "5:05 PM")
        XCTAssertEqual(Formatting.clockTime(Fixtures.sampleTime.addingTimeInterval(15.5 * 3600)), "12:00 AM")
        XCTAssertEqual(Formatting.timeRange(from: Fixtures.sampleTime, to: Fixtures.sampleTime.addingTimeInterval(6891)), "8:30 AM – 10:24 AM")
    }
}

final class PolylineTests: XCTestCase {
    func testGoogleReferenceExample() {
        // From Google's description of the format.
        let decoded = Polyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        XCTAssertEqual(decoded, [Coordinate(lat: 38.5, lon: -120.2), Coordinate(lat: 40.7, lon: -120.95), Coordinate(lat: 43.252, lon: -126.453)])
        XCTAssertEqual(Polyline.encode(decoded), "_p~iF~ps|U_ulLnnqC_mqNvxq`@")
    }

    func testEmptyAndPrecision() {
        XCTAssertEqual(Polyline.decode(""), [])
        XCTAssertEqual(Polyline.decode("_p~iF~ps|U", precision: 6), [Coordinate(lat: 3.85, lon: -12.02)])
    }

    func testRoundTrip() {
        let points = [Coordinate(lat: 37.7362, lon: -122.4788), Coordinate(lat: 37.73456, lon: -122.4752),
                      Coordinate(lat: 37.73456, lon: -122.4752), Coordinate(lat: -33.86785, lon: 151.20732), Coordinate(lat: 0, lon: 0)]
        XCTAssertEqual(Polyline.decode(Polyline.encode(points)), points)
    }

    func testSampleGeometryStartsAtTheOrigin() throws {
        // Geometries in the samples are cut off ("...(truncated)"); the points before the cut still decode.
        let leg = try Fixtures.plan("plan-walk-transit.json").itineraries[0].legs[0]
        XCTAssertTrue(try XCTUnwrap(leg.legGeometry?.points).hasSuffix("...(truncated)"))
        let points = leg.coordinates
        XCTAssertGreaterThan(points.count, 20)
        XCTAssertLessThan(points.count, 80)
        let first = try XCTUnwrap(points.first)
        XCTAssertLessThan(first.distance(to: Fixtures.sternGrove.coordinate), 30)
        for point in points {
            XCTAssertLessThan(point.distance(to: Fixtures.sternGrove.coordinate), 500, "a short walk stays near its start")
        }
    }

    func testEveryLegOfEverySampleDecodesToPointsInTheBayArea() throws {
        for name in ["plan-walk-transit.json", "plan-bike-transit.json", "plan-ebike-only.json", "plan-bikeshare.json",
                     "plan-without-muni.json", "plan-leg-swap-drive-to-millbrae.json"] {
            for itinerary in try Fixtures.plan(name).itineraries {
                for leg in itinerary.legs {
                    XCTAssertFalse(leg.coordinates.isEmpty, name)
                    XCTAssertTrue(leg.coordinates.allSatisfy(BoundingBox.bayArea.contains), name)
                    XCTAssertLessThan(try XCTUnwrap(leg.coordinates.first).distance(to: leg.from.coordinate), 400, "\(name) \(leg.mode)")
                }
            }
        }
    }

    func testGarbageDoesNotCrash() {
        XCTAssertEqual(Polyline.decode("   "), [])
        XCTAssertEqual(Polyline.decode("_p~iF"), [], "half a point")
        XCTAssertEqual(Polyline.decode("_p~iF~ps|U_ulL").count, 1)
        XCTAssertEqual(Polyline.decode(String(repeating: "~", count: 200)), [])
    }

    func testBoundingBox() throws {
        let box = try XCTUnwrap(BoundingBox(enclosing: [Coordinate(lat: 37.7, lon: -122.5), Coordinate(lat: 37.5, lon: -122.3)]))
        XCTAssertEqual(box, BoundingBox(minLat: 37.5, maxLat: 37.7, minLon: -122.5, maxLon: -122.3))
        XCTAssertEqual(box.center.lat, 37.6, accuracy: 1e-9)
        XCTAssertEqual(box.padded(by: 0.5).latitudeDelta, 0.4, accuracy: 1e-9)
        XCTAssertNil(BoundingBox(enclosing: []))
        let point = try XCTUnwrap(BoundingBox(enclosing: [Coordinate(lat: 37.7, lon: -122.5)]))
        XCTAssertEqual(point.padded().latitudeDelta, 0.004, accuracy: 1e-9)
        XCTAssertEqual(Coordinate(lat: 37.7, lon: -122.4).distance(to: Coordinate(lat: 37.71, lon: -122.4)), 1112, accuracy: 1)
    }
}
