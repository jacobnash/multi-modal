import BayTripKit
import Foundation
import Observation

/// Autocomplete for one text field: waits until typing pauses, then asks the geocoder.
@MainActor
@Observable
public final class PlaceSearchModel {
    public private(set) var query = ""
    public private(set) var results: [GeocoderFeature] = []
    public private(set) var isSearching = false
    public private(set) var errorMessage: String?
    /// Results near this point are ranked first.
    public var focus: Coordinate?

    private let geocoder: @MainActor () throws -> GeocoderClient
    private let debounce: Duration
    private let minimumLength: Int
    private var task: Task<Void, Never>?

    public init(
        geocoder: @escaping @MainActor () throws -> GeocoderClient,
        debounce: Duration = .milliseconds(300),
        minimumLength: Int = 2
    ) {
        self.geocoder = geocoder
        self.debounce = debounce
        self.minimumLength = minimumLength
    }

    /// Call on every change of the text field.
    public func updateQuery(_ text: String) {
        guard text != query else { return }
        query = text
        task?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumLength else {
            results = []
            errorMessage = nil
            isSearching = false
            task = nil
            return
        }
        isSearching = true
        task = Task { [debounce, focus] in
            do {
                try await Task.sleep(for: debounce)
                let features = try await self.geocoder().autocomplete(trimmed, focus: focus)
                guard !Task.isCancelled else { return }
                self.results = features.filter { $0.tripPlace != nil }
                self.errorMessage = nil
                self.isSearching = false
            } catch {
                guard !Task.isCancelled, !isCancellation(error) else { return }
                self.results = []
                self.errorMessage = userMessage(for: error)
                self.isSearching = false
            }
        }
    }

    public var showsNoResults: Bool {
        !isSearching && errorMessage == nil && results.isEmpty
            && query.trimmingCharacters(in: .whitespacesAndNewlines).count >= minimumLength
    }

    /// Waits for the search that is under way, if any. For tests.
    public func waitForPendingSearch() async {
        await task?.value
    }
}

/// Bay Wheels docks for a map: loaded when the map is zoomed in, refreshed when the counts get old.
@MainActor
@Observable
public final class BikeshareModel {
    /// The docks to draw in the visible part of the map.
    public private(set) var visibleStations: [BikeRentalStation] = []
    public private(set) var allStations: [BikeRentalStation] = []

    private let planner: @MainActor () throws -> TripPlannerClient
    private let maximumAge: TimeInterval
    private var loadedAt: Date?
    private var isLoading = false
    private var lastRegion: BoundingBox?

    public init(planner: @escaping @MainActor () throws -> TripPlannerClient, maximumAge: TimeInterval = 60) {
        self.planner = planner
        self.maximumAge = maximumAge
    }

    /// Call when the visible part of the map changed.
    public func regionChanged(_ region: BoundingBox, now: Date = Date()) async {
        lastRegion = region
        guard BikeshareMapLayer.isVisible(latitudeDelta: region.latitudeDelta) else {
            visibleStations = []
            return
        }
        visibleStations = BikeshareMapLayer.stations(allStations, in: region)
        let isFresh = loadedAt.map { now.timeIntervalSince($0) < maximumAge } ?? false
        guard !isFresh, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        // Docks are an extra; if they can not be loaded the map simply shows none.
        guard let stations = try? await planner().bikeRentalStations() else { return }
        allStations = stations
        loadedAt = now
        visibleStations = BikeshareMapLayer.stations(stations, in: lastRegion ?? region)
    }
}

/// The vehicles of a trip on the map: asked for again every so often while a map is on screen.
@MainActor
@Observable
public final class VehiclesModel {
    public private(set) var vehicles: [TripVehicle] = []
    public private(set) var updatedAt: Date?

    private let planner: @MainActor () throws -> TripPlannerClient
    private var isLoading = false

    public init(planner: @escaping @MainActor () throws -> TripPlannerClient) {
        self.planner = planner
    }

    /// Looks up where the vehicles of the legs from `firstLeg` on are. Vehicles that do not report are
    /// simply not there; when nothing can be loaded the map shows none.
    public func refresh(_ itinerary: Itinerary, fromLeg firstLeg: Int = 0, now: Date = Date()) async {
        guard !isLoading, itinerary.legs.dropFirst(firstLeg).contains(where: \.isTransit) else {
            if !isLoading { vehicles = [] }
            return
        }
        isLoading = true
        defer { isLoading = false }
        guard let client = try? planner() else {
            vehicles = []
            return
        }
        vehicles = await LiveVehicles.vehicles(of: itinerary, fromLeg: firstLeg, now: now) { try await client.vehiclePositions(tripID: $0) }
        updatedAt = now
    }
}

/// The next departures of a stop.
@MainActor
@Observable
public final class DeparturesModel {
    public enum State: Equatable, Sendable {
        case loading
        case loaded(StopDepartures)
        case failed(String)
    }

    public let stopID: String
    public private(set) var state: State = .loading
    private let planner: @MainActor () throws -> TripPlannerClient

    public init(stopID: String, planner: @escaping @MainActor () throws -> TripPlannerClient) {
        self.stopID = stopID
        self.planner = planner
    }

    public func load(count: Int = 8) async {
        do {
            if let stop = try await planner().departures(stopID: stopID, count: count) {
                state = .loaded(stop)
            } else {
                state = .failed("This stop is not known to the trip planner.")
            }
        } catch {
            guard !isCancellation(error) else { return }
            state = .failed(userMessage(for: error))
        }
    }
}

extension StopTime {
    /// "Yellow-S to San Francisco International Airport"
    public var title: String {
        let line = trip?.route?.shortName ?? trip?.route?.longName ?? ""
        let target = headsign.map { "to \($0)" } ?? ""
        return [line, target].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// "1 min late", "on time" or `nil` when there is no live prediction.
    public var liveStatus: String? {
        guard isLive else { return nil }
        return Formatting.delay(Double(departureDelay ?? 0))
    }
}
