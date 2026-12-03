import BayTripFixtures
import BayTripGuidance
import BayTripKit
import XCTest
@testable import BayTripNavigation

/// The made-up trip: bike 1000 m planned in 300 s (3.3 m/s), ferry leaves at +600 s and arrives at +1800 s,
/// bus leaves at +2100 s and arrives at +2700 s, walk 200 m planned in 180 s, arrival at +2880 s (9:18 AM).
final class ArrivalEstimatorTests: XCTestCase {
    private let start = SyntheticTrip.start

    /// Rides along straight lines at a speed, one reading per second, and returns the last estimate.
    private func ride(_ guide: inout TripGuide, _ estimator: inout ArrivalEstimator, _ corners: [(Double, Double)], speed: Double,
                      time: inout Date, itinerary: Itinerary = SyntheticTrip.itinerary) -> ArrivalEstimate {
        var estimate = ArrivalEstimate(arrival: itinerary.endDate, connection: nil)
        for position in SyntheticTrip.path(corners, spacing: speed) {
            let status = guide.update(position: position, time: time).status
            estimate = estimator.update(itinerary: itinerary, status: status, legLength: guide.currentLegLength,
                                        fix: NavigationFix(coordinate: position, time: time, speed: speed))
            time += 1
        }
        return estimate
    }

    /// Stands still for some seconds.
    private func wait(_ guide: inout TripGuide, _ estimator: inout ArrivalEstimator, at corner: (Double, Double), seconds: Int,
                      time: inout Date, itinerary: Itinerary = SyntheticTrip.itinerary) -> ArrivalEstimate {
        var estimate = ArrivalEstimate(arrival: itinerary.endDate, connection: nil)
        for _ in 0..<seconds {
            let position = SyntheticTrip.point(east: corner.0, north: corner.1)
            let status = guide.update(position: position, time: time).status
            estimate = estimator.update(itinerary: itinerary, status: status, legLength: guide.currentLegLength,
                                        fix: NavigationFix(coordinate: position, time: time, speed: 0))
            time += 1
        }
        return estimate
    }

    func testAtThePlannedPaceTheEstimateIsThePlan() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var estimator = ArrivalEstimator()
        var time = start
        let estimate = ride(&guide, &estimator, [(0, 0), (400, 0)], speed: 10.0 / 3, time: &time)
        // The ferry's and the bus's times are fixed; the walk at the end is as planned.
        XCTAssertEqual(estimate.arrival.timeIntervalSince(start), 2880, accuracy: 2)
        // Reaching the terminal after 300 s, the ferry leaves at 600 s.
        guard case .spare(let seconds)? = estimate.connection else { return XCTFail("\(String(describing: estimate.connection))") }
        XCTAssertEqual(seconds, 300, accuracy: 5)
        // Whole minutes, rounded down: better to promise a little less time than there is.
        XCTAssertEqual(estimate.text, "Arrive 9:18 AM · 4 min to spare")
        XCTAssertFalse(estimate.isConnectionAtRisk)
        XCTAssertEqual(estimator.paceFactor(for: .bicycle), 1, accuracy: 0.02)
    }

    func testAFastRiderHasMoreTimeToSpareButTheFerryDoesNotLeaveEarlier() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var estimator = ArrivalEstimator()
        var time = start
        // 7.4 m/s (26.5 km/h) where the plan assumed 3.3 m/s; after 81 s only part of that is trusted yet.
        let estimate = ride(&guide, &estimator, [(0, 0), (600, 0)], speed: 7.4, time: &time)
        guard case .spare(let seconds)? = estimate.connection else { return XCTFail() }
        XCTAssertGreaterThan(seconds, 420, "well ahead of the planned 5 minutes")
        XCTAssertEqual(estimate.arrival.timeIntervalSince(start), 2880, accuracy: 2, "the arrival hangs on the ferry and the bus")
        XCTAssertGreaterThan(estimator.paceFactor(for: .bicycle), 1.3)
        XCTAssertLessThanOrEqual(estimator.paceFactor(for: .bicycle), 2.0, "bounded")
        XCTAssertEqual(estimator.paceFactor(for: .walk), 1, "nothing is known yet about how fast this rider walks")
    }

    func testWaitingAtALightIsNotASlowerPace() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var estimator = ArrivalEstimator()
        var time = start
        _ = ride(&guide, &estimator, [(0, 0), (300, 0)], speed: 10.0 / 3, time: &time)
        let before = estimator.paceFactor(for: .bicycle)
        let waiting = wait(&guide, &estimator, at: (300, 0), seconds: 60, time: &time)
        XCTAssertEqual(estimator.paceFactor(for: .bicycle), before, accuracy: 0.001)
        // The minute is lost all the same: a minute less to spare for the ferry.
        guard case .spare(let seconds)? = waiting.connection else { return XCTFail() }
        XCTAssertEqual(seconds, 240, accuracy: 6)
        XCTAssertEqual(waiting.text, "Arrive 9:18 AM · 3 min to spare")
    }

    func testAConnectionThatWillBeMissedIsSaidEarly() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var estimator = ArrivalEstimator()
        var time = start
        // A slow start, then eight minutes fixing a flat 400 m in: 600 m to go with two minutes left.
        _ = ride(&guide, &estimator, [(0, 0), (400, 0)], speed: 10.0 / 3, time: &time)
        let estimate = wait(&guide, &estimator, at: (400, 0), seconds: 420, time: &time)
        XCTAssertTrue(estimate.isConnectionAtRisk)
        XCTAssertEqual(estimate.connection, .missed(vehicle: "LF ferry", departure: start.addingTimeInterval(600)))
        XCTAssertEqual(estimate.text, "You'll miss the 8:40 AM LF ferry")
        XCTAssertEqual(estimate.arrival, SyntheticTrip.itinerary.endDate, "what comes after is unknown until a new route is planned")
    }

    func testOnTheVehicleTheArrivalIsTheVehiclesAndTheNextConnectionCounts() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var estimator = ArrivalEstimator()
        var time = start
        _ = ride(&guide, &estimator, SyntheticTrip.bikeCorners, speed: 5, time: &time)
        let waiting = wait(&guide, &estimator, at: (600, 400), seconds: 5, time: &time)
        guard case .spare(let toFerry)? = waiting.connection else { return XCTFail() }
        XCTAssertEqual(toFerry, start.addingTimeInterval(600).timeIntervalSince(time), accuracy: 2)

        // Half way across: the ferry lands at +1800 s, the bus leaves at +2100 s.
        let crossing = ride(&guide, &estimator, [(600, 400), (600, 4000)], speed: 10, time: &time)
        XCTAssertEqual(crossing.connection, .spare(300))
        XCTAssertEqual(crossing.text, "Arrive 9:18 AM · 5 min to spare")
        XCTAssertEqual(crossing.arrival.timeIntervalSince(start), 2880, accuracy: 30)
    }

    func testOnTheLastLegTheArrivalFollowsTheWalkersPace() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var estimator = ArrivalEstimator()
        var time = start
        _ = ride(&guide, &estimator, SyntheticTrip.bikeCorners, speed: 5, time: &time)
        _ = ride(&guide, &estimator, SyntheticTrip.ferryCorners, speed: 10, time: &time)
        _ = ride(&guide, &estimator, SyntheticTrip.busCorners, speed: 8, time: &time)
        // Off the bus early (the made-up bus is faster than its timetable) and walking briskly.
        let walking = ride(&guide, &estimator, [(3600, 8400), (3600, 8450)], speed: 2, time: &time)
        XCTAssertNil(walking.connection, "no more vehicles to catch")
        XCTAssertLessThan(walking.arrival, SyntheticTrip.itinerary.endDate)
        XCTAssertGreaterThan(walking.arrival, time)
        XCTAssertTrue(walking.text.hasPrefix("Arrive "))
        XCTAssertFalse(walking.text.contains("spare"))
    }

    func testVehicleNames() throws {
        let legs = try Samples.plan("plan-walk-transit.json").itineraries[0].legs
        XCTAssertEqual(ArrivalEstimator.vehicleName(legs[1]), "28")
        XCTAssertEqual(ArrivalEstimator.vehicleName(legs[3]), "BART")
        XCTAssertEqual(ArrivalEstimator.vehicleName(legs[5]), "Caltrain")
        XCTAssertEqual(ArrivalEstimate(arrival: start, connection: .spare(20)).text, "Arrive 8:30 AM · no time to spare")
        XCTAssertEqual(ArrivalEstimate(arrival: start, connection: .missed(vehicle: "Caltrain", departure: start.addingTimeInterval(33_300))).text,
                       "You'll miss the 5:45 PM Caltrain")
    }
}
