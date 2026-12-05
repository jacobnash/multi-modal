import Foundation

/// What a stretch of a bike leg offers a rider, from most to least protected.
public enum BikeFacility: String, CaseIterable, Codable, Sendable {
    /// A path or track separated from cars.
    case path = "PATH"
    /// A painted lane on the road.
    case lane = "LANE"
    /// A signed bike route or a quiet shared street.
    case route = "ROUTE"
    /// A road without anything for bikes.
    case road = "ROAD"
    case unknown = "UNKNOWN"

    public var label: String {
        switch self {
        case .path: return "Bike path"
        case .lane: return "Bike lane"
        case .route: return "Bike route"
        case .road: return "Road"
        case .unknown: return "Unknown"
        }
    }

    /// Paths and lanes: space of the rider's own.
    public var isDedicated: Bool { self == .path || self == .lane }

    public var color: RGBColor {
        switch self {
        case .path: return RGBColor(red: 0.10, green: 0.55, blue: 0.25)
        case .lane: return RGBColor(red: 0.20, green: 0.50, blue: 0.85)
        case .route: return RGBColor(red: 0.45, green: 0.65, blue: 0.80)
        case .road: return RGBColor(red: 0.85, green: 0.45, blue: 0.15)
        case .unknown: return RGBColor(red: 0.6, green: 0.6, blue: 0.62)
        }
    }
}

/// How the distance of bike legs splits over kinds of bike facility.
public struct BikeFacilityShares: Equatable, Sendable {
    /// Metres per facility.
    public private(set) var meters: [BikeFacility: Double] = [:]

    public init() {}

    public init(meters: [BikeFacility: Double]) {
        self.meters = meters.filter { $0.value > 0 }
    }

    /// One bike leg. The proxy's per-leg totals are exact and are used when present; otherwise the
    /// steps are added up, each counted wholly as the facility that covers most of it. A leg that is
    /// not ridden counts nothing.
    public init(leg: Leg) {
        guard leg.kind == .bicycle else { return }
        if let totals = leg.bikeFacilityMeters, totals.values.contains(where: { $0 > 0 }) {
            for (name, value) in totals where value > 0 {
                meters[BikeFacility(rawValue: name) ?? .unknown, default: 0] += value
            }
        } else {
            for step in leg.steps ?? [] {
                guard let distance = step.distance, distance > 0 else { continue }
                meters[step.facility, default: 0] += distance
            }
        }
    }

    /// All bike legs of a trip together.
    public init(itinerary: Itinerary) {
        for leg in itinerary.legs {
            for (facility, value) in BikeFacilityShares(leg: leg).meters {
                meters[facility, default: 0] += value
            }
        }
    }

    public var total: Double { meters.values.reduce(0, +) }
    /// Metres whose facility is known.
    public var known: Double { total - (meters[.unknown] ?? 0) }
    /// False when the backend said nothing useful (an older proxy, or no bike legs): nothing is shown then.
    public var isKnown: Bool { known > 0 }

    /// Share of the known distance on a facility, 0 to 1.
    public func share(of facility: BikeFacility) -> Double {
        known > 0 && facility != .unknown ? (meters[facility] ?? 0) / known : 0
    }

    /// Share of the known distance on bike paths and lanes.
    public var dedicatedShare: Double { share(of: .path) + share(of: .lane) }

    /// The facilities that occur, most protected first, with their metres.
    public var breakdown: [(facility: BikeFacility, meters: Double)] {
        BikeFacility.allCases.compactMap { facility in
            guard let value = meters[facility], value > 0 else { return nil }
            return (facility, value)
        }
    }

    /// "72% on bike paths and lanes"; `nil` when nothing is known.
    public var summary: String? {
        guard isKnown else { return nil }
        return "\(Int((dedicatedShare * 100).rounded()))% on bike paths and lanes"
    }

    /// "Bike path 0.7 mi · Bike lane 0.5 mi · Road 0.1 mi"; `nil` when nothing is known.
    public func detail(units: DistanceUnits) -> String? {
        guard isKnown else { return nil }
        return breakdown.filter { $0.facility != .unknown }
            .map { "\($0.facility.label) \(Formatting.distance($0.meters, units: units))" }
            .joined(separator: " · ")
    }
}

extension ItineraryPresentation {
    /// "72% on bike paths and lanes" for the bike legs of the trip; `nil` when the backend does not say.
    public var bikeFacilitySummary: String? { BikeFacilityShares(itinerary: itinerary).summary }
}
