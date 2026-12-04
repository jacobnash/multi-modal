import BayTripFixtures
import BayTripGuidance
import BayTripKit
import BayTripRecording
import XCTest
@testable import BayTripWearables

final class WearablesTests: XCTestCase {
    private func prompt(_ kind: GuidancePrompt.Kind, _ side: TurnSide = .other, _ text: String = "Turn left onto The Embarcadero") -> GuidancePrompt {
        GuidancePrompt(id: "leg0-m1-\(kind.rawValue)", kind: kind, text: text, side: side, legIndex: 0)
    }

    func testNotificationsForTurnsAndStops() {
        let approach = WristNotification(prompt(.approach, .left, "In 650 ft, turn left onto The Embarcadero"))
        XCTAssertEqual(approach.title, "← Coming up")
        XCTAssertEqual(approach.body, "In 650 ft, turn left onto The Embarcadero")
        XCTAssertEqual(approach.id, "leg0-m1-approach")
        XCTAssertTrue(approach.isTimeSensitive)
        XCTAssertEqual(WristNotification(prompt(.now, .right)).title, "→ Now")
        XCTAssertEqual(WristNotification(prompt(.now, .straight)).title, "Now")
        XCTAssertEqual(WristNotification(prompt(.board)).title, "Board")
        XCTAssertEqual(WristNotification(prompt(.exitNext)).title, "Your stop is next")
        XCTAssertEqual(WristNotification(prompt(.arrive)).title, "Arrived")
        XCTAssertEqual(WristNotification(prompt(.offRoute)).title, "Off the route")
    }

    func testRemindersForAWatchThatRecordsByItself() {
        let pause = WristNotification(watchReminderFor: .paused(.planned("On the LF ferry")))
        XCTAssertEqual(pause?.title, "Pause your watch")
        XCTAssertEqual(pause?.body, "On the LF ferry. Pause the recording on your watch.")
        XCTAssertEqual(WristNotification(watchReminderFor: .resumed)?.title, "Resume your watch")
        XCTAssertEqual(WristNotification(watchReminderFor: .finished)?.title, "Stop your watch")
        // The watch's own auto-pause handles a red light; the start is the rider's own doing.
        XCTAssertNil(WristNotification(watchReminderFor: .paused(.stopped)))
        XCTAssertNil(WristNotification(watchReminderFor: .started))
    }

    func testHaptics() {
        XCTAssertEqual(WristHaptic(prompt(.now, .left)), .left)
        XCTAssertEqual(WristHaptic(prompt(.approach, .right)), .right)
        XCTAssertEqual(WristHaptic(prompt(.now, .straight)), .straight)
        XCTAssertEqual(WristHaptic(prompt(.board)), .attention)
        XCTAssertEqual(WristHaptic(prompt(.exitNext, .left)), .attention)
        XCTAssertEqual(WristHaptic(prompt(.arrive)), .success)
    }

    func testWatchUpdateRoundTrip() throws {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var recorder = RideRecorder(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        var last: (status: GuidanceStatus, prompts: [GuidancePrompt])?
        // Ride until the turn is announced; that update carries the tap.
        for position in SyntheticTrip.path([(0, 0), (420, 0)], spacing: 5) {
            last = guide.update(position: position, time: time)
            _ = recorder.add(LocationSample(coordinate: position, time: time))
            time += 1
            if last?.prompts.contains(where: { $0.kind == .approach }) == true { break }
        }
        let result = try XCTUnwrap(last)
        XCTAssertEqual(result.prompts.map(\.kind), [.approach])
        let update = WatchUpdate(status: result.status, prompt: result.prompts.first, recorder: recorder)
        XCTAssertEqual(update.headline, "Turn left onto The Embarcadero")
        XCTAssertEqual(update.side, .left)
        XCTAssertEqual(update.haptic, .left)
        XCTAssertTrue(update.isRecording)
        XCTAssertNil(update.pausedReason)
        XCTAssertEqual(update.rideSummary, "0.3 mi · 1 min riding")

        let data = try update.encoded()
        XCTAssertEqual(try WatchUpdate(data: data), update)
        XCTAssertLessThan(data.count, 400, "small enough to send often")

        // No tap without a new prompt; paused state carries its reason.
        for position in SyntheticTrip.path([(405, 0), (600, 0), (600, 400)], spacing: 5) {
            last = guide.update(position: position, time: time)
            _ = recorder.add(LocationSample(coordinate: position, time: time))
            time += 1
        }
        let atFerry = WatchUpdate(status: try XCTUnwrap(last).status, recorder: recorder)
        XCTAssertNil(atFerry.haptic)
        XCTAssertFalse(atFerry.isRecording)
        XCTAssertEqual(atFerry.pausedReason, "Waiting for the LF ferry")
        XCTAssertEqual(atFerry.headline, "Board the LF ferry to Larkspur")
    }

    private final class RecordingPlayer: HapticPlayer, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [HapticPulse] = []
        var pulses: [HapticPulse] {
            lock.lock()
            defer { lock.unlock() }
            return recorded
        }

        func play(_ pulse: HapticPulse) {
            lock.lock()
            recorded.append(pulse)
            lock.unlock()
        }
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        var all: [String] {
            lock.lock()
            defer { lock.unlock() }
            return lines
        }

        func add(_ line: String) {
            lock.lock()
            lines.append(line)
            lock.unlock()
        }
    }

    func testLeftAndRightCanBeToldApartOnTheWrist() {
        let left = TurnHaptics.pattern(for: .left), right = TurnHaptics.pattern(for: .right)
        XCTAssertEqual(left.count, 6)
        XCTAssertEqual(right.count, 6)
        // Left comes in pairs with a gap between them, right is an even run.
        XCTAssertEqual(left.map(\.delay), [0, 0.15, 0.45, 0.15, 0.45, 0.15])
        XCTAssertEqual(Set(right.dropFirst().map(\.delay)), [0.3])
        XCTAssertNotEqual(left, right)
        XCTAssertEqual(TurnHaptics.pattern(for: .straight).map(\.pulse), [.strong])
        XCTAssertEqual(TurnHaptics.pattern(for: .attention).map(\.pulse), [.strong, .strong])
        XCTAssertEqual(TurnHaptics.pattern(for: .success).map(\.pulse), [.success])
        // Every pattern is over well before the next announcement can come.
        for haptic in [WristHaptic.left, .right, .straight, .attention, .success] {
            XCTAssertLessThan(TurnHaptics.pattern(for: haptic).reduce(0) { $0 + $1.delay }, 2)
        }
    }

    func testPlayingAPatternGoesThroughThePlayerAndIsLogged() async {
        let player = RecordingPlayer()
        let lines = Lines()
        let haptics = TurnHaptics(player: player) { haptic, id in lines.add(TurnHaptics.logLine(haptic, promptID: id)) }
        await haptics.play(.left, promptID: "leg0-m1-approach")
        await haptics.play(.success)
        XCTAssertEqual(player.pulses, [.tap, .tap, .tap, .tap, .tap, .tap, .success])
        XCTAssertEqual(lines.all, ["haptic left prompt=leg0-m1-approach", "haptic success prompt=-"])
    }

    func testEveryPromptOfATripGetsTheRightTaps() async {
        // The whole made-up trip: which pattern the watch plays for each announcement.
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        var played: [String] = []
        for corners in [SyntheticTrip.bikeCorners, SyntheticTrip.ferryCorners, SyntheticTrip.busCorners, SyntheticTrip.walkCorners] {
            for position in SyntheticTrip.path(corners, spacing: 5) {
                let result = guide.update(position: position, time: time)
                for prompt in result.prompts {
                    let update = WatchUpdate(status: result.status, prompt: prompt)
                    if let haptic = update.haptic { played.append(TurnHaptics.logLine(haptic, promptID: update.promptID)) }
                }
                time += 1
            }
        }
        XCTAssertEqual(played, [
            "haptic straight prompt=leg0-m0-now",
            "haptic left prompt=leg0-m1-approach",
            "haptic left prompt=leg0-m1-now",
            "haptic attention prompt=leg1-board",
            "haptic attention prompt=leg1-exit",
            "haptic attention prompt=leg2-board",
            "haptic attention prompt=leg2-exit",
            "haptic straight prompt=leg3-m0-now",
            "haptic right prompt=leg3-m1-now",
            "haptic success prompt=arrive",
        ])
    }

    func testWatchUpdateCarriesArrivalAndEnd() throws {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        let result = guide.update(position: SyntheticTrip.origin, time: SyntheticTrip.start)
        let update = WatchUpdate(status: result.status, prompt: result.prompts.first, arrivalText: "Arrive 9:18 AM · 4 min to spare", symbolName: "arrow.up")
        let decoded = try WatchUpdate(data: try update.encoded())
        XCTAssertEqual(decoded, update)
        XCTAssertEqual(decoded.arrivalText, "Arrive 9:18 AM · 4 min to spare")
        XCTAssertEqual(decoded.promptID, "leg0-m0-now")
        XCTAssertEqual(decoded.symbolName, "arrow.up")
        XCTAssertTrue(decoded.isNavigating)
        XCTAssertFalse(try WatchUpdate(data: try WatchUpdate.ended.encoded()).isNavigating)
    }

    func testCourseForTheBikeLeg() throws {
        let courses = CourseExport.courses(for: SyntheticTrip.itinerary)
        XCTAssertEqual(courses.count, 1, "one bike leg")
        let course = try XCTUnwrap(courses.first)
        XCTAssertEqual(course.name, "Home to Ferry Terminal")
        XCTAssertEqual(course.fileName, "home-to-ferry-terminal.gpx")
        XCTAssertEqual(course.distance, 1000, accuracy: 2)
        XCTAssertEqual(course.gpx.components(separatedBy: "<trkpt ").count - 1, SyntheticTrip.itinerary.legs[0].coordinates.count)
        XCTAssertEqual(course.gpx.components(separatedBy: "<wpt ").count - 1, 1, "the turn; not the start")
        XCTAssertTrue(course.gpx.contains("<name>Turn left onto The Embarcadero</name><type>Left</type>"))
        XCTAssertFalse(course.gpx.contains("<time>"), "a course has no times")

        XCTAssertEqual(CourseExport.courses(for: SyntheticTrip.itinerary, modes: [.bicycle, .walk]).map(\.name),
                       ["Home to Ferry Terminal", "Main St & 1st Ave to Office"])
        XCTAssertEqual(CourseExport.courses(for: SyntheticTrip.itinerary, originName: "My place").first?.name, "My place to Ferry Terminal")
    }

    func testCoursesFromACapturedSample() throws {
        let itinerary = try Samples.plan("plan-bike-transit.json").itineraries[0]
        let courses = CourseExport.courses(for: itinerary)
        XCTAssertEqual(courses.count, 4)
        XCTAssertEqual(courses.first?.name, "Stern Grove to 19th Ave & Sloat Blvd")
        XCTAssertEqual(courses.last?.name, "Hayward Park Caltrain Station Southbound to 1825 South Grant Street, San Mateo")
        XCTAssertEqual(courses.last?.fileName, "hayward-park-caltrain-station-southbound-to-1825-south-grant.gpx")
        XCTAssertEqual(CourseExport.fileName("  ¿¡ "), "course.gpx")
        XCTAssertEqual(CourseExport.pointType(.uTurn), "U-Turn")
    }
}
