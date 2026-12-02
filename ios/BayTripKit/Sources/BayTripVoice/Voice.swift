import BayTripGuidance
import BayTripKit
import BayTripRecording
import Foundation

// What the app says out loud and what it answers when asked. The app speaks these with the
// system voice and offers the questions to Siri as App Intents.

public enum Speech {
    static let abbreviations: [String: String] = [
        "St": "Street", "Ave": "Avenue", "Blvd": "Boulevard", "Dr": "Drive", "Rd": "Road", "Ln": "Lane", "Ct": "Court",
        "Pl": "Place", "Hwy": "Highway", "Pkwy": "Parkway", "Ter": "Terrace", "Sq": "Square", "Expy": "Expressway",
        "ft": "feet", "mi": "miles", "km": "kilometres", "m": "metres", "min": "minutes", "h": "hours", "&": "and",
    ]

    /// Text as it should be spoken: "19th Ave & Sloat Blvd" becomes "19th Avenue and Sloat Boulevard",
    /// "In 650 ft" becomes "In 650 feet".
    public static func speakable(_ text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var result: [String] = []
        for (index, word) in words.enumerated() {
            // Keep punctuation that is attached to the word.
            var core = word
            var trailing = ""
            while let last = core.last, ",.:;)".contains(last) {
                trailing = String(last) + trailing
                core.removeLast()
            }
            // "St" before a name is "Saint" ("St Francis"); after one it is "Street".
            if core == "St", index + 1 < words.count, index == 0 || result.last.map({ $0.hasSuffix(",") || $0.lowercased() == "onto" || $0.lowercased() == "on" || $0.lowercased() == "to" }) == true {
                result.append("Saint" + trailing)
                continue
            }
            // "1.0 mi" is "1.0 miles", but "1 min" and "1 stop" stay singular where that reads right.
            if core == "min" || core == "h" || core == "mi", index > 0, words[index - 1] == "1" {
                result.append((core == "min" ? "minute" : core == "h" ? "hour" : "mile") + trailing)
                continue
            }
            // Unit letters only count after a number ("450 m"), never as a word of their own.
            if core == "m" || core == "h", !(index > 0 && Double(words[index - 1]) != nil) {
                result.append(word)
                continue
            }
            result.append((abbreviations[core] ?? core) + trailing)
        }
        return result.joined(separator: " ").replacingOccurrences(of: " · ", with: ", ")
    }

    /// A prompt from the guide as it is spoken.
    public static func text(for prompt: GuidancePrompt) -> String {
        speakable(prompt.text)
    }

    /// What is said when the recording pauses or resumes by itself.
    public static func text(for event: RecorderEvent) -> String? {
        switch event {
        case .started: return "Recording your ride."
        case .paused(.planned(let what)): return speakable("\(what). Ride paused.")
        case .paused(.tooFast): return "This is too fast for a bike. Ride paused."
        case .paused(.stopped): return nil
        case .resumed: return "Ride resumed."
        case .finished: return "Ride saved."
        }
    }
}

/// The questions the app answers by voice. Each one becomes an App Intent in the app.
public enum VoiceQuestion: String, CaseIterable, Sendable {
    case nextTurn, distanceToTransit, nextDeparture, rideStatus

    /// Phrases to register with Siri; "\(appName)" is filled in by the system.
    public var phrases: [String] {
        switch self {
        case .nextTurn: return ["What's my next turn", "Where do I go next"]
        case .distanceToTransit: return ["How far to the ferry", "How far to my stop", "How far to the station"]
        case .nextDeparture: return ["When does my ride leave", "When is my next departure"]
        case .rideStatus: return ["How far have I ridden", "Is my ride recording"]
        }
    }
}

public enum VoiceAnswers {
    /// "In 650 feet, turn left onto The Embarcadero."
    public static func nextTurn(_ status: GuidanceStatus, units: DistanceUnits) -> String {
        switch status.phase {
        case .arrived, .waitingToBoard, .riding:
            return Speech.speakable(status.detail.isEmpty ? "\(status.headline)." : "\(status.headline). \(status.detail).")
        case .street:
            if status.isOffRoute { return Speech.speakable("You are \(status.detail).") }
            guard let distance = status.distanceToNext, distance > 20 else { return Speech.speakable("\(status.headline) now.") }
            return Speech.speakable("In \(Formatting.distance(distance, units: units)), \(StepInstruction.lowercasedFirst(status.headline)).")
        }
    }

    /// "The ferry terminal is 800 feet away. The LF ferry leaves at 8:40 AM."
    public static func distanceToTransit(_ guide: TripGuide, units: DistanceUnits) -> String {
        guard let next = guide.distanceToNextTransit() else {
            return guide.hasArrived ? "You have arrived." : "There is no stop ahead on this part of the trip."
        }
        let stop = PlacePresentation.name(next.leg.from, fallback: "Your stop")
        let vehicle = TripGuide.vehicleName(LegPresentation(next.leg))
        let leaves = "\(vehicle.prefix(1).uppercased())\(vehicle.dropFirst()) leaves at \(Formatting.clockTime(next.leg.startDate))."
        return Speech.speakable("\(stop) is \(Formatting.distance(next.meters, units: units)) away. \(leaves)")
    }

    /// "The 28 leaves 19th Avenue and Sloat Boulevard at 8:49 AM, in 9 minutes."
    public static func nextDeparture(_ itinerary: Itinerary, fromLeg legIndex: Int = 0, now: Date) -> String {
        guard let leg = itinerary.legs.dropFirst(legIndex).first(where: { $0.isTransit && $0.startDate > now }) else {
            return "There are no more departures on this trip."
        }
        let vehicle = TripGuide.vehicleName(LegPresentation(leg))
        let minutes = Int((leg.startDate.timeIntervalSince(now) / 60).rounded(.down))
        let wait = minutes < 1 ? "in less than a minute" : minutes == 1 ? "in 1 minute" : "in \(minutes) minutes"
        let live = LegPresentation(leg).liveDepartureStatus.map { ", \($0)" } ?? ""
        return Speech.speakable("\(vehicle.prefix(1).uppercased())\(vehicle.dropFirst()) leaves \(PlacePresentation.name(leg.from, fallback: "the stop")) at \(Formatting.clockTime(leg.startDate)), \(wait)\(live).")
    }

    /// "Recording. 0.6 miles, 3 minutes riding."
    public static func rideStatus(_ recorder: RideRecorder, units: DistanceUnits) -> String {
        let summary = Speech.speakable(recorder.summaryText(units: units))
        switch recorder.state {
        case .waiting: return "The ride has not started yet."
        case .recording: return "Recording. \(summary)."
        case .paused(let reason): return Speech.speakable("Paused: \(StepInstruction.lowercasedFirst(reason.text)). \(summary) so far.")
        case .finished: return "Ride finished. \(summary)."
        }
    }
}
