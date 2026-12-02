import BayTripFixtures
import BayTripKit
import XCTest
@testable import BayTripRecording

final class RideRecorderTests: XCTestCase {
    /// Moves along straight lines at a speed with one reading per second and collects the events.
    private func travel(_ recorder: inout RideRecorder, _ corners: [(Double, Double)], speed: Double, time: inout Date,
                        heartRate: Int? = nil) -> [RecorderEvent] {
        var events: [RecorderEvent] = []
        for position in SyntheticTrip.path(corners, spacing: speed) {
            events += recorder.add(LocationSample(coordinate: position, time: time, heartRate: heartRate))
            time += 1
        }
        return events
    }

    private func wait(_ recorder: inout RideRecorder, at corner: (Double, Double), seconds: Int, time: inout Date) -> [RecorderEvent] {
        var events: [RecorderEvent] = []
        for _ in 0..<seconds {
            events += recorder.add(LocationSample(coordinate: SyntheticTrip.point(east: corner.0, north: corner.1), time: time))
            time += 1
        }
        return events
    }

    func testBikeIsRecordedAndTheFerryIsNot() {
        var recorder = RideRecorder(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        XCTAssertEqual(recorder.state, .waiting)

        // Ride 1 km to the terminal at 5 m/s.
        var events = travel(&recorder, SyntheticTrip.bikeCorners, speed: 5, time: &time, heartRate: 132)
        XCTAssertEqual(events, [.started, .paused(.planned("Waiting for the LF ferry"))])
        XCTAssertEqual(recorder.distance, 1000, accuracy: 35)
        let riddenToFerry = recorder.distance

        // Five minutes on the pier, then the crossing at 10 m/s (22 mph, a plausible bike speed).
        events = wait(&recorder, at: (600, 400), seconds: 300, time: &time)
        XCTAssertEqual(events, [])
        events = travel(&recorder, SyntheticTrip.ferryCorners, speed: 10, time: &time)
        XCTAssertEqual(events.first, .paused(.planned("On the LF ferry")))
        XCTAssertEqual(recorder.distance, riddenToFerry, "8 km on the water are not part of the ride")

        // Bus and walk are not recorded either; the trip ends at the office.
        events = travel(&recorder, SyntheticTrip.busCorners, speed: 8, time: &time)
        events += travel(&recorder, SyntheticTrip.walkCorners, speed: 1.4, time: &time)
        XCTAssertEqual(events.last, .finished)
        XCTAssertTrue(events.contains(.paused(.planned("On the 30"))))
        XCTAssertTrue(events.contains(.paused(.planned("Walking"))))
        XCTAssertFalse(events.contains(.resumed))
        XCTAssertEqual(recorder.state, .finished)
        XCTAssertEqual(recorder.add(LocationSample(coordinate: SyntheticTrip.origin, time: time)), [])

        let summary = recorder.summary
        XCTAssertEqual(summary.distance, 1000, accuracy: 35)
        XCTAssertEqual(summary.movingTime, 200, accuracy: 8)
        XCTAssertEqual(summary.averageSpeed, 5, accuracy: 0.2)
        XCTAssertEqual(recorder.summaryText(units: .imperial), "0.6 mi · 3 min riding")
        XCTAssertEqual(recorder.summaryText(units: .metric), "1.0 km · 3 min riding")
    }

    func testRidingResumesAfterTheFerryWhenTheNextLegIsABike() throws {
        // Bike, ferry, bike: the trip of someone who takes the bike across the bay.
        let trip = SyntheticTrip.itinerary
        var legs = Array(trip.legs.prefix(2))
        let data = try JSONSerialization.data(withJSONObject: [
            "mode": "BICYCLE", "startTime": legs[1].endTime, "endTime": legs[1].endTime + 600_000, "transitLeg": false,
            "from": ["lat": legs[1].to.lat, "lon": legs[1].to.lon, "name": "North Landing"],
            "to": ["lat": SyntheticTrip.point(east: 3600, north: 8400).lat, "lon": SyntheticTrip.point(east: 3600, north: 8400).lon, "name": "Office"],
            "legGeometry": ["points": Polyline.encode(SyntheticTrip.path(SyntheticTrip.busCorners))],
        ] as [String: Any])
        legs.append(try JSONDecoder().decode(Leg.self, from: data))
        let itinerary = Itinerary(startTime: trip.startTime, endTime: trip.endTime, duration: trip.duration, walkDistance: nil,
                                  elevationGained: nil, elevationLost: nil, legs: legs)

        var recorder = RideRecorder(itinerary: itinerary)
        var time = SyntheticTrip.start
        var events = travel(&recorder, SyntheticTrip.bikeCorners, speed: 5, time: &time)
        events += travel(&recorder, SyntheticTrip.ferryCorners, speed: 10, time: &time)
        events += travel(&recorder, SyntheticTrip.busCorners, speed: 6, time: &time)
        XCTAssertEqual(events, [.started, .paused(.planned("Waiting for the LF ferry")), .paused(.planned("On the LF ferry")), .resumed, .finished])
        XCTAssertEqual(recorder.summary.segments, 2)
        XCTAssertEqual(recorder.distance, 4000, accuracy: 80)
        XCTAssertGreaterThan(recorder.summary.elapsedTime, recorder.summary.movingTime + 700, "the crossing is elapsed time, not riding time")
    }

    func testStandingAtALightPausesAndResumes() {
        var recorder = RideRecorder(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        XCTAssertEqual(travel(&recorder, [(0, 0), (300, 0)], speed: 5, time: &time), [.started])
        let before = recorder.summary

        // A short stop is not a pause; a long one is.
        XCTAssertEqual(wait(&recorder, at: (300, 0), seconds: 8, time: &time), [])
        XCTAssertEqual(wait(&recorder, at: (300, 0), seconds: 40, time: &time), [.paused(.stopped)])
        XCTAssertEqual(recorder.state, .paused(.stopped))
        XCTAssertEqual(PauseReason.stopped.text, "Stopped")

        XCTAssertEqual(travel(&recorder, [(305, 0), (500, 0)], speed: 5, time: &time), [.resumed])
        XCTAssertEqual(recorder.summary.segments, 2)
        XCTAssertEqual(recorder.distance, 495, accuracy: 15)
        XCTAssertLessThan(recorder.movingTime, before.movingTime + 60, "the wait at the light is not riding time")
    }

    func testUnplannedVehicleIsNotRecordedAsARide() {
        // The rider gives up and takes a car along the bike route: far too fast for a bike.
        var recorder = RideRecorder(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        _ = travel(&recorder, [(0, 0), (100, 0)], speed: 5, time: &time)
        let events = travel(&recorder, [(100, 0), (600, 0)], speed: 25, time: &time)
        XCTAssertEqual(events, [.paused(.tooFast)])
        XCTAssertLessThan(recorder.distance, 200)
        XCTAssertEqual(PauseReason.tooFast.text, "Moving too fast for a bike")
    }

    func testDeviceSpeedIsUsedWhenGiven() {
        var recorder = RideRecorder(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        var events: [RecorderEvent] = []
        // The position creeps (GPS drift) while the device says the rider stands still.
        for index in 0..<20 {
            events += recorder.add(LocationSample(coordinate: SyntheticTrip.point(east: 50 + Double(index), north: 0), time: time, speed: index < 3 ? 5 : 0))
            time += 1
        }
        XCTAssertEqual(events, [.started, .paused(.stopped)])
    }

    func testWalkingFirstDoesNotStartTheRide() throws {
        // The walk + transit sample has no bike leg at all: nothing is ever recorded.
        let itinerary = try Samples.plan("plan-walk-transit.json").itineraries[0]
        var recorder = RideRecorder(itinerary: itinerary)
        let events = recorder.add(LocationSample(coordinate: itinerary.legs[0].from.coordinate, time: itinerary.startDate, speed: 1.4))
        XCTAssertEqual(events, [])
        XCTAssertEqual(recorder.state, .waiting)
        XCTAssertEqual(recorder.finish(), [.finished])
        XCTAssertEqual(recorder.finish(), [])

        // With walking counted as activity it starts.
        var settings = RideRecorder.Settings()
        settings.recordedModes = [.walk, .bicycle]
        var walker = RideRecorder(itinerary: itinerary, settings: settings)
        XCTAssertEqual(walker.add(LocationSample(coordinate: itinerary.legs[0].from.coordinate, time: itinerary.startDate, speed: 1.4)), [.started])
    }

    func testGPXHasOneSegmentPerStretchAndSensorData() {
        var recorder = RideRecorder(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        _ = travel(&recorder, [(0, 0), (100, 0)], speed: 5, time: &time, heartRate: 140)
        _ = wait(&recorder, at: (100, 0), seconds: 30, time: &time)
        _ = travel(&recorder, [(105, 0), (200, 0)], speed: 5, time: &time, heartRate: 150)
        let gpx = recorder.gpx(name: "Ride to the <Ferry> & back")

        XCTAssertTrue(gpx.hasPrefix(#"<?xml version="1.0" encoding="UTF-8"?>"#))
        XCTAssertTrue(gpx.contains("<name>Ride to the &lt;Ferry&gt; &amp; back</name>"))
        XCTAssertTrue(gpx.contains("<type>cycling</type>"))
        XCTAssertEqual(gpx.components(separatedBy: "<trkseg>").count - 1, 2)
        XCTAssertEqual(gpx.components(separatedBy: "<trkpt ").count - 1, recorder.segments.reduce(0) { $0 + $1.count })
        XCTAssertTrue(gpx.contains(#"<trkpt lat="37.795000" lon="-122.410000"><time>2026-12-03T16:30:00Z</time><extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>140</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions></trkpt>"#))
        XCTAssertTrue(gpx.contains("<gpxtpx:hr>150</gpxtpx:hr>"))
        XCTAssertTrue(gpx.hasSuffix("</gpx>\n"))
    }

    func testGPXWriter() {
        XCTAssertEqual(GPX.timestamp(Date(timeIntervalSince1970: 0)), "1970-01-01T00:00:00Z")
        XCTAssertEqual(GPX.escape(#"A & B <"c">"#), "A &amp; B &lt;&quot;c&quot;&gt;")
        let point = GPX.Point(coordinate: Coordinate(lat: -0.5, lon: 7.0000004), elevation: 12.34, cadence: 88, power: 210)
        let gpx = GPX.document(name: "x", segments: [[point], []], waypoints: [GPX.Waypoint(coordinate: Coordinate(lat: 1, lon: 2), name: "Turn", type: "Left")])
        XCTAssertTrue(gpx.contains(#"<trkpt lat="-0.500000" lon="7.000000"><ele>12.3</ele><extensions><power>210</power><gpxtpx:TrackPointExtension><gpxtpx:cad>88</gpxtpx:cad></gpxtpx:TrackPointExtension></extensions></trkpt>"#))
        XCTAssertTrue(gpx.contains(#"<wpt lat="1.000000" lon="2.000000"><name>Turn</name><type>Left</type></wpt>"#))
        XCTAssertEqual(gpx.components(separatedBy: "<trkseg>").count - 1, 1, "empty segments are left out")
        XCTAssertFalse(gpx.contains("<time>"))
    }
}
