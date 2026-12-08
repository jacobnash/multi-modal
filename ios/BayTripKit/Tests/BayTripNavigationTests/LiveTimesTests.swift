import BayTripFixtures
import BayTripGuidance
import BayTripKit
import XCTest
@testable import BayTripNavigation

/// The made-up trip: ferry 1:GF:1001 leaves the terminal (1:FERRY1) at +600 s and lands (1:FERRY2) at +1800 s;
/// bus 1:GG:2002 leaves 1:FERRY2 at +2100 s and reaches 1:BUS9 at +2700 s; arrival at +2880 s.
final class LiveTimesTests: XCTestCase {
    private let trip = SyntheticTrip.itinerary
    /// Midnight of 2026-12-03 in California; 8:30 AM is 30600 s later.
    private let serviceDay = Int(SyntheticTrip.start.timeIntervalSince1970) - 30_600

    private func ferryTimes(departureDelay: Int = 0, arrivalDelay: Int = 0, live: Bool = true, state: String? = nil) -> [TripStopTime] {
        [TripStopTime(stop: "1:OTHER", scheduledArrival: 30_600, serviceDay: serviceDay),
         TripStopTime(stop: "1:FERRY1", scheduledArrival: 31_150, scheduledDeparture: 31_200, departureDelay: departureDelay, realtime: live, realtimeState: state, serviceDay: serviceDay),
         TripStopTime(stop: "1:FERRY2", scheduledArrival: 32_400, arrivalDelay: arrivalDelay, realtime: live, realtimeState: state, serviceDay: serviceDay)]
    }

    func testDecodesTheRouterAnswer() throws {
        // Two stops of a real answer from the router (trip 1:SF:12118292 on 2026-12-05).
        let json = #"{"data":{"trip":{"gtfsId":"1:SF:12118292","stoptimesForDate":[{"stop":{"gtfsId":"1:13390"},"scheduledArrival":24617,"realtimeArrival":24617,"arrivalDelay":0,"scheduledDeparture":24617,"realtimeDeparture":24617,"departureDelay":0,"realtime":false,"realtimeState":"SCHEDULED","serviceDay":1796457600},{"stop":{"gtfsId":"1:17925"},"scheduledArrival":25140,"realtimeArrival":25380,"arrivalDelay":240,"scheduledDeparture":25140,"realtimeDeparture":25380,"departureDelay":240,"realtime":true,"realtimeState":"UPDATED","serviceDay":1796457600}]}}}"#
        let data = try TripPlannerClient.decode(TripTimesData.self, from: HTTPResponse(statusCode: 200, body: Data(json.utf8)))
        let times = try XCTUnwrap(data.trip?.stoptimesForDate)
        XCTAssertEqual(times.count, 2)
        XCTAssertEqual(times[0].stop?.gtfsId, "1:13390")
        XCTAssertEqual(times[1].realtimeArrival, 25_380)
        XCTAssertEqual(times[1].arrivalDelay, 240)
        XCTAssertEqual(times[1].realtime, true)
        XCTAssertTrue(PlanQuery.tripTimes.contains("stoptimesForDate(serviceDate: $serviceDate)"))
    }

    func testALateVehicleMovesTheLegAndWhatFollows() throws {
        let ferry = trip.legs[1]
        XCTAssertEqual(LiveTimes.scheduledStart(of: ferry), SyntheticTrip.start.timeIntervalSince1970 + 600)
        XCTAssertEqual(LiveTimes.serviceDateCandidates(for: ferry), ["20261203"])

        let live = try XCTUnwrap(LiveTimes.updated(ferry, with: ferryTimes(departureDelay: 360, arrivalDelay: 240)))
        XCTAssertEqual(live.startTime, ferry.startTime + 360_000)
        XCTAssertEqual(live.endTime, ferry.endTime + 240_000)
        XCTAssertEqual(live.departureDelay, 360)
        XCTAssertEqual(live.arrivalDelay, 240)
        XCTAssertTrue(live.isLive)
        XCTAssertEqual(live.duration, 1080)
        XCTAssertEqual(live.from, ferry.from)
        XCTAssertEqual(live.legGeometry, ferry.legGeometry)
        XCTAssertEqual(LegPresentation(live).delayBadge, "+6 min")
        XCTAssertEqual(LegPresentation(live).liveSummary, "Leaves 6 min late · arrives 4 min late")
        // Asking again later, with the delay grown: the scheduled time is still found from the live leg.
        XCTAssertEqual(LiveTimes.scheduledStart(of: live), LiveTimes.scheduledStart(of: ferry))
        XCTAssertEqual(LiveTimes.updated(live, with: ferryTimes(departureDelay: 480, arrivalDelay: 480))?.departureDelay, 480)
    }

    func testStopTimesOfAnotherDepartureAreNotApplied() {
        let ferry = trip.legs[1]
        var nextBoat = ferryTimes()
        for index in nextBoat.indices { nextBoat[index].serviceDay += 3600 }
        XCTAssertNil(LiveTimes.updated(ferry, with: nextBoat), "an hour later is another departure")
        XCTAssertNil(LiveTimes.updated(ferry, with: Array(ferryTimes().prefix(2))), "the stop to get off at is missing")
        XCTAssertNil(LiveTimes.updated(trip.legs[0], with: ferryTimes()), "a bike leg has no vehicle")
        XCTAssertNil(LiveTimes.updated(ferry, with: []))
    }

    func testTheWalkAfterALateBusShiftsAndTheTripEndsLater() throws {
        let bus = trip.legs[2]
        let times = [TripStopTime(stop: "1:FERRY2", scheduledArrival: 32_700, departureDelay: 300, realtime: true, serviceDay: serviceDay),
                     TripStopTime(stop: "1:BUS9", scheduledArrival: 33_300, arrivalDelay: 300, realtime: true, serviceDay: serviceDay)]
        let live = try XCTUnwrap(LiveTimes.updated(bus, with: times))
        let updated = LiveTimes.applying([2: live], to: trip)
        XCTAssertEqual(updated.legs[3].startTime, live.endTime, "the walk starts when the bus arrives")
        XCTAssertEqual(updated.legs[3].endTime - updated.legs[3].startTime, trip.legs[3].endTime - trip.legs[3].startTime)
        XCTAssertEqual(updated.endTime, trip.endTime + 300_000)
        XCTAssertEqual(updated.duration, trip.duration + 300)
        XCTAssertEqual(updated.legs[0], trip.legs[0], "what is behind the change is untouched")
        XCTAssertEqual(updated.legs[1], trip.legs[1])
    }

    func testRefreshAsksForEachVehicleAheadAndSurvivesFailures() async {
        struct Offline: Error {}
        var asked: [String] = []
        let updated = await LiveTimes.refreshed(trip, fromLeg: 0) { tripID, date in
            asked.append("\(tripID) \(date)")
            if tripID == "1:GG:2002" { throw Offline() }
            return self.ferryTimes(departureDelay: 120, arrivalDelay: 120)
        }
        XCTAssertEqual(asked, ["1:GF:1001 20261203", "1:GG:2002 20261203"])
        XCTAssertEqual(updated.legs[1].departureDelay, 120)
        XCTAssertEqual(updated.legs[2], trip.legs[2], "the bus keeps the times it had")

        asked = []
        let later = await LiveTimes.refreshed(trip, fromLeg: 2) { tripID, _ in
            asked.append(tripID)
            return nil
        }
        XCTAssertEqual(asked, ["1:GG:2002"], "vehicles already behind the rider are not asked for")
        XCTAssertEqual(later, trip)
    }

    func testServiceDateIsGuessedWhenTheRouterDidNotNameIt() throws {
        // A leg as an older backend returns it: no serviceDate. 12:20 AM belongs to today or to yesterday's service.
        let json = #"{"mode":"BUS","startTime":1796372400000,"endTime":1796373000000,"transitLeg":true,"from":{"lat":37.7,"lon":-122.4,"stop":{"gtfsId":"1:A"}},"to":{"lat":37.71,"lon":-122.4,"stop":{"gtfsId":"1:B"}},"trip":{"gtfsId":"1:X:1"}}"#
        let leg = try JSONDecoder().decode(Leg.self, from: Data(json.utf8))
        XCTAssertEqual(Formatting.clockTime(leg.startDate), "12:20 AM")
        XCTAssertEqual(LiveTimes.serviceDateCandidates(for: leg), ["20261204", "20261203"])
        // The vehicle belongs to yesterday's service: 24:20 on 2026-12-03.
        let midnight = 1_796_371_200 - 86_400
        let times = [TripStopTime(stop: "1:A", scheduledArrival: 87_600, departureDelay: 60, realtime: true, serviceDay: midnight),
                     TripStopTime(stop: "1:B", scheduledArrival: 88_200, arrivalDelay: 60, realtime: true, serviceDay: midnight)]
        XCTAssertEqual(LiveTimes.updated(leg, with: times)?.startTime, leg.startTime + 60_000)
    }

    func testAnnouncements() throws {
        let ferry = trip.legs[1]
        let late = try XCTUnwrap(LiveTimes.updated(ferry, with: ferryTimes(departureDelay: 360, arrivalDelay: 360)))
        XCTAssertEqual(LiveTimes.announcement(vehicle: "the 8:40 AM LF ferry", old: ferry, new: late), "The 8:40 AM LF ferry is now 6 minutes late.")
        XCTAssertNil(LiveTimes.announcement(vehicle: "x", old: late, new: late), "nothing new")
        let littleLater = try XCTUnwrap(LiveTimes.updated(ferry, with: ferryTimes(departureDelay: 420, arrivalDelay: 420)))
        XCTAssertNil(LiveTimes.announcement(vehicle: "x", old: late, new: littleLater), "a minute more is not worth saying")
        XCTAssertEqual(LiveTimes.announcement(vehicle: "the 8:40 AM LF ferry", old: late, new: ferry), "The 8:40 AM LF ferry is back on time.")
        let early = try XCTUnwrap(LiveTimes.updated(ferry, with: ferryTimes(departureDelay: -120, arrivalDelay: -120)))
        XCTAssertEqual(LiveTimes.announcement(vehicle: "the ferry", old: ferry, new: early), "The ferry is now 2 minutes early.")
        let cancelled = try XCTUnwrap(LiveTimes.updated(ferry, with: ferryTimes(state: "CANCELED")))
        XCTAssertTrue(cancelled.isCancelled)
        XCTAssertEqual(LiveTimes.announcement(vehicle: "the ferry", old: ferry, new: cancelled), "The ferry is cancelled.")
        XCTAssertEqual(LegPresentation(cancelled).liveSummary, "Cancelled")
        XCTAssertNil(LegPresentation(ferry).delayBadge)
        XCTAssertNil(LegPresentation(ferry).liveSummary, "not live: nothing is claimed")
    }

    func testGuideKeepsItsPlaceWhenTimesChange() throws {
        var guide = TripGuide(itinerary: trip)
        for position in SyntheticTrip.path([(0, 0), (300, 0)], spacing: 5) {
            _ = guide.update(position: position, time: SyntheticTrip.start)
        }
        let live = try XCTUnwrap(LiveTimes.updated(trip.legs[1], with: ferryTimes(departureDelay: 360, arrivalDelay: 360)))
        let updated = LiveTimes.applying([1: live], to: trip)
        XCTAssertTrue(guide.updateTimes(from: updated))
        let status = guide.update(position: SyntheticTrip.point(east: 305, north: 0), time: SyntheticTrip.start).status
        XCTAssertEqual(status.legIndex, 0)
        XCTAssertEqual(status.distanceToNext ?? 0, 295, accuracy: 3, "still 300 m into the bike leg")
        XCTAssertEqual(guide.itinerary.legs[1].departureDelay, 360)

        // Another trip is not taken over.
        let other = Itinerary(startTime: trip.startTime, endTime: trip.endTime, duration: trip.duration, legs: Array(trip.legs.prefix(2)))
        XCTAssertFalse(guide.updateTimes(from: other))
    }
}

@MainActor
private final class Speaker: SpeechOutput {
    var spoken: [String] = []
    func speak(_ text: String) { spoken.append(text) }
    func stop() {}
}

@MainActor
final class LiveNavigationTests: XCTestCase {
    private let trip = SyntheticTrip.itinerary
    private let serviceDay = Int(SyntheticTrip.start.timeIntervalSince1970) - 30_600
    private var time = SyntheticTrip.start

    private func ride(_ model: NavigationModel, _ corners: [(Double, Double)], speed: Double) async {
        for position in SyntheticTrip.path(corners, spacing: speed) {
            await model.handle(NavigationFix(coordinate: position, time: time, speed: speed, accuracy: 8))
            time += 1
        }
    }

    private func ferry(delay: Int, state: String? = nil) -> [TripStopTime] {
        [TripStopTime(stop: "1:FERRY1", scheduledArrival: 31_200, departureDelay: delay, realtime: true, realtimeState: state, serviceDay: serviceDay),
         TripStopTime(stop: "1:FERRY2", scheduledArrival: 32_400, arrivalDelay: delay, realtime: true, realtimeState: state, serviceDay: serviceDay)]
    }

    func testADelayShowsAndIsSaidOnce() async {
        let speaker = Speaker()
        var requests = 0
        let model = NavigationModel(itinerary: trip, speaker: speaker, refreshTimes: { itinerary, firstLeg in
            requests += 1
            return await LiveTimes.refreshed(itinerary, fromLeg: firstLeg) { tripID, _ in tripID == "1:GF:1001" ? self.ferry(delay: 180) : nil }
        })
        model.start()
        XCTAssertNil(model.nextVehicleText, "nothing before the first position")
        // 140 seconds of riding: times are asked for at the start and about once a minute after that.
        await ride(model, [(0, 0), (700, 0)], speed: 5)
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(model.itinerary.legs[1].departureDelay, 180)
        XCTAssertEqual(model.nextVehicleText, "LF ferry 8:43 AM · 3 min late")
        XCTAssertEqual(speaker.spoken.filter { $0.contains("late") }, ["The 8:40 AM LF ferry is now 3 minutes late."])
        XCTAssertEqual(model.status?.legIndex, 0, "the rider's place in the trip is kept")
        // Three more minutes to reach the ferry, and the bus after it is still caught (with 6 minutes it would not be).
        XCTAssertTrue(model.arrivalText.contains("min to spare"), model.arrivalText)

        await ride(model, [(700, 0), (600, 0), (600, 400)], speed: 5)
        XCTAssertEqual(model.headline, "Board the LF ferry to Larkspur")
        XCTAssertEqual(model.detail, "Leaves 8:43 AM · 3 min late")
    }

    func testALateFerryThatBreaksTheBusConnectionIsWarnedAbout() async {
        let speaker = Speaker()
        // The ferry runs 8 minutes late: it lands at +2280 s, the bus leaves at +2100 s.
        let model = NavigationModel(itinerary: trip, speaker: speaker, refreshTimes: { itinerary, firstLeg in
            await LiveTimes.refreshed(itinerary, fromLeg: firstLeg) { tripID, _ in tripID == "1:GF:1001" ? self.ferry(delay: 480) : nil }
        }, replan: { _, _ in nil })
        model.start()
        await ride(model, SyntheticTrip.bikeCorners, speed: 5)
        XCTAssertTrue(model.isConnectionAtRisk)
        XCTAssertEqual(model.arrivalText, "You'll miss the 9:05 AM 30")
        XCTAssertEqual(speaker.spoken.filter { $0.hasPrefix("You'll miss") }, ["You'll miss the 9:05 AM 30. You can ask for a new route."])
        XCTAssertTrue(speaker.spoken.contains("The 8:40 AM LF ferry is now 8 minutes late."))
        XCTAssertTrue(model.canReplan)
    }

    func testACancelledVehicleIsSaidAndOffersANewRoute() async {
        let speaker = Speaker()
        let model = NavigationModel(itinerary: trip, speaker: speaker, refreshTimes: { itinerary, firstLeg in
            await LiveTimes.refreshed(itinerary, fromLeg: firstLeg) { tripID, _ in tripID == "1:GF:1001" ? self.ferry(delay: 0, state: "CANCELED") : nil }
        }, replan: { _, _ in nil })
        model.start()
        await ride(model, [(0, 0), (100, 0)], speed: 5)
        XCTAssertEqual(model.arrivalText, "The 8:40 AM LF ferry is cancelled")
        XCTAssertTrue(model.isConnectionAtRisk)
        XCTAssertEqual(model.nextVehicleText, "LF ferry 8:40 AM · cancelled")
        XCTAssertEqual(speaker.spoken.filter { $0.contains("cancelled") }, ["The 8:40 AM LF ferry is cancelled."])
    }

    func testNoRequestsOnATripWithoutVehiclesAheadOrWhenNothingChanges() async throws {
        var requests = 0
        let speaker = Speaker()
        let model = NavigationModel(itinerary: trip, speaker: speaker, refreshTimes: { itinerary, _ in
            requests += 1
            return itinerary
        })
        model.start()
        await ride(model, SyntheticTrip.bikeCorners, speed: 5)
        await ride(model, SyntheticTrip.ferryCorners, speed: 10)
        await ride(model, SyntheticTrip.busCorners, speed: 8)
        let whileVehiclesAhead = requests
        XCTAssertGreaterThan(whileVehiclesAhead, 10)
        await ride(model, SyntheticTrip.walkCorners, speed: 1.4)
        XCTAssertEqual(requests, whileVehiclesAhead, "on the last walk there is nothing left to ask about")
        XCTAssertFalse(speaker.spoken.contains { $0.contains("late") || $0.contains("on time") })
    }
}

final class LiveVehiclesTests: XCTestCase {
    private let trip = SyntheticTrip.itinerary
    private let now = SyntheticTrip.start

    private func positions(_ json: String) throws -> [VehiclePosition] {
        let data = try TripPlannerClient.decode(VehiclePositionsData.self, from: HTTPResponse(statusCode: 200, body: Data(json.utf8)))
        return data.trip?.pattern?.vehiclePositions ?? []
    }

    private func answer(trip tripID: String = "1:GF:1001", lat: Double = 37.80, lon: Double = -122.40, age: Double = 20, status: String = "IN_TRANSIT_TO") -> String {
        """
        {"data":{"trip":{"gtfsId":"\(tripID)","pattern":{"vehiclePositions":[
          {"vehicleId":"1:9001","label":"9001","lat":37.9,"lon":-122.5,"heading":10,"speed":4,"lastUpdated":\(now.timeIntervalSince1970 - 30),"trip":{"gtfsId":"1:GF:0999"},"stopRelationship":null},
          {"vehicleId":"1:9002","label":"9002","lat":\(lat),"lon":\(lon),"heading":355.5,"speed":9.5,"lastUpdated":\(now.timeIntervalSince1970 - age),"trip":{"gtfsId":"\(tripID)"},"stopRelationship":{"status":"\(status)","stop":{"gtfsId":"1:FERRY2","name":"North Landing"}}}
        ]}}}}
        """
    }

    func testTheServerAnswerOfToday() throws {
        // What the public server answers while the backend reads no vehicle positions feed.
        XCTAssertEqual(try positions(#"{"data":{"trip":{"gtfsId":"1:SF:12118292","pattern":{"vehiclePositions":[]}}}}"#), [])
        XCTAssertEqual(try positions(#"{"data":{"trip":null}}"#), [])
        XCTAssertTrue(PlanQuery.vehiclePositions.contains("pattern { vehiclePositions {"))
    }

    func testFindsTheVehicleOfTheLegAmongThoseOnTheLine() throws {
        let all = try positions(answer())
        XCTAssertEqual(all.count, 2)
        let vehicle = try XCTUnwrap(LiveVehicles.vehicle(for: trip.legs[1], at: 1, in: all, now: now))
        XCTAssertEqual(vehicle.coordinate, Coordinate(lat: 37.80, lon: -122.40), "this trip's boat, not the other one on the line")
        XCTAssertEqual(vehicle.heading, 355.5)
        XCTAssertEqual(vehicle.badge, "LF")
        XCTAssertEqual(vehicle.stopText, "On the way to North Landing")
        XCTAssertEqual(vehicle.ageText(now: now), "updated 20 s ago")
        XCTAssertEqual(vehicle.ageText(now: now.addingTimeInterval(160)), "updated 3 min ago")
        XCTAssertEqual(vehicle.id, 1)
        XCTAssertEqual(try XCTUnwrap(LiveVehicles.vehicle(for: trip.legs[1], at: 1, in: try positions(answer(status: "STOPPED_AT")), now: now)).stopText, "Stopped at North Landing")
    }

    func testOldOrMissingPositionsAreNotShown() throws {
        XCTAssertNil(LiveVehicles.vehicle(for: trip.legs[1], at: 1, in: try positions(answer(age: 900)), now: now), "a reading from 15 minutes ago")
        XCTAssertNil(LiveVehicles.vehicle(for: trip.legs[1], at: 1, in: try positions(answer(lat: 0, lon: 0)), now: now), "no position")
        XCTAssertNil(LiveVehicles.vehicle(for: trip.legs[2], at: 2, in: try positions(answer()), now: now), "the bus is another trip")
        XCTAssertNil(LiveVehicles.vehicle(for: trip.legs[0], at: 0, in: try positions(answer()), now: now), "a bike leg has no vehicle")
    }

    func testVehiclesAheadOfTheRider() async throws {
        struct Offline: Error {}
        var asked: [String] = []
        let ferryAnswer = try positions(answer())
        let found = await LiveVehicles.vehicles(of: trip, fromLeg: 0, now: now) { tripID in
            asked.append(tripID)
            if tripID == "1:GG:2002" { throw Offline() }
            return ferryAnswer
        }
        XCTAssertEqual(asked, ["1:GF:1001", "1:GG:2002"])
        XCTAssertEqual(found.map(\.legIndex), [1], "the bus could not be loaded and is left out")
        let later = await LiveVehicles.vehicles(of: trip, fromLeg: 3, now: now) { _ in
            XCTFail("nothing to ask on the last walk")
            return []
        }
        XCTAssertEqual(later, [])
    }

    func testTheRingRunsDownFromTheReadingNotFromTheLastRequest() {
        let reading = now.addingTimeInterval(-40)
        let ring = RefreshCountdown(updatedAt: reading, interval: 150)
        XCTAssertEqual(RefreshCountdown(updatedAt: now, interval: 150).remainingFraction(now: now), 1, "full right after a reading")
        XCTAssertEqual(ring.remainingFraction(now: now), 110.0 / 150, accuracy: 1e-9)
        XCTAssertEqual(ring.remainingFraction(now: reading.addingTimeInterval(75)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ring.remainingFraction(now: reading.addingTimeInterval(150)), 0, "empty when the next one is due")
        XCTAssertEqual(ring.remainingFraction(now: reading.addingTimeInterval(400)), 0, "and stays empty when it is overdue")
        XCTAssertEqual(ring.remainingFraction(now: reading.addingTimeInterval(-5)), 1, "a clock that is a little off does not overfill it")
        // Asking again and getting the same reading gives the same ring: it depends on the reading alone.
        XCTAssertEqual(RefreshCountdown(updatedAt: reading, interval: 150), ring)
        XCTAssertEqual(RefreshCountdown(updatedAt: nil, interval: 150).remainingFraction(now: now), 0)
        XCTAssertEqual(RefreshCountdown(updatedAt: now, interval: 0).remainingFraction(now: now), 0)
    }

    func testTheRingInStepsForReducedMotion() {
        let reading = now
        let ring = RefreshCountdown(updatedAt: reading, interval: 160)
        XCTAssertEqual(ring.steppedFraction(now: reading), 1)
        XCTAssertEqual(ring.steppedFraction(now: reading.addingTimeInterval(5)), 1, "still the first step")
        XCTAssertEqual(ring.steppedFraction(now: reading.addingTimeInterval(21)), 0.875)
        XCTAssertEqual(ring.steppedFraction(now: reading.addingTimeInterval(100)), 0.375)
        XCTAssertEqual(ring.steppedFraction(now: reading.addingTimeInterval(159)), 0.125)
        XCTAssertEqual(ring.steppedFraction(now: reading.addingTimeInterval(160)), 0)
        // Eight different values over the whole interval, not one per second.
        let values = Set((0...160).map { ring.steppedFraction(now: reading.addingTimeInterval(Double($0))) })
        XCTAssertEqual(values.count, 9)
    }

    func testTheRingSpokenForVoiceOver() throws {
        let ring = RefreshCountdown(updatedAt: now.addingTimeInterval(-40), interval: 150)
        XCTAssertEqual(ring.accessibilityText(now: now), "updated 40 seconds ago, next update in about 2 minutes")
        XCTAssertEqual(ring.accessibilityText(now: now.addingTimeInterval(60)), "updated 2 minutes ago, next update in about 50 seconds")
        XCTAssertEqual(ring.accessibilityText(now: now.addingTimeInterval(100)), "updated 2 minutes ago, next update any moment")
        XCTAssertEqual(ring.accessibilityText(now: now.addingTimeInterval(200)), "updated 4 minutes ago, next update overdue")
        XCTAssertEqual(RefreshCountdown(updatedAt: now, interval: 150).accessibilityText(now: now), "updated 10 seconds ago, next update in about 3 minutes")
        XCTAssertEqual(RefreshCountdown(updatedAt: nil, interval: 150).accessibilityText(now: now), "time of the last update unknown")

        let vehicle = try XCTUnwrap(LiveVehicles.vehicle(for: trip.legs[1], at: 1, in: try positions(answer(age: 40)), now: now))
        XCTAssertEqual(vehicle.countdown(interval: 150), ring)
        XCTAssertEqual(LiveVehicles.defaultPositionInterval, 150)
    }
}
