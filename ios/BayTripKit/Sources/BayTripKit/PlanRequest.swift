import Foundation

/// A place to plan from or to.
public struct TripPlace: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var coordinate: Coordinate

    public init(name: String, coordinate: Coordinate) {
        self.name = name
        self.coordinate = coordinate
    }

    public init(name: String, lat: Double, lon: Double) {
        self.init(name: name, coordinate: Coordinate(lat: lat, lon: lon))
    }

    /// `"Name::lat,lon"`, the form the router expects. The name is echoed back
    /// as the name of the first or last place of the trip.
    public var placeString: String {
        "\(TripPlace.sanitized(name))::\(coordinate.lat),\(coordinate.lon)"
    }

    /// `::` separates the name from the coordinates, so it must not be part of a name.
    static func sanitized(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "::", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Place" : cleaned
    }
}

public enum TripTime: Equatable, Sendable {
    case leaveNow
    case leaveAt(Date)
    case arriveBy(Date)
}

public struct TransportModeInput: Codable, Equatable, Hashable, Sendable {
    public var mode: String
    public var qualifier: String?

    public init(mode: String, qualifier: String? = nil) {
        self.mode = mode
        self.qualifier = qualifier
    }
}

public struct TriangleInput: Codable, Equatable, Sendable {
    public var safetyFactor: Double
    public var slopeFactor: Double
    public var timeFactor: Double

    public init(safetyFactor: Double, slopeFactor: Double, timeFactor: Double) {
        self.safetyFactor = safetyFactor
        self.slopeFactor = slopeFactor
        self.timeFactor = timeFactor
    }

    /// The triangle the web UI uses for an e-bike: safety still matters, hills barely.
    public static let ebike = TriangleInput(safetyFactor: 0.5, slopeFactor: 0.1, timeFactor: 0.4)
}

public struct BannedInput: Codable, Equatable, Sendable {
    /// Comma separated agency ids.
    public var agencies: String

    public init(agencies: String) {
        self.agencies = agencies
    }
}

/// The variables of the plan query. Optional values that are `nil` are left out of the request.
public struct PlanVariables: Codable, Equatable, Sendable {
    public var fromPlace: String
    public var toPlace: String
    /// `YYYY-MM-DD` in the planner's time zone.
    public var date: String
    /// `HH:mm:ss` in the planner's time zone.
    public var time: String
    public var arriveBy: Bool
    public var numItineraries: Int
    public var modes: [TransportModeInput]
    public var bikeSpeed: Double?
    public var optimize: String?
    public var triangle: TriangleInput?
    public var banned: BannedInput?
    public var allowedVehicleRentalNetworks: [String]?
    public var walkSpeed: Double?
    public var walkReluctance: Double?
    public var wheelchair: Bool?
    public var pageCursor: String?
}

public enum PlanRequestBuilder {
    /// The planner's time zone (`TIMEZONE` in `.env`).
    public static let timeZone = TimeZone(identifier: "America/Los_Angeles")!
    public static let defaultNumItineraries = 5

    /// `transportModes` for the rider's settings, see "Mode combinations" in docs/API.md.
    public static func modes(for settings: RiderSettings) -> [TransportModeInput] {
        let transit = TransitMode.allCases
            .filter { settings.transitModes.contains($0) }
            .map { TransportModeInput(mode: $0.rawValue) }
        if settings.ownBike {
            return [TransportModeInput(mode: "BICYCLE")] + transit
        }
        if settings.usesBayWheels {
            return [TransportModeInput(mode: "BICYCLE", qualifier: "RENT"), TransportModeInput(mode: "WALK")] + transit
        }
        return [TransportModeInput(mode: "WALK")] + transit
    }

    /// Comma separated ids of the switched-off operators, in the order of `operators`.
    /// Ids that are not in the list follow in alphabetical order.
    public static func bannedAgencies(for settings: RiderSettings, operators: [OperatorFilter]) -> String? {
        let known = operators.map(\.id).filter { settings.bannedOperatorIDs.contains($0) }
        let unknown = settings.bannedOperatorIDs.subtracting(known).sorted()
        let all = known + unknown
        return all.isEmpty ? nil : all.joined(separator: ",")
    }

    /// `("2026-12-03", "08:30:00")` for a moment, in the planner's time zone.
    public static func dateAndTime(_ date: Date, timeZone: TimeZone = PlanRequestBuilder.timeZone) -> (date: String, time: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?, _ width: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return ("\(pad(c.year, 4))-\(pad(c.month, 2))-\(pad(c.day, 2))", "\(pad(c.hour, 2)):\(pad(c.minute, 2)):\(pad(c.second, 2))")
    }

    /// The variables of the plan query for a trip.
    ///
    /// - Parameters:
    ///   - operators: the operators that can be switched off, to keep the banned ids in a stable order.
    ///   - now: the current time, used for "leave now".
    ///   - legSwap: set to re-plan with one part of the trip changed.
    public static func variables(
        from origin: TripPlace,
        to destination: TripPlace,
        time: TripTime,
        settings: RiderSettings,
        operators: [OperatorFilter] = [],
        now: Date = Date(),
        numItineraries: Int = PlanRequestBuilder.defaultNumItineraries,
        legSwap: LegSwap? = nil
    ) -> PlanVariables {
        let moment: Date
        let arriveBy: Bool
        switch time {
        case .leaveNow: (moment, arriveBy) = (now, false)
        case .leaveAt(let date): (moment, arriveBy) = (date, false)
        case .arriveBy(let date): (moment, arriveBy) = (date, true)
        }
        let (dateString, timeString) = dateAndTime(moment)

        var variables = PlanVariables(
            fromPlace: origin.placeString,
            toPlace: destination.placeString,
            date: dateString,
            time: timeString,
            arriveBy: arriveBy,
            numItineraries: numItineraries,
            modes: modes(for: settings)
        )
        if settings.ownBike {
            // Speed and routing preference apply to the rider's own bike only, rented bikes are not affected.
            variables.bikeSpeed = settings.bikeSpeed
            switch settings.bikeType {
            case .regular:
                variables.optimize = "GREENWAYS"
            case .ebike:
                variables.optimize = "TRIANGLE"
                variables.triangle = .ebike
            }
        } else if settings.usesBayWheels {
            variables.allowedVehicleRentalNetworks = [RiderSettings.bayWheelsNetwork]
        }
        if let agencies = bannedAgencies(for: settings, operators: operators) {
            variables.banned = BannedInput(agencies: agencies)
        }
        variables.walkSpeed = settings.walkSpeed
        if settings.avoidWalking { variables.walkReluctance = RiderSettings.avoidWalkingReluctance }
        if settings.wheelchair { variables.wheelchair = true }
        variables.pageCursor = legSwap?.pageCursor
        return variables
    }
}
