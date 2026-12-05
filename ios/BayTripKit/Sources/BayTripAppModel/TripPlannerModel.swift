import BayTripKit
import Foundation
import Observation

/// The trip that the shown results belong to.
public struct PlannedTrip: Equatable, Sendable {
    public var origin: TripPlace
    public var destination: TripPlace
    /// "Leave now" is fixed to the moment of the search, so an adjusted trip is planned for the same time.
    public var time: TripTime
}

public enum PlanState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(String)
}

/// The search form, the rider's settings and the results. The SwiftUI views only bind to this.
@MainActor
@Observable
public final class TripPlannerModel {
    static let settingsKey = "riderSettings"
    static let endpointsKey = "serviceEndpoints"

    public let configuration: AppConfiguration

    // MARK: Search form

    public var origin: TripEndpoint? = .currentLocation
    public var destination: TripEndpoint?
    public var timeChoice: TimeChoice = .leaveNow
    public var date = Date()

    // MARK: Settings (stored)

    public var settings: RiderSettings {
        didSet { if settings != oldValue { save(settings, key: TripPlannerModel.settingsKey) } }
    }

    public var endpoints: ServiceEndpoints {
        didSet {
            guard endpoints != oldValue else { return }
            if endpoints == configuration.defaultEndpoints {
                // Nothing is stored for the default, so a later version of the app with another
                // default is followed instead of staying on the old one.
                store.set(nil, forKey: TripPlannerModel.endpointsKey)
            } else {
                save(endpoints, key: TripPlannerModel.endpointsKey)
            }
        }
    }

    // MARK: Results

    public private(set) var state: PlanState = .idle
    public private(set) var itineraries: [Itinerary] = []
    /// Why there are no itineraries, when the search worked but found nothing.
    public private(set) var emptyMessage: String?
    public private(set) var trip: PlannedTrip?
    /// Set while an adjusted trip is shown.
    public private(set) var activeSwap: LegSwap?
    /// Counts up whenever the list of itineraries is replaced, so views can leave a detail screen that is out of date.
    public private(set) var resultsVersion = 0

    private var originalItineraries: [Itinerary] = []
    private var originalEmptyMessage: String?
    private var generation = 0

    private let transport: HTTPTransport
    private let location: LocationProviding?
    private let store: KeyValueStore
    private let now: @Sendable () -> Date

    public init(
        configuration: AppConfiguration,
        transport: HTTPTransport = URLSessionTransport(),
        location: LocationProviding? = nil,
        store: KeyValueStore = InMemoryStore(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.configuration = configuration
        self.transport = transport
        self.location = location
        self.store = store
        self.now = now
        settings = store.data(forKey: TripPlannerModel.settingsKey)
            .flatMap { try? JSONDecoder().decode(RiderSettings.self, from: $0) } ?? RiderSettings()
        endpoints = store.data(forKey: TripPlannerModel.endpointsKey)
            .flatMap { try? JSONDecoder().decode(ServiceEndpoints.self, from: $0) } ?? configuration.defaultEndpoints
        if location == nil { origin = nil }
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        store.set(try? JSONEncoder().encode(value), forKey: key)
    }

    // MARK: Backend

    public var usesDefaultEndpoints: Bool { endpoints == configuration.defaultEndpoints }

    public func resetEndpoints() {
        endpoints = configuration.defaultEndpoints
    }

    public func makePlanner() throws -> TripPlannerClient {
        try TripPlannerClient(endpoints: endpoints, transport: transport)
    }

    public func makeGeocoder() throws -> GeocoderClient {
        try GeocoderClient(endpoints: endpoints, bounds: configuration.bounds, transport: transport)
    }

    // MARK: Search form

    public var canPlan: Bool { origin != nil && destination != nil && origin != destination }
    public var canUseCurrentLocation: Bool { location != nil }

    public func swapEnds() {
        (origin, destination) = (destination, origin)
    }

    public var isLoading: Bool { state == .loading }

    private var chosenTime: TripTime {
        switch timeChoice {
        case .leaveNow: return .leaveAt(now())
        case .leaveAt: return .leaveAt(date)
        case .arriveBy: return .arriveBy(date)
        }
    }

    private func resolve(_ endpoint: TripEndpoint) async throws -> TripPlace {
        switch endpoint {
        case .place(let place):
            return place
        case .currentLocation:
            guard let location else { throw LocationError.unavailable }
            return TripPlace(name: TripEndpoint.currentLocationTitle, coordinate: try await location.currentCoordinate())
        }
    }

    // MARK: Planning

    /// Plans the trip of the search form.
    public func plan() async {
        guard let origin, let destination else { return }
        generation += 1
        let request = generation
        activeSwap = nil
        state = .loading
        do {
            let from = try await resolve(origin)
            let to = try await resolve(destination)
            guard request == generation else { return }
            for place in [from, to] where !configuration.bounds.contains(place.coordinate) {
                throw PlanningError.outsideCoveredArea(place.name)
            }
            let planned = PlannedTrip(origin: from, destination: to, time: chosenTime)
            let plan = try await fetch(planned, swap: nil)
            guard request == generation else { return }
            trip = planned
            originalItineraries = plan.itineraries
            originalEmptyMessage = plan.itineraries.isEmpty ? plan.emptyResultMessage : nil
            show(plan.itineraries, emptyMessage: originalEmptyMessage)
        } catch {
            guard request == generation, !isCancellation(error) else { return }
            trip = nil
            originalItineraries = []
            show([], emptyMessage: nil)
            state = .failed(userMessage(for: error))
        }
    }

    /// Re-plans the current trip with one part changed ("Bike this part instead", "Drive to here", ...).
    public func apply(_ swap: LegSwap) async {
        guard let trip else { return }
        generation += 1
        let request = generation
        let previous = (itineraries, emptyMessage, activeSwap)
        state = .loading
        do {
            let plan = try await fetch(trip, swap: swap)
            guard request == generation else { return }
            activeSwap = swap
            show(plan.itineraries, emptyMessage: plan.itineraries.isEmpty ? "This change is not possible for this trip. \(plan.emptyResultMessage)" : nil)
        } catch {
            guard request == generation, !isCancellation(error) else { return }
            // Keep what was on screen; the change did not happen.
            (itineraries, emptyMessage, activeSwap) = previous
            state = .failed(userMessage(for: error))
        }
    }

    /// Leaves the adjusted trip and shows the original results again.
    public func backToOriginal() {
        guard activeSwap != nil else { return }
        generation += 1
        activeSwap = nil
        show(originalItineraries, emptyMessage: originalEmptyMessage)
    }

    /// Dismisses an error and shows the results that are still valid.
    public func dismissError() {
        if case .failed = state { state = trip == nil ? .idle : .loaded }
    }

    /// "Adjusted trip: drive from ... to ..." while an adjusted trip is shown.
    public var swapBanner: String? { activeSwap?.bannerText }

    /// The "Change this part" menu of a leg of a shown itinerary.
    public func swapOptions(forLegAt index: Int, of itinerary: Itinerary) -> [LegSwapOption] {
        guard let trip else { return [] }
        return LegSwap.options(forLegAt: index, of: itinerary, origin: trip.origin, destination: trip.destination)
    }

    /// A new route to the destination of the current trip from where the rider is now, with the same
    /// settings. For navigation when the rider has left the route. `nil` when the router finds none.
    public func replan(from position: Coordinate, now: Date) async throws -> Itinerary? {
        guard let trip else { return nil }
        let variables = PlanRequestBuilder.variables(
            from: TripPlace(name: TripEndpoint.currentLocationTitle, coordinate: position), to: trip.destination,
            time: .leaveAt(now), settings: settings, operators: configuration.operators, now: now, numItineraries: 3)
        return try await makePlanner().plan(variables).itineraries.first
    }

    /// The itinerary with the current times of its vehicles from `firstLeg` on, for a trip that is under way.
    public func refreshLiveTimes(of itinerary: Itinerary, fromLeg firstLeg: Int = 0) async -> Itinerary {
        guard let planner = try? makePlanner() else { return itinerary }
        return await LiveTimes.refreshed(itinerary, fromLeg: firstLeg) { tripID, serviceDate in
            try await planner.tripTimes(tripID: tripID, serviceDate: serviceDate)
        }
    }

    private func show(_ itineraries: [Itinerary], emptyMessage: String?) {
        self.itineraries = itineraries
        self.emptyMessage = emptyMessage
        resultsVersion += 1
        state = .loaded
    }

    private func fetch(_ trip: PlannedTrip, swap: LegSwap?) async throws -> Plan {
        let variables = PlanRequestBuilder.variables(
            from: trip.origin, to: trip.destination, time: trip.time, settings: settings,
            operators: configuration.operators, now: now(), legSwap: swap)
        return try await makePlanner().plan(variables)
    }
}

public enum PlanningError: Error, Equatable, LocalizedError {
    case outsideCoveredArea(String)

    public var errorDescription: String? {
        switch self {
        case .outsideCoveredArea(let name):
            return "\(name) is outside the San Francisco Bay Area, which is the area this planner covers."
        }
    }
}
