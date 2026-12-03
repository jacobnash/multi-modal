import BayTripKit
import Foundation

/// Which way a turn goes, for an arrow on screen and a tap pattern on the wrist.
public enum TurnSide: String, Codable, Equatable, Sendable {
    case left, right, straight, uTurn, other
}

/// One instruction on a walk, bike or drive leg.
public struct Maneuver: Equatable, Sendable {
    /// "Turn left onto Sloat Boulevard"
    public let instruction: String
    public let side: TurnSide
    public let coordinate: Coordinate
    /// Metres from the start of the leg.
    public let distanceAlong: Double
    /// Name of an SF Symbol.
    public var symbolName: String {
        switch side {
        case .left: return "arrow.turn.up.left"
        case .right: return "arrow.turn.up.right"
        case .straight: return "arrow.up"
        case .uTurn: return "arrow.uturn.down"
        case .other: return "arrow.triangle.turn.up.right.circle"
        }
    }
}

/// Words for the steps OpenTripPlanner returns with walk, bike and car legs.
public enum StepInstruction {
    /// Names OpenTripPlanner gives to ways without a name.
    static let genericNames: Set<String> = [
        "path", "pathway", "sidewalk", "steps", "service road", "parking aisle", "bike path", "bike lane", "road",
        "track", "footbridge", "underpass", "alley", "ramp", "link", "open area", "platform", "corridor", "crossing",
    ]

    static let parkingLot = "the parking lot"

    /// "Sloat Boulevard", or "the path" for ways without a name of their own.
    public static func wayName(_ streetName: String?) -> String? {
        guard let name = streetName?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        switch name.lowercased() {
        case "parking aisle": return parkingLot
        case "pathway": return "the path"
        case let generic where genericNames.contains(generic): return "the \(generic)"
        default: return name
        }
    }

    public static func side(_ relativeDirection: String?) -> TurnSide {
        switch relativeDirection {
        case "LEFT", "SLIGHTLY_LEFT", "HARD_LEFT": return .left
        case "RIGHT", "SLIGHTLY_RIGHT", "HARD_RIGHT": return .right
        case "CONTINUE", "DEPART": return .straight
        case "UTURN_LEFT", "UTURN_RIGHT": return .uTurn
        default: return .other
        }
    }

    /// "Turn left onto Sloat Boulevard", "Head south on the steps", "Bear left onto the path".
    public static func text(_ step: Step) -> String {
        let way = wayName(step.streetName)
        // One turns into a parking lot and rides through it, not onto it.
        func onto(_ verb: String) -> String { way.map { "\(verb) \($0 == parkingLot ? "into" : "onto") \($0)" } ?? verb }
        switch step.relativeDirection {
        case "DEPART":
            let heading = step.absoluteDirection.map { " " + $0.lowercased() } ?? ""
            return "Head\(heading)" + (way.map { " \($0 == parkingLot ? "through" : "on") \($0)" } ?? "")
        case "LEFT": return onto("Turn left")
        case "RIGHT": return onto("Turn right")
        case "SLIGHTLY_LEFT": return onto("Bear left")
        case "SLIGHTLY_RIGHT": return onto("Bear right")
        case "HARD_LEFT": return onto("Turn sharp left")
        case "HARD_RIGHT": return onto("Turn sharp right")
        case "UTURN_LEFT", "UTURN_RIGHT": return onto("Make a U-turn")
        case "CIRCLE_CLOCKWISE", "CIRCLE_COUNTERCLOCKWISE":
            return way.map { "At the roundabout, take the exit onto \($0)" } ?? "Go around the roundabout"
        case "ELEVATOR": return way.map { "Take the elevator to \($0)" } ?? "Take the elevator"
        case "ENTER_STATION": return way.map { "Enter the station at \($0)" } ?? "Enter the station"
        case "EXIT_STATION": return way.map { "Leave the station at \($0)" } ?? "Leave the station"
        case "FOLLOW_SIGNS": return way.map { "Follow the signs to \($0)" } ?? "Follow the signs"
        default: return way.map { "Continue on \($0)" } ?? "Continue"
        }
    }

    /// The same instruction as it reads after "In 500 ft, ": "turn left onto Sloat Boulevard".
    public static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    /// The steps of a leg placed along its line. Steps without a position are left out.
    public static func maneuvers(for leg: Leg, line: RouteLine) -> [Maneuver] {
        var along = 0.0
        var result: [Maneuver] = []
        for step in leg.steps ?? [] {
            guard let lat = step.lat, let lon = step.lon else { continue }
            let coordinate = Coordinate(lat: lat, lon: lon)
            // Steps come in travel order, so each one is at or after the one before.
            along = line.project(coordinate, minimumAlong: along).distanceAlong
            result.append(Maneuver(instruction: text(step), side: side(step.relativeDirection), coordinate: coordinate, distanceAlong: along))
        }
        return result
    }

    /// The step list of a leg for display: instruction and how far that step goes.
    public static func list(for leg: Leg, units: DistanceUnits) -> [(instruction: String, distance: String?)] {
        (leg.steps ?? []).map { step in
            (text(step), step.distance.map { Formatting.distance($0, units: units) })
        }
    }
}
