import XCTest
@testable import BayTripKit

final class ModelTests: XCTestCase {
    func testAllPlanSamplesDecode() throws {
        let expected = ["plan-walk-transit.json": 2, "plan-bike-transit.json": 2, "plan-ebike-only.json": 1,
                        "plan-bikeshare.json": 2, "plan-without-muni.json": 2, "plan-leg-swap-drive-to-millbrae.json": 2]
        for (name, count) in expected {
            let plan = try Fixtures.plan(name)
            XCTAssertEqual(plan.itineraries.count, count, name)
            XCTAssertEqual(plan.routingErrors, [], name)
            for itinerary in plan.itineraries {
                XCTAssertFalse(itinerary.legs.isEmpty, name)
                XCTAssertEqual(itinerary.legs.first?.startTime, itinerary.startTime, name)
                XCTAssertEqual(itinerary.legs.last?.endTime, itinerary.endTime, name)
            }
        }
    }

    func testWalkTransitItinerary() throws {
        let itinerary = try Fixtures.plan("plan-walk-transit.json").itineraries[0]
        XCTAssertEqual(itinerary.startTime, 1_796_316_055_000)
        XCTAssertEqual(itinerary.duration, 5325)
        XCTAssertEqual(itinerary.walkDistance, 1712.78)
        XCTAssertEqual(itinerary.legs.map(\.mode), ["WALK", "BUS", "WALK", "SUBWAY", "WALK", "RAIL", "WALK"])
        XCTAssertEqual(itinerary.legs.map(\.isTransit), [false, true, false, true, false, true, false])

        let bus = itinerary.legs[1]
        XCTAssertEqual(bus.kind, .bus)
        XCTAssertEqual(bus.headsign, "Daly City BART")
        XCTAssertEqual(bus.from.name, "19th Ave & Sloat Blvd")
        XCTAssertEqual(bus.from.stop, StopReference(gtfsId: "1:13390", code: "13390", platformCode: nil))
        XCTAssertEqual(bus.to.stop?.gtfsId, "1:17925")
        XCTAssertEqual(bus.route?.shortName, "28")
        XCTAssertEqual(bus.route?.longName, "19TH AVENUE")
        XCTAssertEqual(bus.route?.color, "005B95")
        XCTAssertEqual(bus.route?.agency, Agency(gtfsId: "1:SF", name: "San Francisco Municipal Transportation Agency"))
        XCTAssertEqual(bus.trip?.tripHeadsign, "Daly City BART")
        XCTAssertNil(bus.trip?.bikesAllowed)
        XCTAssertNil(bus.rentedBike, "null on transit legs")
        XCTAssertEqual(bus.intermediateStops?.count, 2)
        XCTAssertEqual(bus.realTime, false)
        XCTAssertEqual(bus.distance, 4315.79)

        let walk = itinerary.legs[0]
        XCTAssertNil(walk.route)
        XCTAssertNil(walk.from.stop)
        XCTAssertEqual(walk.steps?.first?.relativeDirection, "DEPART")
        XCTAssertEqual(walk.steps?.first?.streetName, "steps")
        XCTAssertEqual(walk.legGeometry?.length, 80)
        XCTAssertEqual(walk.startDate, Date(timeIntervalSince1970: 1_796_316_055))
    }

    func testRouteWithoutColourAndPlatformCodes() throws {
        let plan = try Fixtures.plan("plan-without-muni.json")
        let samTrans = plan.itineraries[0].legs[1]
        XCTAssertEqual(samTrans.route?.shortName, "122")
        XCTAssertNil(samTrans.route?.color)
        XCTAssertNil(samTrans.route?.textColor)
        XCTAssertEqual(plan.itineraries[0].legs[3].from.stop?.platformCode, "1")
        let caltrain = plan.itineraries[0].legs[5]
        XCTAssertNil(caltrain.route?.longName)
    }

    func testBikeshareLegs() throws {
        let itinerary = try Fixtures.plan("plan-bikeshare.json").itineraries[0]
        XCTAssertEqual(itinerary.legs.map(\.mode), ["WALK", "BICYCLE", "WALK"])
        XCTAssertEqual(itinerary.legs.map(\.isRentedBike), [false, true, false])
        let dock = try XCTUnwrap(itinerary.legs[1].from.bikeRentalStation)
        XCTAssertEqual(dock.stationId, "b3c834af-571f-4fee-808b-ae2a7c018b5c")
        XCTAssertEqual(dock.name, "Rhode Island St at 17th St")
        XCTAssertEqual(dock.bikesAvailable, 9)
        XCTAssertEqual(dock.spacesAvailable, 9)
        XCTAssertEqual(dock.networks, ["lyft_bay"])
        XCTAssertEqual(itinerary.legs[1].to.bikeRentalStation?.stationId, "2207126171341300784")
    }

    func testLegSwapResponseHasACarLeg() throws {
        let itinerary = try Fixtures.plan("plan-leg-swap-drive-to-millbrae.json").itineraries[0]
        XCTAssertEqual(itinerary.legs.map(\.kind), [.car, .rail, .walk])
        XCTAssertEqual(itinerary.legs[0].to.name, "Millbrae Caltrain Station Southbound")
        XCTAssertEqual(itinerary.duration, 2710)
    }

    func testPlanWithoutItinerariesAndWithRoutingErrors() throws {
        let json = #"{"data":{"plan":{"routingErrors":[{"code":"NO_TRANSIT_CONNECTION","description":"No transit connection found"}],"itineraries":[]}}}"#
        let data = try TripPlannerClient.decode(PlanData.self, from: HTTPResponse(statusCode: 200, body: Data(json.utf8)))
        let plan = try XCTUnwrap(data.plan)
        XCTAssertTrue(plan.itineraries.isEmpty)
        XCTAssertEqual(plan.routingErrors.first?.code, "NO_TRANSIT_CONNECTION")
        XCTAssertTrue(plan.emptyResultMessage.contains("No transit connection"))
        XCTAssertTrue(Plan(itineraries: []).emptyResultMessage.hasPrefix("No trips found"))
    }

    func testUnknownModeDoesNotBreakDecoding() throws {
        let json = #"{"mode":"GONDOLA","startTime":1,"endTime":2,"from":{"lat":1,"lon":2},"to":{"lat":3,"lon":4}}"#
        let leg = try JSONDecoder().decode(Leg.self, from: Data(json.utf8))
        XCTAssertEqual(leg.kind, .other)
        XCTAssertFalse(leg.isTransit)
        XCTAssertEqual(leg.coordinates, [])
        XCTAssertEqual(LegPresentation(leg).modeLabel, "Gondola")
    }

    // MARK: Other queries

    func testBikeshareStations() throws {
        let data = try TripPlannerClient.decode(BikeRentalStationsData.self, from: try Fixtures.response("bikeshare-stations.json"))
        let stations = try XCTUnwrap(data.bikeRentalStations)
        XCTAssertEqual(stations.count, 3)
        XCTAssertEqual(stations[0].stationId, "ea3a94b3-f37e-4d32-afaf-e8bc1f89342f")
        XCTAssertEqual(stations[0].name, "Funston Ave at Irving St")
        XCTAssertEqual(stations[0].bikesAvailable, 4)
        XCTAssertEqual(stations[0].spacesAvailable, 22)
        XCTAssertEqual(stations[0].capacity, 27)
        XCTAssertEqual(stations[0].networks, ["lyft_bay"])
        XCTAssertEqual(stations[0].state, "Station on")
        XCTAssertEqual(stations[1].coordinate, Coordinate(lat: 37.78711, lon: -122.39485))
        XCTAssertEqual(try Fixtures.part("bikeshare-stations.json", "query"), Data("\"\(PlanQuery.bikeRentalStations)\"".utf8))
    }

    func testStopDepartures() throws {
        let data = try TripPlannerClient.decode(StopDeparturesData.self, from: try Fixtures.response("stop-departures.json"))
        let stop = try XCTUnwrap(data.stop)
        XCTAssertEqual(stop.gtfsId, "1:901901")
        XCTAssertEqual(stop.name, "Daly City")
        XCTAssertEqual(stop.stoptimesWithoutPatterns.count, 4)
        let first = stop.stoptimesWithoutPatterns[0]
        XCTAssertTrue(first.isLive)
        XCTAssertEqual(first.realtimeState, "UPDATED")
        XCTAssertEqual(first.departureDelay, 84)
        XCTAssertEqual(first.headsign, "San Francisco International Airport")
        XCTAssertEqual(first.trip?.route?.shortName, "Yellow-S")
        XCTAssertEqual(first.trip?.route?.mode, "SUBWAY")
        XCTAssertEqual(first.trip?.route?.agency?.name, "Bay Area Rapid Transit")
        // Seconds after midnight of the service day, 2026-12-02 in California.
        XCTAssertEqual(Formatting.clockTime(first.scheduledDate), "5:50 AM")
        XCTAssertEqual(Formatting.clockTime(first.departureDate), "5:51 AM")
        XCTAssertEqual(PlanRequestBuilder.dateAndTime(first.scheduledDate).date, "2026-12-02")
        XCTAssertEqual(Formatting.delay(Double(stop.stoptimesWithoutPatterns[1].departureDelay ?? 0)), "4 min late")
    }

    func testStopDeparturesQueryAsksForTheFieldsOfTheSample() throws {
        let sample = String(decoding: try Fixtures.part("stop-departures.json", "query"), as: UTF8.self)
        for field in ["stoptimesWithoutPatterns", "realtime", "realtimeState", "scheduledDeparture", "realtimeDeparture",
                      "departureDelay", "serviceDay", "headsign", "shortName", "longName", "mode", "agency"] {
            XCTAssertTrue(sample.contains(field))
            XCTAssertTrue(PlanQuery.stopDepartures.contains(field), field)
        }
    }

    func testAgencies() throws {
        let data = try TripPlannerClient.decode(AgenciesData.self, from: try Fixtures.response("agencies.json"))
        let agencies = try XCTUnwrap(data.agencies)
        XCTAssertEqual(agencies.count, 41)
        XCTAssertTrue(agencies.contains(Agency(gtfsId: "1:BA", name: "Bay Area Rapid Transit")))
        // Every operator that can be switched off exists in the feed.
        let ids = Set(agencies.compactMap(\.gtfsId))
        for filter in try Fixtures.operatorsFromEnv() {
            XCTAssertTrue(ids.contains(filter.id), filter.name)
        }
    }

    // MARK: Geocoder

    func testAutocompleteAddress() throws {
        let features = try GeocoderClient.decode(try Fixtures.response("geocode-autocomplete.json"))
        XCTAssertEqual(features.count, 2)
        let address = features[0]
        XCTAssertEqual(address.properties.layer, "address")
        XCTAssertEqual(address.properties.housenumber, "1825")
        XCTAssertEqual(address.properties.street, "South Grant Street")
        XCTAssertNil(features[1].properties.housenumber)
        XCTAssertEqual(address.name, "1825 South Grant Street")
        XCTAssertEqual(address.detail, "San Mateo, CA")
        XCTAssertEqual(address.id, "openstreetmap:address:way/98683082")
        XCTAssertFalse(address.isTransitStop)
        XCTAssertNil(address.gtfsId)
        let place = try XCTUnwrap(address.tripPlace)
        XCTAssertEqual(place.name, "1825 South Grant Street, San Mateo")
        XCTAssertEqual(place.coordinate.lat, address.geometry.coordinates[1])
        XCTAssertEqual(place.coordinate.lon, address.geometry.coordinates[0])
        XCTAssertTrue(BoundingBox.bayArea.contains(place.coordinate), "[lon, lat] read the right way round")
    }

    func testAutocompleteStation() throws {
        let features = try GeocoderClient.decode(try Fixtures.response("geocode-autocomplete-station.json"))
        XCTAssertEqual(features.map(\.name), ["Embarcadero BART", "Embarcadero", "Embarcadero Center West"])
        let station = features[0]
        XCTAssertTrue(station.isTransitStop)
        XCTAssertEqual(station.properties.source, "gtfs1")
        XCTAssertEqual(station.gtfsId, "1:mtc:embarcadero-bart")
        XCTAssertEqual(station.coordinate, Coordinate(lat: 37.79281, lon: -122.39685))
        XCTAssertEqual(station.tripPlace?.name, "Embarcadero BART")
        XCTAssertNil(features[1].gtfsId)
    }

    func testReverse() throws {
        let features = try GeocoderClient.decode(try Fixtures.response("geocode-reverse.json"))
        XCTAssertEqual(features.count, 1)
        XCTAssertEqual(features[0].name, "Ferry Building Bike Rentals")
        XCTAssertEqual(features[0].properties.distance, 0.008)
        XCTAssertNil(features[0].properties.locality)
        XCTAssertEqual(features[0].detail, "San Francisco, CA")
        XCTAssertEqual(features[0].tripPlace?.name, "Ferry Building Bike Rentals")
    }
}
