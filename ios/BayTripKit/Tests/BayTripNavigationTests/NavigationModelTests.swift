import BayTripFixtures
import BayTripGuidance
import BayTripKit
import XCTest
@testable import BayTripNavigation

@MainActor
private final class RecordingSpeaker: SpeechOutput {
    var spoken: [String] = []
    var stops = 0
    func speak(_ text: String) { spoken.append(text) }
    func stop() { stops += 1 }
}

@MainActor
final class NavigationModelTests: XCTestCase {
    private var time = SyntheticTrip.start

    /// A detour for the bike leg that starts 150 m south of the planned street and rejoins the trip's bike leg end.
    private func detour(from position: Coordinate) throws -> Itinerary {
        let trip = SyntheticTrip.itinerary
        let data = try JSONSerialization.data(withJSONObject: [
            "mode": "BICYCLE", "startTime": trip.startTime, "endTime": trip.startTime + 300_000, "transitLeg": false,
            "from": ["lat": position.lat, "lon": position.lon, "name": "Current location"],
            "to": ["lat": trip.legs[0].to.lat, "lon": trip.legs[0].to.lon, "name": "Ferry Terminal"],
            "legGeometry": ["points": Polyline.encode(SyntheticTrip.path([(300, -150), (600, -150), (600, 400)]))],
            "steps": [
                ["distance": 300, "relativeDirection": "DEPART", "absoluteDirection": "EAST", "streetName": "Mission Street",
                 "lat": SyntheticTrip.point(east: 300, north: -150).lat, "lon": SyntheticTrip.point(east: 300, north: -150).lon],
                ["distance": 550, "relativeDirection": "LEFT", "absoluteDirection": "NORTH", "streetName": "Steuart Street",
                 "lat": SyntheticTrip.point(east: 600, north: -150).lat, "lon": SyntheticTrip.point(east: 600, north: -150).lon],
            ],
        ] as [String: Any])
        let leg = try JSONDecoder().decode(Leg.self, from: data)
        return Itinerary(startTime: trip.startTime, endTime: trip.endTime + 60_000, duration: trip.duration + 60, legs: [leg] + trip.legs.dropFirst())
    }

    private func ride(_ model: NavigationModel, _ corners: [(Double, Double)], speed: Double = 5, accuracy: Double? = 8) async {
        for position in SyntheticTrip.path(corners, spacing: speed) {
            await model.handle(NavigationFix(coordinate: position, time: time, speed: speed, course: 90, accuracy: accuracy))
            time += 1
        }
    }

    func testFollowsTheTripAndSpeaksEveryPromptOnce() async {
        let speaker = RecordingSpeaker()
        let model = NavigationModel(itinerary: SyntheticTrip.itinerary, destinationName: "the office", speaker: speaker)
        XCTAssertEqual(model.headline, "Finding your position…")
        XCTAssertEqual(model.symbolName, "location.magnifyingglass")
        XCTAssertEqual(model.arrivalText, "Arrive 9:18 AM")

        // Nothing happens before navigation is started.
        await model.handle(NavigationFix(coordinate: SyntheticTrip.origin, time: time))
        XCTAssertNil(model.status)
        model.start()
        XCTAssertTrue(model.isActive)

        await ride(model, [(0, 0), (420, 0)])
        XCTAssertEqual(model.headline, "Turn left onto The Embarcadero")
        XCTAssertEqual(model.detail, "600 ft")
        XCTAssertEqual(model.side, .left)
        XCTAssertEqual(model.symbolName, "arrow.turn.up.left")
        XCTAssertEqual(model.course, 90)
        XCTAssertEqual(speaker.spoken, ["Head east on Market Street", "In 650 feet, turn left onto The Embarcadero"])
        XCTAssertEqual(model.lastPrompt?.kind, .approach)

        await ride(model, [(425, 0), (600, 0), (600, 400)])
        XCTAssertEqual(model.headline, "Board the LF ferry to Larkspur")
        XCTAssertEqual(model.symbolName, "ferry.fill")
        XCTAssertEqual(model.currentLeg?.mode, "FERRY")

        await ride(model, SyntheticTrip.ferryCorners, speed: 10)
        await ride(model, SyntheticTrip.busCorners, speed: 8)
        await ride(model, SyntheticTrip.walkCorners, speed: 1.4)
        XCTAssertTrue(model.hasArrived)
        XCTAssertFalse(model.isActive)
        XCTAssertEqual(model.headline, "You have arrived at the office")
        XCTAssertEqual(model.symbolName, "flag.checkered")
        // The made-up bus runs ahead of its timetable, so a new arrival time may be said as well.
        let directions = speaker.spoken.filter { !$0.hasPrefix("Now arriving at") }
        XCTAssertEqual(directions.count, 10)
        XCTAssertEqual(directions.last, "You have arrived at the office")
        XCTAssertEqual(directions[4], "Get off at the next stop: North Landing")
        XCTAssertEqual(Set(directions).count, 10, "nothing is said twice")
        XCTAssertLessThanOrEqual(speaker.spoken.count - directions.count, 2)
        XCTAssertEqual(model.rerouteCount, 0)
    }

    func testMuteSilencesAndStopsSpeech() async {
        let speaker = RecordingSpeaker()
        var seen: [GuidancePrompt.Kind] = []
        let model = NavigationModel(itinerary: SyntheticTrip.itinerary, speaker: speaker)
        model.onPrompt = { seen.append($0.kind) }
        model.start()
        model.isMuted = true
        XCTAssertEqual(speaker.stops, 1, "muting cuts off what is being said")
        await ride(model, [(0, 0), (420, 0)])
        XCTAssertEqual(speaker.spoken, [])
        XCTAssertEqual(seen, [.now, .approach], "a watch still gets the prompts")
        XCTAssertEqual(model.headline, "Turn left onto The Embarcadero")

        model.isMuted = false
        await ride(model, [(425, 0), (600, 0)])
        XCTAssertEqual(speaker.spoken, ["Turn left onto The Embarcadero"])
    }

    func testLeavingTheRouteGetsANewRouteOnce() async throws {
        let speaker = RecordingSpeaker()
        var requests: [Coordinate] = []
        let model = NavigationModel(itinerary: SyntheticTrip.itinerary, speaker: speaker) { position, _ in
            requests.append(position)
            return try self.detour(from: position)
        }
        model.start()
        await ride(model, [(0, 0), (200, 0)])
        // Turns south off Market Street and keeps going.
        await ride(model, [(200, 0), (200, -150), (300, -150)])

        XCTAssertEqual(requests.count, 1, "one request, not one per reading")
        XCTAssertEqual(model.rerouteCount, 1)
        XCTAssertFalse(model.isRerouting)
        XCTAssertNil(model.rerouteMessage)
        // Not asked at the first reading off the route, only after staying off it for a while.
        XCTAssertLessThan(try XCTUnwrap(requests.first).distance(to: SyntheticTrip.point(east: 200, north: -90)), 20)
        XCTAssertTrue(speaker.spoken.contains("Rerouting."))
        XCTAssertFalse(speaker.spoken.contains("You are off the route."))
        XCTAssertEqual(model.itinerary.legs.count, 4, "the rest of the trip is kept")
        XCTAssertNotNil(model.estimate, "the arrival for the new route is there at once, without falling back to the plan's time")

        // Follows the new route: its own turn, then the ferry as before.
        await ride(model, [(305, -150), (600, -150), (600, 400)])
        XCTAssertTrue(speaker.spoken.contains("Turn left onto Steuart Street"))
        XCTAssertEqual(model.headline, "Board the LF ferry to Larkspur")
        XCTAssertEqual(requests.count, 1)
    }

    func testAGPSBlipOrAnUncertainReadingDoesNotReroute() async {
        var requests = 0
        let model = NavigationModel(itinerary: SyntheticTrip.itinerary) { _, _ in
            requests += 1
            return nil
        }
        model.start()
        await ride(model, [(0, 0), (150, 0)])
        // Two readings 150 m off, then back on the street.
        for east in [155.0, 160.0] {
            await model.handle(NavigationFix(coordinate: SyntheticTrip.point(east: east, north: -150), time: time, accuracy: 10))
            time += 1
        }
        await ride(model, [(165, 0), (300, 0)])
        XCTAssertEqual(requests, 0)

        // A long stretch of readings with a huge uncertainty (a tunnel, tall buildings).
        await ride(model, [(300, -120), (400, -120)], accuracy: 200)
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(model.status?.isOffRoute, true, "shown as off the route, but no request is made")
    }

    func testFailedRerouteIsNotRepeatedInAStorm() async {
        struct Offline: Error {}
        let speaker = RecordingSpeaker()
        var requests: [Date] = []
        let model = NavigationModel(itinerary: SyntheticTrip.itinerary, speaker: speaker) { _, time in
            requests.append(time)
            throw Offline()
        }
        model.start()
        await ride(model, [(0, 0), (100, 0)])
        // 100 seconds off the route.
        await ride(model, [(100, -150), (600, -150)])
        XCTAssertEqual(model.rerouteMessage, "Could not get a new route. Head back to the route shown.")
        XCTAssertEqual(model.rerouteCount, 0)
        XCTAssertGreaterThanOrEqual(requests.count, 2, "it tries again")
        XCTAssertLessThanOrEqual(requests.count, 4, "but not at every reading")
        for (earlier, later) in zip(requests, requests.dropFirst()) {
            XCTAssertGreaterThanOrEqual(later.timeIntervalSince(earlier), 30)
        }
        XCTAssertTrue(model.isActive, "the original route stays")
        XCTAssertEqual(model.itinerary, SyntheticTrip.itinerary)
    }

    func testWithoutReroutingTheRiderIsToldOnce() async {
        let speaker = RecordingSpeaker()
        let model = NavigationModel(itinerary: SyntheticTrip.itinerary, speaker: speaker)
        model.start()
        await ride(model, [(0, 0), (100, 0)])
        await ride(model, [(100, -150), (300, -150)])
        XCTAssertEqual(speaker.spoken.filter { $0 == "You are off the route." }.count, 1)
        XCTAssertEqual(model.symbolName, "exclamationmark.triangle.fill")
        XCTAssertEqual(model.detail, "500 ft from the route")
    }

    func testStopEndsEverything() async {
        let speaker = RecordingSpeaker()
        let model = NavigationModel(itinerary: SyntheticTrip.itinerary, speaker: speaker) { _, _ in nil }
        model.start()
        await ride(model, [(0, 0), (100, 0)])
        model.stop()
        XCTAssertFalse(model.isActive)
        XCTAssertEqual(speaker.stops, 1)
        let before = speaker.spoken
        await ride(model, [(100, 0), (600, 0)])
        XCTAssertEqual(speaker.spoken, before, "positions after the end are ignored")

        model.locationMessage = "Location access is switched off."
        XCTAssertEqual(NavigationModel(itinerary: SyntheticTrip.itinerary).headline, "Finding your position…")
    }

    func testArrivalIsShownLiveAndSpokenOnlyWhenItMoves() async throws {
        // A bike-only trip planned at 3.3 m/s: 3000 m in 900 s.
        let trip = SyntheticTrip.itinerary
        let data = try JSONSerialization.data(withJSONObject: [
            "mode": "BICYCLE", "startTime": trip.startTime, "endTime": trip.startTime + 900_000, "duration": 900, "distance": 3000,
            "transitLeg": false,
            "from": ["lat": SyntheticTrip.origin.lat, "lon": SyntheticTrip.origin.lon, "name": "Home"],
            "to": ["lat": SyntheticTrip.point(east: 3000, north: 0).lat, "lon": SyntheticTrip.point(east: 3000, north: 0).lon, "name": "Central Park"],
            "legGeometry": ["points": Polyline.encode(SyntheticTrip.path([(0, 0), (3000, 0)]))],
        ] as [String: Any])
        let itinerary = Itinerary(startTime: trip.startTime, endTime: trip.startTime + 900_000, duration: 900,
                                  legs: [try JSONDecoder().decode(Leg.self, from: data)])
        let speaker = RecordingSpeaker()
        let model = NavigationModel(itinerary: itinerary, speaker: speaker)
        XCTAssertEqual(model.arrivalText, "Arrive 8:45 AM", "the plan, before any position")
        model.start()

        // The rider does 7.4 m/s. The estimate moves earlier as their pace becomes known.
        await ride(model, [(0, 0), (2200, 0)], speed: 7.4)
        let estimate = try XCTUnwrap(model.estimate)
        XCTAssertNil(estimate.connection)
        XCTAssertLessThan(estimate.arrival.timeIntervalSince(SyntheticTrip.start), 500, "about 6.8 minutes at this pace, not 15")
        XCTAssertGreaterThan(estimate.arrival.timeIntervalSince(SyntheticTrip.start), 380)
        XCTAssertTrue(model.arrivalText.hasPrefix("Arrive 8:3"), model.arrivalText)
        XCTAssertFalse(model.isConnectionAtRisk)

        let arrivals = speaker.spoken.filter { $0.hasPrefix("Now arriving at") }
        XCTAssertGreaterThanOrEqual(arrivals.count, 1, "the change of several minutes is said")
        XCTAssertLessThanOrEqual(arrivals.count, 2, "but not every time the estimate moves a little")
    }

    func testMissedConnectionIsSaidOnceAndANewRouteCanBeAskedFor() async throws {
        let speaker = RecordingSpeaker()
        var requests = 0
        let model = NavigationModel(itinerary: SyntheticTrip.itinerary, speaker: speaker) { _, _ in
            requests += 1
            return SyntheticTrip.itinerary
        }
        model.start()
        await ride(model, [(0, 0), (400, 0)], speed: 10.0 / 3)
        XCTAssertFalse(model.isConnectionAtRisk)
        XCTAssertTrue(model.arrivalText.contains("min to spare"), model.arrivalText)

        // Seven minutes fixing a flat: the ferry can no longer be reached.
        for _ in 0..<420 {
            await model.handle(NavigationFix(coordinate: SyntheticTrip.point(east: 400, north: 0), time: time, speed: 0, accuracy: 8))
            time += 1
        }
        XCTAssertTrue(model.isConnectionAtRisk)
        XCTAssertEqual(model.arrivalText, "You'll miss the 8:40 AM LF ferry")
        XCTAssertEqual(speaker.spoken.filter { $0.hasPrefix("You'll miss") }, ["You'll miss the 8:40 AM LF ferry. You can ask for a new route."])
        XCTAssertEqual(requests, 0, "the rider decides")

        XCTAssertTrue(model.canReplan)
        await model.replanNow()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(model.rerouteCount, 1)
        XCTAssertTrue(speaker.spoken.contains("Rerouting."))
    }

    func testNoRouteFoundKeepsTheOldOne() async {
        let model = NavigationModel(itinerary: SyntheticTrip.itinerary) { _, _ in nil }
        model.start()
        await ride(model, [(0, 0), (100, 0)])
        await ride(model, [(100, -150), (200, -150)])
        XCTAssertEqual(model.rerouteMessage, "No route found from here. Head back to the route shown.")
        XCTAssertEqual(model.itinerary, SyntheticTrip.itinerary)
    }
}
