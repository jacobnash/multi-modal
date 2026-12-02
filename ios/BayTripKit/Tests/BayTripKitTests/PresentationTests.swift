import XCTest
@testable import BayTripKit

final class PresentationTests: XCTestCase {
    func testModeLabelsOfTheWebUI() {
        XCTAssertEqual(TransitMode.allCases.map(\.label), ["Bus", "Light rail & streetcar", "Train", "BART", "Ferry", "Cable car"])
        XCTAssertEqual(TransitMode.allCases.map(\.rawValue), ["BUS", "TRAM", "RAIL", "SUBWAY", "FERRY", "CABLE_CAR"])
    }

    func testLegLabelsSymbolsAndBadges() throws {
        let operators = try Fixtures.operatorsFromEnv()
        let legs = try Fixtures.plan("plan-walk-transit.json").itineraries[0].legs.map(LegPresentation.init)
        XCTAssertEqual(legs.map(\.modeLabel), ["Walk", "Bus", "Walk", "BART", "Walk", "Train", "Walk"])
        XCTAssertEqual(legs.map(\.symbolName), ["figure.walk", "bus.fill", "figure.walk", "tram.fill.tunnel", "figure.walk", "train.side.front.car", "figure.walk"])
        XCTAssertEqual(legs.map(\.badgeText), ["Walk", "28", "Walk", "Red-S", "Walk", "Local Weekday", "Walk"])
        XCTAssertEqual(legs.map { $0.operatorName(operators: operators) }, [nil, "Muni", nil, "BART", nil, "Caltrain", nil])
        XCTAssertEqual(legs[1].operatorName(operators: []), "San Francisco Municipal Transportation Agency")
        XCTAssertNil(legs[0].routeName)

        XCTAssertEqual(legs[0].title(), "Walk to 19th Ave & Sloat Blvd")
        XCTAssertEqual(legs[1].title(), "28 to Daly City BART")
        XCTAssertEqual(legs[3].title(), "Red-S to SFO Airport / Millbrae")
        XCTAssertEqual(legs[6].title(destinationName: "Home"), "Walk to Home")
        XCTAssertEqual(legs[0].subtitle(operators: operators, units: .imperial), "0.3 mi · 9 min")
        XCTAssertEqual(legs[0].subtitle(operators: operators, units: .metric), "450 m · 9 min")
        XCTAssertEqual(legs[1].subtitle(operators: operators, units: .imperial), "Bus · Muni · 3 stops · 11 min")
        XCTAssertEqual(legs[3].subtitle(operators: operators, units: .imperial), "BART · 3 stops · 21 min", "operator not repeated when it is the mode's name")
    }

    func testTramCableCarFerryAndStreetModes() throws {
        let tram = LegPresentation(try Fixtures.plan("plan-bikeshare.json").itineraries[1].legs[3])
        XCTAssertEqual(tram.modeLabel, "Light rail & streetcar")
        XCTAssertEqual(tram.symbolName, "tram.fill")
        XCTAssertEqual(tram.title(), "N to Caltrain/Ballpark")

        func leg(_ mode: String) throws -> LegPresentation {
            let json = #"{"mode":"\#(mode)","startTime":0,"endTime":600000,"transitLeg":true,"from":{"lat":1,"lon":2},"to":{"lat":3,"lon":4}}"#
            return LegPresentation(try JSONDecoder().decode(Leg.self, from: Data(json.utf8)))
        }
        XCTAssertEqual(try leg("CABLE_CAR").modeLabel, "Cable car")
        XCTAssertEqual(try leg("CABLE_CAR").symbolName, "cablecar.fill")
        XCTAssertEqual(try leg("CABLE_CAR").badgeText, "Cable car", "a line without a name shows its mode")
        XCTAssertEqual(try leg("FERRY").modeLabel, "Ferry")
        XCTAssertEqual(try leg("FERRY").symbolName, "ferry.fill")
        XCTAssertEqual(try leg("FERRY").durationSeconds, 600)

        let car = LegPresentation(try Fixtures.plan("plan-leg-swap-drive-to-millbrae.json").itineraries[0].legs[0])
        XCTAssertEqual(car.modeLabel, "Drive")
        XCTAssertEqual(car.symbolName, "car.fill")
        XCTAssertEqual(car.title(), "Drive to Millbrae Caltrain Station Southbound")
        XCTAssertEqual(car.subtitle(operators: [], units: .imperial), "13.6 mi · 22 min")
    }

    func testBayWheelsAndOwnBike() throws {
        let rented = LegPresentation(try Fixtures.plan("plan-bikeshare.json").itineraries[0].legs[1])
        XCTAssertEqual(rented.modeLabel, "Bay Wheels")
        XCTAssertEqual(rented.symbolName, "bicycle")
        XCTAssertEqual(rented.title(destinationName: PlacePresentation.name(rented.leg.to)), "Ride Bay Wheels to Ferry Plaza")
        // Live counts: the text follows whatever the capture had.
        let dock = try XCTUnwrap(rented.leg.from.bikeRentalStation)
        let bikes = try XCTUnwrap(dock.bikesAvailable), spaces = try XCTUnwrap(dock.spacesAvailable)
        XCTAssertEqual(PlacePresentation.detail(rented.leg.from),
                       "\(bikes) bike\(bikes == 1 ? "" : "s") · \(spaces) free dock\(spaces == 1 ? "" : "s")")
        XCTAssertNotNil(PlacePresentation.detail(rented.leg.to))
        XCTAssertEqual(PlacePresentation.name(rented.leg.from), "Rhode Island St at 17th St")

        let own = LegPresentation(try Fixtures.plan("plan-ebike-only.json").itineraries[0].legs[0])
        XCTAssertEqual(own.modeLabel, "Bike")
        XCTAssertEqual(own.title(), "Bike to 1825 South Grant Street, San Mateo")
        XCTAssertNotEqual(own.color, rented.color)
    }

    func testPlaceDetails() throws {
        let legs = try Fixtures.plan("plan-without-muni.json").itineraries[0].legs
        XCTAssertNil(PlacePresentation.detail(legs[0].from))
        XCTAssertEqual(PlacePresentation.detail(legs[3].from), "Platform 1")
        let bus = try Fixtures.plan("plan-walk-transit.json").itineraries[0].legs[1]
        XCTAssertEqual(PlacePresentation.detail(bus.from), "Stop 13390")
    }

    func testRouteColours() throws {
        XCTAssertEqual(RGBColor(hex: "FF0000"), RGBColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(RGBColor(hex: "#dcddde"), RGBColor(red: 220.0 / 255, green: 221.0 / 255, blue: 222.0 / 255))
        XCTAssertNil(RGBColor(hex: nil))
        XCTAssertNil(RGBColor(hex: ""))
        XCTAssertNil(RGBColor(hex: "FFF"))
        XCTAssertNil(RGBColor(hex: "GGGGGG"))
        XCTAssertNil(RGBColor(hex: "+12345"))

        let legs = try Fixtures.plan("plan-bike-transit.json").itineraries[1].legs.map(LegPresentation.init)
        XCTAssertEqual(legs[1].color, RGBColor(hex: "005B95"))
        XCTAssertEqual(legs[1].textColor, .white)
        // BART's yellow line has black text in the feed.
        XCTAssertEqual(legs[3].color, RGBColor(hex: "FFFF33"))
        XCTAssertEqual(legs[3].textColor, .black)
        XCTAssertEqual(legs[5].textColor, .black)

        // SamTrans has no colours in the feed: a colour per mode with readable text.
        let samTrans = LegPresentation(try Fixtures.plan("plan-without-muni.json").itineraries[0].legs[1])
        XCTAssertEqual(samTrans.color, RGBColor(red: 0.0, green: 0.36, blue: 0.58))
        XCTAssertEqual(samTrans.textColor, .white)
    }

    func testLiveDelay() throws {
        let scheduled = LegPresentation(try Fixtures.plan("plan-walk-transit.json").itineraries[0].legs[1])
        XCTAssertNil(scheduled.liveDepartureStatus)
        XCTAssertFalse(scheduled.isDelayed)

        func leg(delay: Int, realTime: Bool) throws -> LegPresentation {
            let json = #"{"mode":"SUBWAY","startTime":0,"endTime":600000,"realTime":\#(realTime),"departureDelay":\#(delay),"transitLeg":true,"from":{"lat":1,"lon":2},"to":{"lat":3,"lon":4}}"#
            return LegPresentation(try JSONDecoder().decode(Leg.self, from: Data(json.utf8)))
        }
        XCTAssertEqual(try leg(delay: 229, realTime: true).liveDepartureStatus, "4 min late")
        XCTAssertTrue(try leg(delay: 229, realTime: true).isDelayed)
        XCTAssertEqual(try leg(delay: 0, realTime: true).liveDepartureStatus, "on time")
        XCTAssertFalse(try leg(delay: 0, realTime: true).isDelayed)
        XCTAssertNil(try leg(delay: 229, realTime: false).liveDepartureStatus)
    }

    func testItinerarySummary() throws {
        let itinerary = ItineraryPresentation(try Fixtures.plan("plan-walk-transit.json").itineraries[0])
        XCTAssertEqual(itinerary.timeRange, "8:40 AM – 10:09 AM")
        XCTAssertEqual(itinerary.duration, "1 h 29 min")
        XCTAssertEqual(itinerary.transferCount, 2)
        XCTAssertFalse(itinerary.hasLiveData)
        XCTAssertEqual(itinerary.distance(by: .walk), 444.75 + 115.57 + 75.83 + 1076.63, accuracy: 0.001)
        XCTAssertEqual(itinerary.summary(units: .imperial), "Walk 1.1 mi · 2 transfers")
        XCTAssertEqual(itinerary.summary(units: .metric), "Walk 1.7 km · 2 transfers")
        XCTAssertEqual(itinerary.firstDeparture, "Leaves 19th Ave & Sloat Blvd at 8:49 AM")
        XCTAssertEqual(itinerary.stripLegs.count, 7)
        let box = try XCTUnwrap(itinerary.boundingBox)
        XCTAssertTrue(box.contains(Fixtures.sternGrove.coordinate) && box.contains(Fixtures.grantStreet.coordinate))

        let ebike = ItineraryPresentation(try Fixtures.plan("plan-ebike-only.json").itineraries[0])
        XCTAssertEqual(ebike.summary(units: .imperial), "Bike 19.4 mi")
        XCTAssertNil(ebike.firstDeparture)
        XCTAssertEqual(ebike.stripLegs.count, 1)

        let drive = ItineraryPresentation(try Fixtures.plan("plan-leg-swap-drive-to-millbrae.json").itineraries[0])
        XCTAssertEqual(drive.summary(units: .imperial), "Walk 0.7 mi · Drive 13.6 mi")
    }

    func testStripLeavesOutVeryShortWalks() throws {
        // The second Bay Wheels alternative starts with a 49 second walk to the bus stop.
        let itinerary = try Fixtures.plan("plan-bikeshare.json").itineraries[1]
        XCTAssertEqual(itinerary.legs.count, 5)
        XCTAssertEqual(ItineraryPresentation(itinerary).stripLegs.map(\.mode), ["BUS", "WALK", "TRAM", "WALK"])
    }

    func testBikeshareDocksOnlyWhenZoomedIn() throws {
        let data = try TripPlannerClient.decode(BikeRentalStationsData.self, from: try Fixtures.response("bikeshare-stations.json"))
        let stations = try XCTUnwrap(data.bikeRentalStations)
        let folsom = Coordinate(lat: 37.78711, lon: -122.39485)

        let street = BoundingBox(center: folsom, latitudeDelta: 0.01, longitudeDelta: 0.01)
        XCTAssertEqual(BikeshareMapLayer.stations(stations, in: street).map(\.name), ["Folsom St at 1st St"])
        XCTAssertEqual(BikeshareMapLayer.stations(stations, in: street, networks: ["other"]), [])

        let city = BoundingBox(center: folsom, latitudeDelta: 0.2, longitudeDelta: 0.2)
        XCTAssertEqual(BikeshareMapLayer.stations(stations, in: city), [], "zoomed out")
        XCTAssertTrue(BikeshareMapLayer.isVisible(latitudeDelta: 0.02))
        XCTAssertFalse(BikeshareMapLayer.isVisible(latitudeDelta: 0.05))
    }
}
