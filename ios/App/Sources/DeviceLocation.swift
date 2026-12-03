import BayTripAppModel
import BayTripKit
import BayTripNavigation
import CoreLocation

/// The device's position, for "Current location" as the start of a trip.
@MainActor
final class DeviceLocation: NSObject, LocationProviding, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<Coordinate, Error>] = []
    /// Set while navigating: receives every position.
    private var onFix: ((NavigationFix) -> Void)?
    private var onUpdatesFailed: ((LocationError) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func currentCoordinate() async throws -> Coordinate {
        switch manager.authorizationStatus {
        case .denied, .restricted:
            throw LocationError.denied
        default:
            break
        }
        // A fix from the last minute is good enough to start a trip from.
        if let recent = manager.location, recent.horizontalAccuracy >= 0, recent.timestamp.timeIntervalSinceNow > -60 {
            return Coordinate(lat: recent.coordinate.latitude, lon: recent.coordinate.longitude)
        }
        return try await withCheckedThrowingContinuation { continuation in
            waiting.append(continuation)
            if manager.authorizationStatus == .notDetermined {
                // Continues in locationManagerDidChangeAuthorization.
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
        }
    }

    // MARK: Continuous positions for navigation

    /// Starts delivering positions until `stopUpdates()`, also while the app is in the background.
    /// "While Using the App" permission is enough; the system shows its location indicator meanwhile.
    func startUpdates(onFix: @escaping (NavigationFix) -> Void, onFailure: @escaping (LocationError) -> Void) {
        self.onFix = onFix
        onUpdatesFailed = onFailure
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 3
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        // Needs the "location" background mode in Info.plist (set in project.yml).
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        switch manager.authorizationStatus {
        case .denied, .restricted:
            onFailure(.denied)
        case .notDetermined:
            // Continues in locationManagerDidChangeAuthorization.
            manager.requestWhenInUseAuthorization()
        default:
            manager.startUpdatingLocation()
        }
    }

    func stopUpdates() {
        onFix = nil
        onUpdatesFailed = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = kCLDistanceFilterNone
    }

    private func deliver(_ fixes: [NavigationFix]) {
        if let last = fixes.last {
            finish(.success(last.coordinate))
        }
        guard let onFix else { return }
        fixes.forEach(onFix)
    }

    private func finish(_ result: Result<Coordinate, Error>) {
        let continuations = waiting
        waiting = []
        for continuation in continuations {
            continuation.resume(with: result)
        }
    }

    private func authorizationChanged() {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            if onFix != nil {
                manager.startUpdatingLocation()
            } else if !waiting.isEmpty {
                manager.requestLocation()
            }
        case .denied, .restricted:
            onUpdatesFailed?(.denied)
            if !waiting.isEmpty { finish(.failure(LocationError.denied)) }
        default:
            break
        }
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.authorizationChanged() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Plain values are taken out here; CLLocation itself does not cross to the main actor.
        let fixes = locations.filter { $0.horizontalAccuracy >= 0 }.map { location in
            NavigationFix(
                coordinate: Coordinate(lat: location.coordinate.latitude, lon: location.coordinate.longitude),
                time: location.timestamp,
                speed: location.speed >= 0 ? location.speed : nil,
                course: location.course >= 0 ? location.course : nil,
                accuracy: location.horizontalAccuracy)
        }
        guard !fixes.isEmpty else { return }
        Task { @MainActor in self.deliver(fixes) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let denied = (error as? CLError)?.code == .denied
        Task { @MainActor in
            // While navigating a failed reading is passed over; the next one follows.
            if denied { self.onUpdatesFailed?(.denied) }
            if !self.waiting.isEmpty { self.finish(.failure(denied ? LocationError.denied : LocationError.unavailable)) }
        }
    }
}
