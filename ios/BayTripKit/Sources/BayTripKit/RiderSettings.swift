import Foundation

/// Transit vehicle types the rider can switch on and off, in the order the router is asked for them.
public enum TransitMode: String, Codable, CaseIterable, Hashable, Sendable {
    case bus = "BUS"
    case tram = "TRAM"
    case rail = "RAIL"
    case subway = "SUBWAY"
    case ferry = "FERRY"
    case cableCar = "CABLE_CAR"

    /// Names as in the web UI.
    public var label: String {
        switch self {
        case .bus: return "Bus"
        case .tram: return "Light rail & streetcar"
        case .rail: return "Train"
        case .subway: return "BART"
        case .ferry: return "Ferry"
        case .cableCar: return "Cable car"
        }
    }
}

public enum BikeType: String, Codable, CaseIterable, Hashable, Sendable {
    case regular
    case ebike

    public var label: String { self == .regular ? "Regular bike" : "E-bike" }

    /// Speed that is selected together with the bike type, in m/s.
    public var defaultSpeed: Double { self == .regular ? RiderSettings.regularBikeSpeed : RiderSettings.ebikeSpeed }
}

public enum DistanceUnits: String, Codable, CaseIterable, Hashable, Sendable {
    case imperial
    case metric

    public var label: String { self == .imperial ? "Miles" : "Kilometres" }
}

/// An operator that can be switched off (`OPERATOR_FILTERS` in `.env`).
public struct OperatorFilter: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// Feed scoped agency id, e.g. `1:BA`.
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// The rider's choices, as offered by the web UI.
public struct RiderSettings: Codable, Equatable, Sendable {
    public static let regularBikeSpeed = 5.55
    public static let ebikeSpeed = 6.94
    /// m/s. The same five steps as the web UI.
    public static let bikeSpeedOptions: [Double] = [2.77, 4.15, 5.55, 6.94, 8.33]
    /// m/s. `nil` in `walkSpeed` means the router's default (1.33 m/s).
    public static let walkSpeedOptions: [Double] = [0.69, 0.97, 1.67, 2.22]
    public static let routerDefaultWalkSpeed = 1.33
    /// Sent as `walkReluctance` when the rider wants to avoid walking.
    public static let avoidWalkingReluctance = 5.0
    public static let bayWheelsNetwork = "lyft_bay"

    public var transitModes: Set<TransitMode> = Set(TransitMode.allCases)
    /// Agency ids of operators the rider switched off.
    public var bannedOperatorIDs: Set<String> = []
    public var ownBike = false
    public var bikeType: BikeType = .regular
    /// m/s
    public var bikeSpeed: Double = RiderSettings.regularBikeSpeed
    public var bayWheels = false
    /// m/s, `nil` for the router's default.
    public var walkSpeed: Double?
    public var avoidWalking = false
    public var wheelchair = false
    public var units: DistanceUnits = .imperial

    public init() {}

    /// Choosing a bike type also selects its usual speed, as in the web UI.
    public mutating func selectBikeType(_ type: BikeType) {
        bikeType = type
        bikeSpeed = type.defaultSpeed
    }

    /// Bay Wheels is only used when the rider does not bring an own bike.
    public var usesBayWheels: Bool { bayWheels && !ownBike }

    private enum CodingKeys: String, CodingKey {
        case transitModes, bannedOperatorIDs, ownBike, bikeType, bikeSpeed, bayWheels, walkSpeed, avoidWalking, wheelchair, units
    }

    // Tolerant decoding, so that settings stored by an older version of the app keep working.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RiderSettings()
        transitModes = (try? c.decode(Set<TransitMode>.self, forKey: .transitModes)) ?? defaults.transitModes
        bannedOperatorIDs = (try? c.decode(Set<String>.self, forKey: .bannedOperatorIDs)) ?? defaults.bannedOperatorIDs
        ownBike = (try? c.decode(Bool.self, forKey: .ownBike)) ?? defaults.ownBike
        bikeType = (try? c.decode(BikeType.self, forKey: .bikeType)) ?? defaults.bikeType
        bikeSpeed = (try? c.decode(Double.self, forKey: .bikeSpeed)) ?? defaults.bikeSpeed
        bayWheels = (try? c.decode(Bool.self, forKey: .bayWheels)) ?? defaults.bayWheels
        walkSpeed = try? c.decodeIfPresent(Double.self, forKey: .walkSpeed)
        avoidWalking = (try? c.decode(Bool.self, forKey: .avoidWalking)) ?? defaults.avoidWalking
        wheelchair = (try? c.decode(Bool.self, forKey: .wheelchair)) ?? defaults.wheelchair
        units = (try? c.decode(DistanceUnits.self, forKey: .units)) ?? defaults.units
    }
}
