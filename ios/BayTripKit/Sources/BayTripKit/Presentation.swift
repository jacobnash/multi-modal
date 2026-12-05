import Foundation

/// An RGB colour with components from 0 to 1.
public struct RGBColor: Equatable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Reads "005B95" or "#005b95". `nil` for anything else.
    public init?(hex: String?) {
        guard var text = hex?.trimmingCharacters(in: .whitespaces) else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.utf8.count == 6, text.allSatisfy(\.isHexDigit), let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// Relative luminance (0 dark, 1 light), to choose a readable text colour.
    public var luminance: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }

    public static let white = RGBColor(red: 1, green: 1, blue: 1)
    public static let black = RGBColor(red: 0, green: 0, blue: 0)
}

/// How a leg is shown: names, icon and colours. No UI framework needed.
public struct LegPresentation: Equatable, Sendable {
    public let leg: Leg

    public init(_ leg: Leg) {
        self.leg = leg
    }

    public var transitMode: TransitMode? { TransitMode(rawValue: leg.mode) }

    /// "Walk", "Bike", "Bay Wheels", "Drive", "Bus", "Light rail & streetcar", "Train", "BART", "Ferry", "Cable car".
    public var modeLabel: String {
        if let transitMode { return transitMode.label }
        switch leg.kind {
        case .walk: return "Walk"
        case .bicycle: return leg.isRentedBike ? "Bay Wheels" : "Bike"
        case .car: return "Drive"
        default: return leg.mode.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// Name of an SF Symbol for the leg's mode.
    public var symbolName: String {
        switch leg.kind {
        case .walk: return "figure.walk"
        case .bicycle: return "bicycle"
        case .car: return "car.fill"
        case .bus: return "bus.fill"
        case .tram: return "tram.fill"
        case .rail: return "train.side.front.car"
        case .subway: return "tram.fill.tunnel"
        case .ferry: return "ferry.fill"
        case .cableCar: return "cablecar.fill"
        case .other: return "arrow.triangle.turn.up.right.circle"
        }
    }

    /// The line's short name ("28", "Red-S"), else its long name. `nil` for street legs.
    public var routeName: String? {
        guard leg.isTransit else { return nil }
        if let short = leg.route?.shortName, !short.isEmpty { return short }
        if let long = leg.route?.longName, !long.isEmpty { return long }
        return nil
    }

    /// Text of the route badge: the route name, or the mode when the line has no name.
    public var badgeText: String { routeName ?? modeLabel }

    /// The line's colour from the feed, or a colour per mode.
    public var color: RGBColor {
        if let color = RGBColor(hex: leg.route?.color) { return color }
        switch leg.kind {
        case .walk: return RGBColor(red: 0.45, green: 0.45, blue: 0.48)
        case .bicycle: return leg.isRentedBike ? RGBColor(red: 0.80, green: 0.20, blue: 0.55) : RGBColor(red: 0.13, green: 0.59, blue: 0.33)
        case .car: return RGBColor(red: 0.35, green: 0.35, blue: 0.40)
        case .bus: return RGBColor(red: 0.0, green: 0.36, blue: 0.58)
        case .tram: return RGBColor(red: 0.0, green: 0.60, blue: 0.45)
        case .rail: return RGBColor(red: 0.55, green: 0.10, blue: 0.20)
        case .subway: return RGBColor(red: 0.0, green: 0.45, blue: 0.80)
        case .ferry: return RGBColor(red: 0.0, green: 0.55, blue: 0.70)
        case .cableCar: return RGBColor(red: 0.60, green: 0.40, blue: 0.10)
        case .other: return RGBColor(red: 0.4, green: 0.4, blue: 0.4)
        }
    }

    /// The text colour from the feed if it goes with the feed's line colour, else black or white by contrast.
    public var textColor: RGBColor {
        if RGBColor(hex: leg.route?.color) != nil, let text = RGBColor(hex: leg.route?.textColor) { return text }
        return color.luminance > 0.6 ? .black : .white
    }

    /// The operator under the name riders use ("Muni", "BART"), else the name from the feed.
    public func operatorName(operators: [OperatorFilter]) -> String? {
        guard let agency = leg.route?.agency else { return nil }
        if let known = operators.first(where: { $0.id == agency.gtfsId }) { return known.name }
        return agency.name
    }

    /// "28 to Daly City BART", "Walk to Daly City", "Ride Bay Wheels to Ferry Plaza".
    public func title(destinationName: String? = nil) -> String {
        let target = destinationName ?? leg.to.name ?? "destination"
        if leg.isTransit {
            let headsign = leg.headsign ?? leg.trip?.tripHeadsign
            return headsign.map { "\(badgeText) to \($0)" } ?? badgeText
        }
        switch leg.kind {
        case .bicycle: return leg.isRentedBike ? "Ride Bay Wheels to \(target)" : "Bike to \(target)"
        case .car: return "Drive to \(target)"
        default: return "Walk to \(target)"
        }
    }

    /// "Bus · Muni" for transit, "0.3 mi · 9 min" for street legs.
    public func subtitle(operators: [OperatorFilter], units: DistanceUnits) -> String {
        if leg.isTransit {
            var parts = [modeLabel]
            if let name = operatorName(operators: operators), name != modeLabel { parts.append(name) }
            let stops = (leg.intermediateStops?.count ?? 0) + 1
            parts.append(stops == 1 ? "1 stop" : "\(stops) stops")
            parts.append(Formatting.duration(durationSeconds))
            return parts.joined(separator: " · ")
        }
        var parts: [String] = []
        if let distance = leg.distance { parts.append(Formatting.distance(distance, units: units)) }
        parts.append(Formatting.duration(durationSeconds))
        return parts.joined(separator: " · ")
    }

    public var durationSeconds: Double { leg.duration ?? (leg.endTime - leg.startTime) / 1000 }

    /// "3 min late" when live data is applied to the departure, otherwise `nil`.
    public var liveDepartureStatus: String? {
        guard leg.isLive, let delay = leg.departureDelay else { return nil }
        return Formatting.delay(delay)
    }

    /// "6 min late" for the arrival at the stop where the rider gets off, when live.
    public var liveArrivalStatus: String? {
        guard leg.isLive, let delay = leg.arrivalDelay else { return nil }
        return Formatting.delay(delay)
    }

    /// "+6 min", "-2 min" next to a line's name; `nil` when on time or not live.
    public var delayBadge: String? {
        guard leg.isLive, let delay = leg.departureDelay else { return nil }
        let minutes = Int((delay / 60).rounded())
        return minutes == 0 ? nil : "\(minutes > 0 ? "+" : "")\(minutes) min"
    }

    /// "Cancelled", or "Leaves 6 min late · arrives 4 min late" from live data; `nil` when not live.
    public var liveSummary: String? {
        if leg.isCancelled { return "Cancelled" }
        guard let departure = liveDepartureStatus else { return nil }
        guard let arrival = liveArrivalStatus, arrival != departure else {
            return departure == "on time" ? "On time" : "Running \(departure)"
        }
        return "Leaves \(departure) · arrives \(arrival)"
    }

    /// True when live data says the departure is a minute or more behind schedule.
    public var isDelayed: Bool { leg.isLive && (leg.departureDelay ?? 0) >= 60 }
}

public enum PlacePresentation {
    /// "Platform 1", "Stop 13390", "9 bikes · 9 free docks" or `nil`.
    public static func detail(_ place: Place) -> String? {
        if let dock = place.bikeRentalStation {
            var parts: [String] = []
            if let bikes = dock.bikesAvailable { parts.append(bikes == 1 ? "1 bike" : "\(bikes) bikes") }
            if let spaces = dock.spacesAvailable { parts.append(spaces == 1 ? "1 free dock" : "\(spaces) free docks") }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
        if let platform = place.stop?.platformCode, !platform.isEmpty { return "Platform \(platform)" }
        if let code = place.stop?.code, !code.isEmpty { return "Stop \(code)" }
        return nil
    }

    /// The dock's name without the feed's "VIRTUAL STATION: " prefix.
    public static func name(_ place: Place, fallback: String = "Place") -> String {
        let name = place.name ?? fallback
        let prefix = "VIRTUAL STATION: "
        return name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name
    }
}

/// How an itinerary is shown in the list of results.
public struct ItineraryPresentation: Equatable, Sendable {
    public let itinerary: Itinerary

    public init(_ itinerary: Itinerary) {
        self.itinerary = itinerary
    }

    /// "$12.20 · Clipper $12.05", `nil` when the trip has no priced transit.
    public var fare: String? { Fares.summary(of: itinerary).text }

    public var timeRange: String { Formatting.timeRange(from: itinerary.startDate, to: itinerary.endDate) }
    public var duration: String { Formatting.duration(itinerary.duration) }

    /// The legs of the compact strip: street legs shorter than a minute between other legs are left out.
    public var stripLegs: [Leg] {
        guard itinerary.legs.count > 1 else { return itinerary.legs }
        let kept = itinerary.legs.filter { $0.isTransit || LegPresentation($0).durationSeconds >= 60 }
        return kept.isEmpty ? itinerary.legs : kept
    }

    public var transitLegs: [Leg] { itinerary.legs.filter(\.isTransit) }
    public var transferCount: Int { max(0, transitLegs.count - 1) }
    public var hasLiveData: Bool { itinerary.legs.contains(where: \.isLive) }

    /// Metres on foot, by bike and by car.
    public func distance(by mode: LegMode) -> Double {
        itinerary.legs.filter { $0.kind == mode }.reduce(0) { $0 + ($1.distance ?? 0) }
    }

    /// "Walk 1.1 mi · Bike 2.6 mi · 2 transfers"
    public func summary(units: DistanceUnits) -> String {
        var parts: [String] = []
        let walk = distance(by: .walk), bike = distance(by: .bicycle), car = distance(by: .car)
        if walk > 0 { parts.append("Walk \(Formatting.distance(walk, units: units))") }
        if bike > 0 { parts.append("Bike \(Formatting.distance(bike, units: units))") }
        if car > 0 { parts.append("Drive \(Formatting.distance(car, units: units))") }
        if transferCount > 0 { parts.append(transferCount == 1 ? "1 transfer" : "\(transferCount) transfers") }
        return parts.joined(separator: " · ")
    }

    /// "Leaves 19th Ave & Sloat Blvd at 8:49 AM" for the first transit leg, `nil` without transit.
    public var firstDeparture: String? {
        guard let leg = transitLegs.first else { return nil }
        return "Leaves \(leg.from.name ?? "stop") at \(Formatting.clockTime(leg.startDate))"
    }

    /// All points of the trip, to fit a map around it.
    public var boundingBox: BoundingBox? {
        var points: [Coordinate] = []
        for leg in itinerary.legs {
            points.append(leg.from.coordinate)
            points.append(leg.to.coordinate)
            points.append(contentsOf: leg.coordinates)
        }
        return BoundingBox(enclosing: points)
    }
}

extension Plan {
    /// A sentence for an empty result, from `routingErrors`.
    public var emptyResultMessage: String {
        guard let error = routingErrors.first else {
            return "No trips found. Try another time or allow more ways to travel."
        }
        switch error.code {
        case "OUTSIDE_BOUNDS", "LOCATION_NOT_FOUND":
            return "One of the places is outside the area this planner covers, or is not near a street."
        case "OUTSIDE_SERVICE_PERIOD":
            return "There are no timetables for that date. Try a date closer to today."
        case "NO_TRANSIT_CONNECTION", "NO_TRANSIT_CONNECTION_IN_SEARCH_WINDOW":
            return "No transit connection was found at that time. Try another time or allow more ways to travel."
        case "WALKING_BETTER_THAN_TRANSIT":
            return "Walking is faster than transit for this trip."
        case "NO_STOPS_IN_RANGE":
            return "There are no transit stops close enough to one of the places."
        default:
            return error.description ?? "No trips found."
        }
    }
}
