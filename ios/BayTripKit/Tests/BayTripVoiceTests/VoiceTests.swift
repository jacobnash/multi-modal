import BayTripFixtures
import BayTripGuidance
import BayTripKit
import BayTripRecording
import XCTest
@testable import BayTripVoice

final class VoiceTests: XCTestCase {
    func testSpeakableExpandsAbbreviations() {
        XCTAssertEqual(Speech.speakable("In 650 ft, turn left onto Sloat Blvd"), "In 650 feet, turn left onto Sloat Boulevard")
        XCTAssertEqual(Speech.speakable("Board the 28 to Daly City BART at 19th Ave & Sloat Blvd. Leaves 8:49 AM."),
                       "Board the 28 to Daly City BART at 19th Avenue and Sloat Boulevard. Leaves 8:49 AM.")
        XCTAssertEqual(Speech.speakable("Get off at the next stop: Main St & 1st Ave"), "Get off at the next stop: Main Street and 1st Avenue")
        XCTAssertEqual(Speech.speakable("Turn right onto De Haro St."), "Turn right onto De Haro Street.")
        XCTAssertEqual(Speech.speakable("Turn left onto St Francis Blvd"), "Turn left onto Saint Francis Boulevard")
        XCTAssertEqual(Speech.speakable("0.6 mi · 3 min riding"), "0.6 miles, 3 minutes riding")
        XCTAssertEqual(Speech.speakable("1 mi · 1 min"), "1 mile, 1 minute")
        XCTAssertEqual(Speech.speakable("450 m from the route"), "450 metres from the route")
        XCTAssertEqual(Speech.speakable("1 h 5 min"), "1 hour 5 minutes")
        XCTAssertEqual(Speech.speakable("Head south on the steps"), "Head south on the steps")
        XCTAssertEqual(Speech.speakable("Leaves 8:40 AM"), "Leaves 8:40 AM")
    }

    func testEverySpokenPromptOfATripIsFreeOfAbbreviations() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        var spoken: [String] = []
        for corners in [SyntheticTrip.bikeCorners, SyntheticTrip.ferryCorners, SyntheticTrip.busCorners, SyntheticTrip.walkCorners] {
            for position in SyntheticTrip.path(corners, spacing: 5) {
                spoken += guide.update(position: position, time: time).prompts.map(Speech.text)
                time += 1
            }
        }
        XCTAssertEqual(spoken.count, 10)
        XCTAssertEqual(spoken[1], "In 650 feet, turn left onto The Embarcadero")
        XCTAssertEqual(spoken[6], "Get off at the next stop: Main Street and 1st Avenue")
        for text in spoken {
            for word in text.split(separator: " ") {
                XCTAssertFalse(["ft", "ft,", "mi", "St", "Ave", "&", "·"].contains(String(word)), text)
            }
        }
    }

    func testRecorderEventsAsSpeech() {
        XCTAssertEqual(Speech.text(for: .started), "Recording your ride.")
        XCTAssertEqual(Speech.text(for: .paused(.planned("On the LF ferry"))), "On the LF ferry. Ride paused.")
        XCTAssertEqual(Speech.text(for: .resumed), "Ride resumed.")
        XCTAssertEqual(Speech.text(for: .finished), "Ride saved.")
        XCTAssertNil(Speech.text(for: .paused(.stopped)), "nobody wants to hear about every red light")
        XCTAssertEqual(Speech.text(for: .paused(.tooFast)), "This is too fast for a bike. Ride paused.")
    }

    func testAnswersWhileRidingToTheFerry() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var recorder = RideRecorder(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        XCTAssertEqual(VoiceAnswers.rideStatus(recorder, units: .imperial), "The ride has not started yet.")
        var status = guide.update(position: SyntheticTrip.origin, time: time).status
        XCTAssertEqual(VoiceAnswers.nextTurn(status, units: .imperial), "Head east on Market Street now.")

        for position in SyntheticTrip.path([(0, 0), (300, 0)], spacing: 5) {
            status = guide.update(position: position, time: time).status
            _ = recorder.add(LocationSample(coordinate: position, time: time))
            time += 1
        }
        XCTAssertEqual(VoiceAnswers.nextTurn(status, units: .imperial), "In 1000 feet, turn left onto The Embarcadero.")
        XCTAssertEqual(VoiceAnswers.nextTurn(status, units: .metric), "In 300 metres, turn left onto The Embarcadero.")
        XCTAssertEqual(VoiceAnswers.distanceToTransit(guide, units: .imperial), "Ferry Terminal is 0.4 miles away. The LF ferry leaves at 8:40 AM.")
        XCTAssertEqual(VoiceAnswers.nextDeparture(SyntheticTrip.itinerary, now: time), "The LF ferry leaves Ferry Terminal at 8:40 AM, in 8 minutes.")
        XCTAssertEqual(VoiceAnswers.rideStatus(recorder, units: .imperial), "Recording. 1000 feet, 1 minute riding.")

        // Off the route.
        status = guide.update(position: SyntheticTrip.point(east: 320, north: -150), time: time).status
        XCTAssertEqual(VoiceAnswers.nextTurn(status, units: .imperial), "You are 500 feet from the route.")
    }

    func testAnswersOnTheFerryAndAfter() {
        var guide = TripGuide(itinerary: SyntheticTrip.itinerary)
        var recorder = RideRecorder(itinerary: SyntheticTrip.itinerary)
        var time = SyntheticTrip.start
        var status: GuidanceStatus?
        func go(_ corners: [(Double, Double)], _ speed: Double) {
            for position in SyntheticTrip.path(corners, spacing: speed) {
                status = guide.update(position: position, time: time).status
                _ = recorder.add(LocationSample(coordinate: position, time: time))
                time += 1
            }
        }
        go(SyntheticTrip.bikeCorners, 5)
        XCTAssertEqual(VoiceAnswers.nextTurn(status!, units: .imperial), "Board the LF ferry to Larkspur. Leaves 8:40 AM.")
        XCTAssertEqual(VoiceAnswers.distanceToTransit(guide, units: .imperial), "There is no stop ahead on this part of the trip.")
        XCTAssertEqual(VoiceAnswers.rideStatus(recorder, units: .imperial), "Paused: waiting for the LF ferry. 0.6 miles, 3 minutes riding so far.")

        go([(600, 400), (600, 4000)], 10)
        XCTAssertEqual(VoiceAnswers.nextTurn(status!, units: .imperial), "Get off at the next stop: North Landing. Arrives 9:00 AM.")
        XCTAssertEqual(VoiceAnswers.nextDeparture(SyntheticTrip.itinerary, fromLeg: 1, now: SyntheticTrip.start + 1500), "The 30 leaves North Landing at 9:05 AM, in 10 minutes.")
        XCTAssertEqual(VoiceAnswers.nextDeparture(SyntheticTrip.itinerary, now: SyntheticTrip.start + 2099), "The 30 leaves North Landing at 9:05 AM, in less than a minute.")
        XCTAssertEqual(VoiceAnswers.nextDeparture(SyntheticTrip.itinerary, now: SyntheticTrip.start + 2200), "There are no more departures on this trip.")

        go([(600, 4000), (600, 8400)], 10)
        go(SyntheticTrip.busCorners, 8)
        go(SyntheticTrip.walkCorners, 1.4)
        XCTAssertEqual(VoiceAnswers.nextTurn(status!, units: .imperial), "You have arrived at Office.")
        XCTAssertEqual(VoiceAnswers.distanceToTransit(guide, units: .imperial), "You have arrived.")
        XCTAssertEqual(VoiceAnswers.rideStatus(recorder, units: .imperial), "Ride finished. 0.6 miles, 3 minutes riding.")
    }

    func testQuestionsHavePhrases() {
        XCTAssertEqual(VoiceQuestion.allCases.count, 4)
        for question in VoiceQuestion.allCases {
            XCTAssertFalse(question.phrases.isEmpty)
        }
        XCTAssertTrue(VoiceQuestion.distanceToTransit.phrases.contains("How far to the ferry"))
    }
}
