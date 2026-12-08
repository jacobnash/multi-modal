import BayTripKit
import Foundation

/// Where the device is. Implemented with CoreLocation in the app, stubbed in tests.
public protocol LocationProviding: Sendable {
    func currentCoordinate() async throws -> Coordinate
}

public enum LocationError: Error, Equatable, LocalizedError {
    case denied
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .denied: return "Location access is switched off for this app. Allow it in Settings, or type where the trip starts."
        case .unavailable: return "Your location could not be determined. Type where the trip starts."
        }
    }
}

/// Small persistent storage for settings.
public protocol KeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
}

public final class UserDefaultsStore: KeyValueStore {
    private let defaults: UserDefaults

    public init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func data(forKey key: String) -> Data? { defaults.data(forKey: key) }

    public func set(_ data: Data?, forKey key: String) {
        if let data { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

public final class InMemoryStore: KeyValueStore {
    private var values: [String: Data] = [:]

    public init() {}

    public func data(forKey key: String) -> Data? { values[key] }
    public func set(_ data: Data?, forKey key: String) { values[key] = data }
}

/// What the app ships with: the default backend and the operators that can be switched off.
public struct AppConfiguration: Equatable, Sendable {
    public var defaultEndpoints: ServiceEndpoints
    public var operators: [OperatorFilter]
    public var bounds: BoundingBox
    /// Seconds between vehicle positions from the backend: how long the ring around a vehicle marker takes to run down.
    public var vehiclePositionInterval: TimeInterval

    public init(defaultEndpoints: ServiceEndpoints = .localStack, operators: [OperatorFilter] = [], bounds: BoundingBox = .bayArea,
                vehiclePositionInterval: TimeInterval = LiveVehicles.defaultPositionInterval) {
        self.defaultEndpoints = defaultEndpoints
        self.operators = operators
        self.bounds = bounds
        self.vehiclePositionInterval = vehiclePositionInterval
    }

    private struct ConfigFile: Decodable {
        let TripPlanningBaseURL: String
        let GeocoderBaseURL: String
        let VehiclePositionIntervalSeconds: Double?
    }

    /// Reads the bundled `Config.plist` and `operators.json`.
    public init(configPlist: Data, operatorsJSON: Data) throws {
        let file = try PropertyListDecoder().decode(ConfigFile.self, from: configPlist)
        self.init(
            defaultEndpoints: ServiceEndpoints(tripPlanningBaseURL: file.TripPlanningBaseURL, geocoderBaseURL: file.GeocoderBaseURL),
            operators: try JSONDecoder().decode([OperatorFilter].self, from: operatorsJSON))
        if let seconds = file.VehiclePositionIntervalSeconds, seconds > 0 {
            vehiclePositionInterval = seconds
        }
    }

    /// Reads the configuration from a bundle; falls back to the local stack and no operator list.
    public static func bundled(in bundle: Bundle = .main) -> AppConfiguration {
        guard let plistURL = bundle.url(forResource: "Config", withExtension: "plist"),
              let jsonURL = bundle.url(forResource: "operators", withExtension: "json"),
              let plist = try? Data(contentsOf: plistURL),
              let json = try? Data(contentsOf: jsonURL),
              let configuration = try? AppConfiguration(configPlist: plist, operatorsJSON: json)
        else { return AppConfiguration() }
        return configuration
    }
}

/// One end of the trip in the search form.
public enum TripEndpoint: Equatable, Sendable {
    case currentLocation
    case place(TripPlace)

    public static let currentLocationTitle = "Current location"

    public var title: String {
        switch self {
        case .currentLocation: return TripEndpoint.currentLocationTitle
        case .place(let place): return place.name
        }
    }
}

public enum TimeChoice: String, CaseIterable, Identifiable, Sendable {
    case leaveNow, leaveAt, arriveBy

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .leaveNow: return "Leave now"
        case .leaveAt: return "Leave at"
        case .arriveBy: return "Arrive by"
        }
    }
}

/// A user-facing sentence for anything that can go wrong while talking to the backend.
public func userMessage(for error: Error) -> String {
    // The app's own errors (backend, location, planning) carry a sentence for the rider.
    if error is BackendError || error is LocationError || error is PlanningError,
       let description = (error as? LocalizedError)?.errorDescription {
        return description
    }
    if let error = error as? URLError {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost:
            return "No internet connection."
        case .timedOut:
            return "The server took too long to answer."
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .appTransportSecurityRequiresSecureConnection, .secureConnectionFailed:
            return "The trip planner server can not be reached. Check the server addresses in Settings."
        default:
            break
        }
    }
    return "Something went wrong: \(error.localizedDescription)"
}

func isCancellation(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}
