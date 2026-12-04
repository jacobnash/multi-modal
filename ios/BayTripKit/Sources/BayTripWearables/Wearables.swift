import BayTripGuidance
import BayTripKit
import BayTripRecording
import Foundation

// Getting guidance onto a wrist. Three ways, from least to most integrated:
//  1. notifications, which any watch that mirrors phone notifications shows (Garmin, Apple Watch);
//  2. a course file for watches that follow a route by themselves (Garmin);
//  3. updates for a companion Apple Watch app.

/// A notification for a watch to mirror. The app hands it to UserNotifications.
public struct WristNotification: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let body: String
    /// Should break through a Focus: turns and stops are useless when they arrive late.
    public let isTimeSensitive: Bool

    /// Bike turns are announced early by the guide; a notification takes a second or two to reach a watch.
    public init(_ prompt: GuidancePrompt) {
        id = prompt.id
        body = prompt.text
        isTimeSensitive = true
        switch prompt.kind {
        case .approach: title = prompt.side == .left ? "← Coming up" : prompt.side == .right ? "→ Coming up" : "Coming up"
        case .now: title = prompt.side == .left ? "← Now" : prompt.side == .right ? "→ Now" : "Now"
        case .board: title = "Board"
        case .exitNext: title = "Your stop is next"
        case .arrive: title = "Arrived"
        case .offRoute: title = "Off the route"
        }
    }

    /// For riders who record on a watch this app can not control (a Garmin): tells them when to
    /// pause and resume it by hand. `nil` for events that need no action on the watch.
    public init?(watchReminderFor event: RecorderEvent) {
        isTimeSensitive = true
        switch event {
        case .paused(.planned(let what)):
            id = "watch-pause"
            title = "Pause your watch"
            body = "\(what). Pause the recording on your watch."
        case .resumed:
            id = "watch-resume"
            title = "Resume your watch"
            body = "You are riding again. Resume the recording on your watch."
        case .finished:
            id = "watch-stop"
            title = "Stop your watch"
            body = "You have arrived. Stop and save the recording on your watch."
        default:
            return nil
        }
    }
}

/// What the wrist should feel. A companion watch app maps these to its haptic types.
public enum WristHaptic: String, Codable, Equatable, Sendable {
    case left, right, straight, attention, success

    public init(_ prompt: GuidancePrompt) {
        switch (prompt.kind, prompt.side) {
        case (.arrive, _): self = .success
        case (.board, _), (.exitNext, _), (.offRoute, _): self = .attention
        case (_, .left): self = .left
        case (_, .right): self = .right
        case (_, .straight): self = .straight
        default: self = .attention
        }
    }
}

/// The state a companion Apple Watch app shows. Sent as a small JSON message.
public struct WatchUpdate: Codable, Equatable, Sendable {
    public var headline: String
    public var detail: String
    public var side: TurnSide
    /// Set when the wrist should be tapped with this update.
    public var haptic: WristHaptic?
    public var isRecording: Bool
    /// "On the LF ferry" while the ride is paused.
    public var pausedReason: String?
    /// "0.6 mi · 3 min riding"
    public var rideSummary: String?
    /// "Arrive 6:52 PM · 4 min to spare"
    public var arrivalText: String?
    /// The announcement this update carries, for the log: "leg0-m1-approach".
    public var promptID: String?
    /// Name of an SF Symbol for the arrow.
    public var symbolName: String?
    /// False once navigation has ended; the watch then shows its idle screen.
    public var isNavigating = true

    /// What the watch shows after navigation has ended.
    public static let ended: WatchUpdate = {
        var update = WatchUpdate(headline: "", detail: "")
        update.isNavigating = false
        return update
    }()

    public init(headline: String, detail: String, side: TurnSide = .other) {
        self.headline = headline
        self.detail = detail
        self.side = side
        isRecording = false
    }

    public init(status: GuidanceStatus, prompt: GuidancePrompt? = nil, recorder: RideRecorder? = nil, units: DistanceUnits = .imperial,
                arrivalText: String? = nil, symbolName: String? = nil) {
        headline = status.headline
        detail = status.detail
        side = status.side
        self.arrivalText = arrivalText
        self.symbolName = symbolName
        promptID = prompt?.id
        haptic = prompt.map(WristHaptic.init)
        isRecording = recorder?.state == .recording
        if case .paused(let reason)? = recorder?.state { pausedReason = reason.text }
        rideSummary = recorder.flatMap { $0.distance > 0 ? $0.summaryText(units: units) : nil }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public init(data: Data) throws {
        self = try JSONDecoder().decode(WatchUpdate.self, from: data)
    }
}

/// A leg as a course file that a watch or bike computer can follow without the phone.
public struct Course: Equatable, Sendable {
    /// "Home to Ferry Terminal"
    public let name: String
    /// "home-to-ferry-terminal.gpx"
    public let fileName: String
    public let gpx: String
    /// Metres.
    public let distance: Double
}

public enum CourseExport {
    /// One course per leg of the given modes (the bike legs by default): the line of the leg and a
    /// course point for every turn.
    public static func courses(for itinerary: Itinerary, modes: Set<LegMode> = [.bicycle], originName: String? = nil, destinationName: String? = nil) -> [Course] {
        itinerary.legs.enumerated().compactMap { index, leg in
            guard modes.contains(leg.kind), leg.coordinates.count > 1 else { return nil }
            let from = index == 0 ? (originName ?? PlacePresentation.name(leg.from, fallback: "Start")) : PlacePresentation.name(leg.from, fallback: "Start")
            let to = index == itinerary.legs.count - 1 ? (destinationName ?? PlacePresentation.name(leg.to, fallback: "Destination")) : PlacePresentation.name(leg.to, fallback: "Destination")
            let name = "\(from) to \(to)"
            let line = RouteLine(leg.coordinates)
            // The first step is "Head east ...": the rider is already there, so it is not a course point.
            let waypoints = StepInstruction.maneuvers(for: leg, line: line).dropFirst().map { maneuver in
                GPX.Waypoint(coordinate: maneuver.coordinate, name: maneuver.instruction, type: pointType(maneuver.side))
            }
            let gpx = GPX.document(name: name, activityType: "cycling", segments: [leg.coordinates.map { GPX.Point(coordinate: $0) }], waypoints: Array(waypoints))
            return Course(name: name, fileName: fileName(name), gpx: gpx, distance: line.length)
        }
    }

    static func pointType(_ side: TurnSide) -> String {
        switch side {
        case .left: return "Left"
        case .right: return "Right"
        case .straight: return "Straight"
        case .uTurn: return "U-Turn"
        case .other: return "Generic"
        }
    }

    /// A file name from a course name: lowercase letters, digits and dashes.
    static func fileName(_ name: String) -> String {
        var result = ""
        for scalar in name.lowercased().unicodeScalars {
            let isPlain = (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
            if isPlain {
                result.unicodeScalars.append(scalar)
            } else if !result.hasSuffix("-") && !result.isEmpty {
                result += "-"
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        return (result.isEmpty ? "course" : String(result.prefix(60))) + ".gpx"
    }
}
