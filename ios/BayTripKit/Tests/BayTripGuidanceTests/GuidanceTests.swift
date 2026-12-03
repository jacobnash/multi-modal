import BayTripFixtures
import BayTripKit
import XCTest
@testable import BayTripGuidance

final class RouteLineTests: XCTestCase {
    private let line = RouteLine(SyntheticTrip.path(SyntheticTrip.bikeCorners))

    func testLengthAndProjection() {
        XCTAssertEqual(line.length, 1000, accuracy: 2)
        let onRoute = line.project(SyntheticTrip.point(east: 300, north: 0))
        XCTAssertEqual(onRoute.distanceAlong, 300, accuracy: 1)
        XCTAssertEqual(onRoute.offset, 0, accuracy: 1)
        // 20 m beside the street, past the corner.
        let beside = line.project(SyntheticTrip.point(east: 620, north: 200))
        XCTAssertEqual(beside.distanceAlong, 800, accuracy: 1)
        XCTAssertEqual(beside.offset, 20, accuracy: 1)
        // Before the start and beyond the end.
        XCTAssertEqual(line.project(SyntheticTrip.point(east: -50, north: 0)).distanceAlong, 0, accuracy: 0.1)
        XCTAssertEqual(line.project(SyntheticTrip.point(east: 600, north: 450)).distanceAlong, 1000, accuracy: 2)
    }

    func testProgressDoesNotJumpBackwards() {
        // An out-and-back line passes the same place twice.
        let outAndBack = RouteLine(SyntheticTrip.path([(0, 0), (500, 0), (0, 0)]))
        let position = SyntheticTrip.point(east: 100, north: 0)
        XCTAssertEqual(outAndBack.project(position).distanceAlong, 100, accuracy: 1)
        XCTAssertEqual(outAndBack.project(position, minimumAlong: 400).distanceAlong, 900, accuracy: 1)
    }

    func testCoordinateAtDistanceAndDegenerateLines() throws {
        let point = try XCTUnwrap(line.coordinate(at: 700))
        XCTAssertLessThan(point.distance(to: SyntheticTrip.point(east: 600, north: 100)), 1)
        XCTAssertEqual(line.coordinate(at: -5), line.coordinates.first)
        XCTAssertEqual(line.coordinate(at: 5000), line.coordinates.last)
        XCTAssertNil(RouteLine([]).coordinate(at: 1))
        XCTAssertEqual(RouteLine([]).length, 0)
        XCTAssertEqual(RouteLine([SyntheticTrip.origin]).project(SyntheticTrip.point(east: 30, north: 40)).offset, 50, accuracy: 0.5)
    }
}

final class StepInstructionTests: XCTestCase {
    private func step(_ direction: String, _ heading: String? = "SOUTH", _ street: String?) -> Step {
        func quoted(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
        let json = "{\"distance\":100,\"relativeDirection\":\"\(direction)\",\"absoluteDirection\":\(quoted(heading)),\"streetName\":\(quoted(street)),\"lat\":37.7,\"lon\":-122.4}"
        // Fixed text built in the test; a failure to decode it is a bug in the test itself.
        return try! JSONDecoder().decode(Step.self, from: Data(json.utf8))
    }

    func testEveryDirectionInTheSamplesHasWords() throws {
        for name in ["plan-walk-transit.json", "plan-bike-transit.json", "plan-ebike-only.json", "plan-bikeshare.json",
                     "plan-without-muni.json", "plan-leg-swap-drive-to-millbrae.json"] {
            for itinerary in try Samples.plan(name).itineraries {
                for leg in itinerary.legs {
                    for step in leg.steps ?? [] {
                        let text = StepInstruction.text(step)
                        // "Continue" is also the fallback for directions without words of their own.
                        if text.hasPrefix("Continue") {
                            XCTAssertEqual(step.relativeDirection, "CONTINUE", "not covered: \(text)")
                        }
                        XCTAssertFalse(text.contains("  "))
                    }
                }
            }
        }
    }

    func testFirstLegOfTheBikeSample() throws {
        let leg = try Samples.plan("plan-bike-transit.json").itineraries[0].legs[0]
        XCTAssertEqual((leg.steps ?? []).map(StepInstruction.text), ["Head south on the steps", "Bear left onto the path"])
        let list = StepInstruction.list(for: leg, units: .imperial)
        XCTAssertEqual(list.map(\.distance), ["20 ft", "0.3 mi"])
    }

    func testWords() {
        XCTAssertEqual(StepInstruction.text(step("LEFT", "EAST", "Sloat Boulevard")), "Turn left onto Sloat Boulevard")
        XCTAssertEqual(StepInstruction.text(step("RIGHT", "NORTH", "sidewalk")), "Turn right onto the sidewalk")
        XCTAssertEqual(StepInstruction.text(step("HARD_RIGHT", nil, nil)), "Turn sharp right")
        XCTAssertEqual(StepInstruction.text(step("SLIGHTLY_RIGHT", nil, "De Haro Street")), "Bear right onto De Haro Street")
        XCTAssertEqual(StepInstruction.text(step("DEPART", "NORTHWEST", "7th Street")), "Head northwest on 7th Street")
        XCTAssertEqual(StepInstruction.text(step("DEPART", nil, nil)), "Head")
        XCTAssertEqual(StepInstruction.text(step("CONTINUE", "NORTHWEST", "The Embarcadero")), "Continue on The Embarcadero")
        XCTAssertEqual(StepInstruction.text(step("EXIT_STATION", "NORTHEAST", "A1 Market & Drumm Street (NE) Entrance / Exit")),
                       "Leave the station at A1 Market & Drumm Street (NE) Entrance / Exit")
        XCTAssertEqual(StepInstruction.text(step("ELEVATOR", nil, "Platform 2")), "Take the elevator to Platform 2")
        XCTAssertEqual(StepInstruction.text(step("UTURN_LEFT", nil, "Main Street")), "Make a U-turn onto Main Street")
        XCTAssertEqual(StepInstruction.text(step("CIRCLE_CLOCKWISE", nil, "Main Street")), "At the roundabout, take the exit onto Main Street")
        XCTAssertEqual(StepInstruction.text(step("SOMETHING_NEW", nil, "Main Street")), "Continue on Main Street")
        XCTAssertEqual(StepInstruction.text(step("RIGHT", "EAST", "parking aisle")), "Turn right into the parking lot")
        XCTAssertEqual(StepInstruction.text(step("DEPART", "NORTHEAST", "parking aisle")), "Head northeast through the parking lot")
        XCTAssertEqual(StepInstruction.text(step("DEPART", "SOUTH", "pathway")), "Head south on the path")
        XCTAssertEqual(StepInstruction.side("SLIGHTLY_LEFT"), .left)
        XCTAssertEqual(StepInstruction.side("HARD_RIGHT"), .right)
        XCTAssertEqual(StepInstruction.side("UTURN_RIGHT"), .uTurn)
        XCTAssertEqual(StepInstruction.side("ELEVATOR"), .other)
        XCTAssertEqual(StepInstruction.lowercasedFirst("Turn left"), "turn left")
    }

    func testManeuversArePlacedAlongTheLeg() {
        let leg = SyntheticTrip.itinerary.legs[0]
        let maneuvers = StepInstruction.maneuvers(for: leg, line: RouteLine(leg.coordinates))
        XCTAssertEqual(maneuvers.map(\.instruction), ["Head east on Market Street", "Turn left onto The Embarcadero"])
        XCTAssertEqual(maneuvers[0].distanceAlong, 0, accuracy: 1)
        XCTAssertEqual(maneuvers[1].distanceAlong, 600, accuracy: 2)
        XCTAssertEqual(maneuvers.map(\.side), [.straight, .left])
        XCTAssertEqual(maneuvers[1].symbolName, "arrow.turn.up.left")
    }
}

final class TripGuideTests: XCTestCase {
    private let start = SyntheticTrip.start

    /// Rides along straight lines between corners at a speed, feeding the guide once per second.
    private func travel(_ guide: inout TripGuide, _ corners: [(Double, Double)], speed: Double, from time: inout Date,
                        offset: (Double, Double) = (0, 0)) -> [GuidancePrompt] {
        var prompts: [GuidancePrompt] = []
        for position in SyntheticTrip.path(corners.map { ($0.0 + offset.0, $0.1 + offset.1) }, spacing: speed) {
            prompts += guide.update(position: position, time: time).prompts
            time += 1
        }
        return prompts
    }

    func testBikeLegAnnouncesTheTurnEarlyAndAtTheCorner() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var time = start

        let first = guide.update(position: SyntheticTrip.point(east: 0, north: 0), time: time)
        XCTAssertEqual(first.status.phase, .street)
        XCTAssertEqual(first.status.headline, "Head east on Market Street")
        XCTAssertEqual(first.prompts.map(\.text), ["Head east on Market Street"])

        // 300 m in: the turn is 300 m ahead, nothing new to say.
        let middle = guide.update(position: SyntheticTrip.point(east: 300, north: 0), time: time)
        XCTAssertEqual(middle.status.headline, "Turn left onto The Embarcadero")
        XCTAssertEqual(middle.status.side, .left)
        XCTAssertEqual(middle.status.distanceToNext ?? 0, 300, accuracy: 2)
        XCTAssertEqual(middle.status.detail, "1000 ft")
        XCTAssertEqual(middle.prompts, [])
        XCTAssertEqual(first.status.detail, "")

        // Within 200 m: announced once, with the distance.
        let approach = guide.update(position: SyntheticTrip.point(east: 420, north: 0), time: time)
        XCTAssertEqual(approach.prompts.map(\.kind), [.approach])
        XCTAssertEqual(approach.prompts.first?.text, "In 600 ft, turn left onto The Embarcadero")
        XCTAssertEqual(approach.prompts.first?.side, .left)
        XCTAssertEqual(guide.update(position: SyntheticTrip.point(east: 450, north: 0), time: time).prompts, [])

        // At the corner.
        let now = guide.update(position: SyntheticTrip.point(east: 575, north: 0), time: time)
        XCTAssertEqual(now.prompts.map(\.text), ["Turn left onto The Embarcadero"])
        XCTAssertEqual(now.prompts.first?.kind, .now)

        // After the turn there are no more turns: on to the ferry terminal.
        let after = guide.update(position: SyntheticTrip.point(east: 600, north: 150), time: time)
        XCTAssertEqual(after.status.headline, "Continue to Ferry Terminal")
        XCTAssertEqual(after.status.detail, "800 ft")
        XCTAssertEqual(after.prompts, [])
        XCTAssertEqual(guide.distanceToNextTransit()?.meters ?? 0, 250, accuracy: 3)
        XCTAssertEqual(guide.distanceToNextTransit()?.leg.mode, "FERRY")
        time += 1
    }

    func testWholeTripInOrder() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary, destinationName: "the office")
        var time = start
        var prompts = travel(&guide, SyntheticTrip.bikeCorners, speed: 5, from: &time)

        // At the terminal, before the ferry leaves.
        let waiting = guide.update(position: SyntheticTrip.point(east: 600, north: 400), time: time)
        XCTAssertEqual(waiting.status.legIndex, 1)
        XCTAssertEqual(waiting.status.phase, .waitingToBoard)
        XCTAssertEqual(waiting.status.headline, "Board the LF ferry to Larkspur")
        XCTAssertEqual(waiting.status.detail, "Leaves 8:40 AM")
        // Standing around on the pier is not the ferry leaving.
        XCTAssertEqual(guide.update(position: SyntheticTrip.point(east: 590, north: 430), time: time).status.phase, .waitingToBoard)
        XCTAssertNil(guide.distanceToNextTransit())

        prompts += travel(&guide, SyntheticTrip.ferryCorners, speed: 10, from: &time)
        prompts += travel(&guide, SyntheticTrip.busCorners, speed: 8, from: &time)
        prompts += travel(&guide, SyntheticTrip.walkCorners, speed: 1.4, from: &time)

        XCTAssertTrue(guide.hasArrived)
        XCTAssertEqual(prompts.map(\.text), [
            "Head east on Market Street",
            "In 650 ft, turn left onto The Embarcadero",
            "Turn left onto The Embarcadero",
            "Board the LF ferry to Larkspur at Ferry Terminal. Leaves 8:40 AM.",
            "Get off at the next stop: North Landing",
            "Board the 30 to Downtown at North Landing. Leaves 9:05 AM.",
            "Get off at the next stop: Main St & 1st Ave",
            "Head north on the path",
            "Turn right onto Main Street",
            "You have arrived at the office",
        ])
        XCTAssertEqual(Set(prompts.map(\.id)).count, prompts.count, "nothing is said twice")
        XCTAssertEqual(prompts.map(\.legIndex), [0, 0, 0, 1, 1, 2, 2, 3, 3, 3])
    }

    func testBusCountsDownTheStops() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var time = start
        _ = travel(&guide, SyntheticTrip.bikeCorners, speed: 5, from: &time)
        _ = travel(&guide, SyntheticTrip.ferryCorners, speed: 10, from: &time)

        let early = guide.update(position: SyntheticTrip.point(east: 1000, north: 8400), time: time)
        XCTAssertEqual(early.status.legIndex, 2)
        XCTAssertEqual(early.status.phase, .riding)
        XCTAssertEqual(early.status.headline, "Get off at Main St & 1st Ave")
        XCTAssertEqual(early.status.detail, "2 stops before yours · arrives 9:15 AM")
        XCTAssertEqual(early.prompts.filter { $0.kind == .exitNext }, [])

        let between = guide.update(position: SyntheticTrip.point(east: 2000, north: 8400), time: time)
        XCTAssertEqual(between.status.detail, "1 stop before yours · arrives 9:15 AM")

        let last = guide.update(position: SyntheticTrip.point(east: 2700, north: 8400), time: time)
        XCTAssertEqual(last.status.headline, "Get off at the next stop: Main St & 1st Ave")
        XCTAssertEqual(last.prompts.map(\.kind), [.exitNext])
    }

    func testOffRouteIsAnnouncedOnceAndAgainAfterComingBack() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary, units: .metric)
        let time = start
        _ = guide.update(position: SyntheticTrip.point(east: 100, north: 0), time: time)
        // 30 m beside the street is GPS noise on a wide street, not a wrong turn.
        XCTAssertFalse(guide.update(position: SyntheticTrip.point(east: 150, north: 30), time: time).status.isOffRoute)

        let off = guide.update(position: SyntheticTrip.point(east: 200, north: -120), time: time)
        XCTAssertTrue(off.status.isOffRoute)
        XCTAssertEqual(off.status.detail, "100 m from the route")
        XCTAssertEqual(off.prompts.map(\.kind), [.offRoute])
        XCTAssertEqual(guide.update(position: SyntheticTrip.point(east: 220, north: -130), time: time).prompts, [])

        XCTAssertFalse(guide.update(position: SyntheticTrip.point(east: 260, north: 0), time: time).status.isOffRoute)
        XCTAssertEqual(guide.update(position: SyntheticTrip.point(east: 300, north: 150), time: time).prompts.map(\.kind), [.offRoute])
    }

    /// Found on a replayed ride: 150 m beside the route just before a turn, the position was matched to
    /// the route beyond the turn, which skipped that turn and announced a later one.
    func testAPositionBesideTheRouteDoesNotSkipTurns() throws {
        // East 600 m, north 200 m, west 400 m, north 300 m: three turns, and the route doubles back.
        let corners: [(Double, Double)] = [(0, 0), (600, 0), (600, 200), (200, 200), (200, 500)]
        func at(_ corner: (Double, Double)) -> [String: Any] {
            let c = SyntheticTrip.point(east: corner.0, north: corner.1)
            return ["lat": c.lat, "lon": c.lon]
        }
        func step(_ direction: String, _ street: String, _ corner: (Double, Double)) -> [String: Any] {
            at(corner).merging(["relativeDirection": direction, "absoluteDirection": "EAST", "streetName": street, "distance": 100]) { a, _ in a }
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "mode": "BICYCLE", "startTime": 0, "endTime": 600_000, "transitLeg": false,
            "from": at(corners[0]), "to": at(corners[4]),
            "legGeometry": ["points": Polyline.encode(SyntheticTrip.path(corners))],
            "steps": [step("DEPART", "First Street", corners[0]), step("LEFT", "East 16th Avenue", corners[1]),
                      step("LEFT", "South Claremont Street", corners[2]), step("RIGHT", "9th Avenue", corners[3])],
        ] as [String: Any])
        let itinerary = Itinerary(startTime: 0, endTime: 600_000, duration: 600, legs: [try JSONDecoder().decode(Leg.self, from: data)])
        var guide = TripGuide(itinerary: itinerary)
        var prompts: [GuidancePrompt] = []
        for position in SyntheticTrip.path([(0, 0), (380, 0)], spacing: 7) {
            prompts += guide.update(position: position, time: start).prompts
        }
        // 220 m before the turn the rider swerves 150 m north: closer to the stretch that doubles back than to their own.
        var seen: [GuidanceStatus] = []
        for position in SyntheticTrip.path([(380, 0), (380, 150), (500, 150)], spacing: 7) {
            let result = guide.update(position: position, time: start)
            seen.append(result.status)
            prompts += result.prompts
        }
        let last = try XCTUnwrap(seen.last)
        XCTAssertTrue(last.isOffRoute)
        XCTAssertEqual(last.headline, "Turn left onto East 16th Avenue", "still the turn that was next when the rider left the route")
        XCTAssertEqual(last.remainingInLeg, itinerary.legs[0].distance ?? 1120, accuracy: 400)
        XCTAssertGreaterThan(last.remainingInLeg, 1100, "progress did not jump ahead")
        XCTAssertEqual(prompts.map(\.text), ["Head east on First Street", "You are off the route."])

        // Back on the route where they left it: the turn is announced as if nothing happened.
        for position in SyntheticTrip.path([(500, 150), (500, 0), (600, 0), (600, 100)], spacing: 7) {
            prompts += guide.update(position: position, time: start).prompts
        }
        XCTAssertEqual(prompts.map(\.text), ["Head east on First Street", "You are off the route.", "In 350 ft, turn left onto East 16th Avenue",
                                             "Turn left onto East 16th Avenue", "In 650 ft, turn left onto South Claremont Street"])
    }

    func testAGapInPositionsRejoinsTheRouteFurtherOn() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        _ = guide.update(position: SyntheticTrip.point(east: 100, north: 0), time: start)
        // No positions for 400 m (a tunnel), then one right on the route.
        let after = guide.update(position: SyntheticTrip.point(east: 500, north: 3), time: start).status
        XCTAssertFalse(after.isOffRoute)
        XCTAssertEqual(after.distanceToNext ?? 0, 100, accuracy: 3)
    }

    func testTurnsAFewMetresApartAreAnnouncedTogether() throws {
        let corners: [(Double, Double)] = [(0, 0), (400, 0), (400, 21), (700, 21)]
        func at(_ corner: (Double, Double)) -> [String: Any] {
            let c = SyntheticTrip.point(east: corner.0, north: corner.1)
            return ["lat": c.lat, "lon": c.lon]
        }
        func step(_ direction: String, _ street: String, _ corner: (Double, Double)) -> [String: Any] {
            at(corner).merging(["relativeDirection": direction, "absoluteDirection": "EAST", "streetName": street, "distance": 100]) { a, _ in a }
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "mode": "BICYCLE", "startTime": 0, "endTime": 600_000, "transitLeg": false,
            "from": at(corners[0]), "to": at(corners[3]),
            "legGeometry": ["points": Polyline.encode(SyntheticTrip.path(corners, spacing: 7))],
            "steps": [step("DEPART", "Delaware Street", corners[0]), step("LEFT", "Concar Drive", corners[1]), step("RIGHT", "path", corners[2])],
        ] as [String: Any])
        var guide = TripGuide(itinerary: Itinerary(startTime: 0, endTime: 600_000, duration: 600, legs: [try JSONDecoder().decode(Leg.self, from: data)]))
        var prompts: [String] = []
        for position in SyntheticTrip.path(corners, spacing: 7) {
            prompts += guide.update(position: position, time: start).prompts.map(\.text)
        }
        XCTAssertEqual(prompts, [
            "Head east on Delaware Street",
            "In 650 ft, turn left onto Concar Drive, then turn right onto the path",
            "Turn left onto Concar Drive, then turn right onto the path",
            "You have arrived at your destination",
        ])
    }

    func testWalkingHasNoEarlyAnnouncementAndUnitsFollowTheSetting() {
        XCTAssertNil(PromptDistances.for(.walk).approach)
        XCTAssertEqual(PromptDistances.for(.bicycle).approach, 200)
        XCTAssertGreaterThan(PromptDistances.for(.car).approach ?? 0, PromptDistances.for(.bicycle).approach ?? 0)

        var guide = TripGuide(itinerary: SyntheticTrip.itinerary, units: .metric)
        _ = guide.update(position: SyntheticTrip.point(east: 0, north: 0), time: start)
        let approach = guide.update(position: SyntheticTrip.point(east: 420, north: 0), time: start)
        XCTAssertEqual(approach.prompts.first?.text, "In 200 m, turn left onto The Embarcadero")
    }

    func testCapturedSamplesCanBeGuided() throws {
        // The samples have shortened geometry, but a guide must still start and name the first step.
        for name in ["plan-walk-transit.json", "plan-bike-transit.json", "plan-bikeshare.json", "plan-leg-swap-drive-to-millbrae.json"] {
            let itinerary = try Samples.plan(name).itineraries[0]
            var guide = TripGuide(itinerary: itinerary)
            let first = guide.update(position: itinerary.legs[0].from.coordinate, time: itinerary.startDate)
            XCTAssertEqual(first.status.legIndex, 0, name)
            XCTAssertTrue(first.status.headline.hasPrefix("Head "), "\(name): \(first.status.headline)")
            XCTAssertEqual(first.prompts.count, 1, name)
        }
        let bike = try Samples.plan("plan-bike-transit.json").itineraries[0]
        XCTAssertEqual(TripGuide(itinerary: bike).destinationName, "1825 South Grant Street, San Mateo")
        XCTAssertEqual(TripGuide.vehicleName(LegPresentation(bike.legs[1])), "the 28")
        XCTAssertEqual(TripGuide.vehicleName(LegPresentation(bike.legs[3])), "BART Red-S")
    }
}
