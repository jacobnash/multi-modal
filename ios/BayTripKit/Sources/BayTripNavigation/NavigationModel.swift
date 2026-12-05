import BayTripGuidance
import BayTripKit
import BayTripVoice
import Foundation
import Observation

/// One position reading while navigating.
public struct NavigationFix: Equatable, Sendable {
    public var coordinate: Coordinate
    public var time: Date
    /// Metres per second, if known.
    public var speed: Double?
    /// Direction of travel in degrees from north, if known.
    public var course: Double?
    /// Radius of uncertainty in metres, if known.
    public var accuracy: Double?

    public init(coordinate: Coordinate, time: Date, speed: Double? = nil, course: Double? = nil, accuracy: Double? = nil) {
        self.coordinate = coordinate
        self.time = time
        self.speed = speed
        self.course = course
        self.accuracy = accuracy
    }
}

/// Says things out loud. The app uses the system voice; tests collect the texts.
@MainActor
public protocol SpeechOutput: AnyObject {
    func speak(_ text: String)
    func stop()
}

/// When to look for a new route after the rider has left the planned one.
public struct RerouteSettings: Equatable, Sendable {
    /// The rider must be off the route for this long: a GPS blip or cutting a corner is not a new route.
    public var offRouteDelay: TimeInterval = 8
    /// ... and for at least this many readings.
    public var minimumReadings = 3
    /// No more than one new route in this many seconds, so a bad signal can not cause a storm of requests.
    public var minimumInterval: TimeInterval = 30
    /// Readings less certain than this (metres) do not count as being off the route.
    public var maximumAccuracy = 50.0

    public init() {}
}

/// The state of the navigation screen: follows the trip from position readings, says what comes next,
/// and asks for a new route when the rider has left the planned one. The views only show it.
@MainActor
@Observable
public final class NavigationModel {
    public private(set) var itinerary: Itinerary
    public private(set) var status: GuidanceStatus?
    public private(set) var position: Coordinate?
    /// Direction of travel in degrees from north.
    public private(set) var course: Double?
    /// The latest announcement, for a watch or a lock screen card.
    public private(set) var lastPrompt: GuidancePrompt?
    public private(set) var isActive = false
    public private(set) var hasArrived = false
    public private(set) var isRerouting = false
    /// Why the last attempt to find a new route did not work, until the next one does.
    public private(set) var rerouteMessage: String?
    public private(set) var rerouteCount = 0
    /// When the rider will arrive at their real pace, and whether the next connection will be caught.
    public private(set) var estimate: ArrivalEstimate?
    /// Why there are no positions (location switched off), set by the app.
    public var locationMessage: String?
    public var isMuted = false {
        didSet { if isMuted { speaker?.stop() } }
    }

    public let destinationName: String
    public let units: DistanceUnits
    public var rerouteSettings: RerouteSettings
    /// Called for every announcement, spoken or not: the hook for a watch and a Live Activity.
    @ObservationIgnored public var onPrompt: ((GuidancePrompt) -> Void)?

    @ObservationIgnored private var guide: TripGuide
    @ObservationIgnored private weak var speaker: SpeechOutput?
    @ObservationIgnored private let strongSpeaker: SpeechOutput?
    @ObservationIgnored private let replan: (@MainActor (Coordinate, Date) async throws -> Itinerary?)?
    @ObservationIgnored private let refreshTimes: (@MainActor (Itinerary, Int) async -> Itinerary)?
    @ObservationIgnored private var lastRefreshAt: Date?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var offRouteSince: Date?
    @ObservationIgnored private var offRouteReadings = 0
    @ObservationIgnored private var lastRerouteAt: Date?
    @ObservationIgnored private var estimator = ArrivalEstimator()
    /// The arrival time the rider last heard (the plan's, to begin with), and when.
    @ObservationIgnored private var spokenArrival: Date
    @ObservationIgnored private var spokenArrivalAt: Date?
    @ObservationIgnored private var warnedConnections: Set<Double> = []
    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var lastFixTime: Date?

    /// - Parameters:
    ///   - replan: finds a route from a position to the trip's destination; `nil` switches rerouting off.
    public init(
        itinerary: Itinerary,
        destinationName: String? = nil,
        units: DistanceUnits = .imperial,
        speaker: SpeechOutput? = nil,
        rerouteSettings: RerouteSettings = RerouteSettings(),
        refreshTimes: (@MainActor (Itinerary, Int) async -> Itinerary)? = nil,
        replan: (@MainActor (Coordinate, Date) async throws -> Itinerary?)? = nil
    ) {
        self.refreshTimes = refreshTimes
        self.itinerary = itinerary
        self.units = units
        self.strongSpeaker = speaker
        self.speaker = speaker
        self.rerouteSettings = rerouteSettings
        self.replan = replan
        self.spokenArrival = itinerary.endDate
        let guide = TripGuide(itinerary: itinerary, destinationName: destinationName, units: units)
        self.guide = guide
        self.destinationName = guide.destinationName
    }

    public func start() {
        guard !hasArrived else { return }
        isActive = true
    }

    public func stop() {
        isActive = false
        speaker?.stop()
    }

    // MARK: What the screen shows

    /// "Turn left onto The Embarcadero"; before the first position, a waiting text.
    public var headline: String {
        if let locationMessage, status == nil { return locationMessage }
        return status?.headline ?? "Finding your position…"
    }

    /// "650 ft", "Leaves 8:40 AM", "2 stops before yours · arrives 9:15 AM".
    public var detail: String { status?.detail ?? "" }

    public var side: TurnSide { status?.side ?? .other }

    /// Name of an SF Symbol for the big arrow.
    public var symbolName: String {
        guard let status else { return "location.magnifyingglass" }
        switch status.phase {
        case .arrived: return "flag.checkered"
        case .waitingToBoard, .riding: return LegPresentation(itinerary.legs[status.legIndex]).symbolName
        case .street:
            if status.isOffRoute { return "exclamationmark.triangle.fill" }
            switch status.side {
            case .left: return "arrow.turn.up.left"
            case .right: return "arrow.turn.up.right"
            case .straight: return "arrow.up"
            case .uTurn: return "arrow.uturn.down"
            case .other: return "arrow.triangle.turn.up.right.circle"
            }
        }
    }

    /// "Arrive 9:14 AM · 4 min to spare" at the rider's pace; the plan's time before the first position.
    public var arrivalText: String {
        if let cancelled = cancelledLeg {
            return "The \(Formatting.clockTime(cancelled.startDate)) \(ArrivalEstimator.vehicleName(cancelled)) is cancelled"
        }
        return estimate?.text ?? "Arrive \(Formatting.clockTime(itinerary.endDate))"
    }

    /// True when the next vehicle will be missed (the rider's pace, a delay, or a cancellation); the screen then offers a new route.
    public var isConnectionAtRisk: Bool { (estimate?.isConnectionAtRisk ?? false) || cancelledLeg != nil }

    /// A vehicle still ahead that has been cancelled.
    public var cancelledLeg: Leg? {
        let first = status?.legIndex ?? 0
        return itinerary.legs.enumerated().first { $0.offset >= first && $0.element.isCancelled }?.element
    }

    /// "LF ferry 8:46 AM · 6 min late": the next vehicle to catch with its live time, while on the way to it.
    public var nextVehicleText: String? {
        guard let status, status.phase == .street || status.phase == .waitingToBoard,
              let leg = itinerary.legs.dropFirst(status.phase == .street ? status.legIndex + 1 : status.legIndex).first(where: \.isTransit)
        else { return nil }
        let name = ArrivalEstimator.vehicleName(leg)
        if leg.isCancelled { return "\(name) \(Formatting.clockTime(leg.startDate)) · cancelled" }
        let live = LegPresentation(leg).liveDepartureStatus.map { " · \($0)" } ?? ""
        return "\(name) \(Formatting.clockTime(leg.startDate))\(live)"
    }

    /// How often the vehicles' live times are asked for, in seconds.
    public var refreshInterval: TimeInterval = 60
    public var canReplan: Bool { replan != nil && !isRerouting && isActive && position != nil }

    /// The current leg, for the colour of the banner and what the map emphasises.
    public var currentLeg: Leg? {
        guard let status, itinerary.legs.indices.contains(status.legIndex) else { return itinerary.legs.first }
        return itinerary.legs[status.legIndex]
    }

    // MARK: Positions

    /// Takes the next position reading.
    public func handle(_ fix: NavigationFix) async {
        guard isActive else { return }
        locationMessage = nil
        startedAt = startedAt ?? fix.time
        lastFixTime = fix.time
        position = fix.coordinate
        if let course = fix.course, course >= 0 { self.course = course }
        let result = guide.update(position: fix.coordinate, time: fix.time)
        status = result.status
        for prompt in result.prompts {
            // With rerouting on, leaving the route is answered with a new route, not with a warning.
            if prompt.kind == .offRoute, replan != nil { continue }
            announce(prompt)
        }
        if guide.hasArrived {
            hasArrived = true
            isActive = false
            estimate = ArrivalEstimate(arrival: fix.time, connection: nil)
            return
        }
        updateEstimate(fix, status: result.status)
        await rerouteIfNeeded(fix, status: result.status)
        await refreshTimesIfDue(fix)
    }

    private func announce(_ prompt: GuidancePrompt) {
        lastPrompt = prompt
        onPrompt?(prompt)
        say(Speech.text(for: prompt))
    }

    private func say(_ text: String) {
        guard !isMuted else { return }
        speaker?.speak(text)
    }

    // MARK: Arrival estimate

    /// The arrival time is spoken when it has moved by this much since the rider last heard one ...
    static let spokenArrivalChange: TimeInterval = 120
    /// ... and not more often than this.
    static let spokenArrivalInterval: TimeInterval = 120

    private func updateEstimate(_ fix: NavigationFix, status: GuidanceStatus) {
        let new = estimator.update(itinerary: itinerary, status: status, legLength: guide.currentLegLength, fix: fix)
        estimate = new
        if case .missed(_, let departure) = new.connection {
            // Said once per connection, as early as it is known.
            if warnedConnections.insert(departure.timeIntervalSince1970).inserted {
                say(Speech.speakable("\(new.text). \(replan != nil ? "You can ask for a new route." : "")"))
                spokenArrivalAt = fix.time
            }
            return
        }
        let moved = abs(new.arrival.timeIntervalSince(spokenArrival))
        let quiet = spokenArrivalAt.map { fix.time.timeIntervalSince($0) >= NavigationModel.spokenArrivalInterval } ?? true
        // The estimate settles as the rider's pace becomes known; nothing is said in the first minutes.
        let settled = fix.time.timeIntervalSince(startedAt ?? fix.time) >= NavigationModel.spokenArrivalInterval
        if moved >= NavigationModel.spokenArrivalChange, quiet, settled {
            spokenArrival = new.arrival
            spokenArrivalAt = fix.time
            say(Speech.speakable("Now arriving at \(Formatting.clockTime(new.arrival))."))
        }
    }

    /// Asks for a new route from where the rider is, for example after "You'll miss the 5:45 PM Caltrain".
    public func replanNow() async {
        guard canReplan, let position else { return }
        await reroute(from: position, at: lastFixTime ?? Date())
    }

    // MARK: Live times of the vehicles

    /// Once a minute, asks for the current times of the vehicles still ahead (and of the one the rider is
    /// on). Delays then show in the instruction, the arrival and the connection check; a change of two
    /// minutes or more, or a cancellation, is also said.
    private func refreshTimesIfDue(_ fix: NavigationFix) async {
        guard let refreshTimes, isActive, !isRefreshing, !isRerouting, let status,
              lastRefreshAt.map({ fix.time.timeIntervalSince($0) >= refreshInterval }) ?? true,
              itinerary.legs.dropFirst(status.legIndex).contains(where: \.isTransit)
        else { return }
        isRefreshing = true
        lastRefreshAt = fix.time
        defer { isRefreshing = false }
        let before = itinerary
        let routeAtStart = rerouteCount
        let firstLeg = status.legIndex
        let updated = await refreshTimes(before, firstLeg)
        // A new route may have replaced the trip while the times were being fetched.
        guard isActive, rerouteCount == routeAtStart, updated != before, guide.updateTimes(from: updated) else { return }
        itinerary = updated
        let boardedCurrent = guide.hasBoarded
        for (index, (old, new)) in zip(before.legs, updated.legs).enumerated() where index >= firstLeg && new.isTransit {
            // The vehicle the rider is already on can not be missed; its arrival shows in the estimate.
            if index == firstLeg, boardedCurrent { continue }
            let vehicle = "the \(Formatting.clockTime(Date(timeIntervalSince1970: LiveTimes.scheduledStart(of: new)))) \(ArrivalEstimator.vehicleName(new))"
            if let text = LiveTimes.announcement(vehicle: vehicle, old: old, new: new) {
                say(Speech.speakable(text))
            }
        }
        if let position {
            let result = guide.update(position: position, time: fix.time)
            self.status = result.status
            updateEstimate(NavigationFix(coordinate: position, time: fix.time, speed: fix.speed), status: result.status)
        }
    }

    // MARK: Rerouting

    private func rerouteIfNeeded(_ fix: NavigationFix, status: GuidanceStatus) async {
        guard replan != nil else { return }
        let isReliable = (fix.accuracy ?? 0) <= rerouteSettings.maximumAccuracy
        guard status.phase == .street, status.isOffRoute else {
            offRouteSince = nil
            offRouteReadings = 0
            return
        }
        // An uncertain reading neither counts towards leaving the route nor clears it.
        guard isReliable else { return }
        offRouteSince = offRouteSince ?? fix.time
        offRouteReadings += 1
        guard !isRerouting,
              let since = offRouteSince, fix.time.timeIntervalSince(since) >= rerouteSettings.offRouteDelay,
              offRouteReadings >= rerouteSettings.minimumReadings,
              lastRerouteAt.map({ fix.time.timeIntervalSince($0) >= rerouteSettings.minimumInterval }) ?? true
        else { return }
        await reroute(from: fix.coordinate, at: fix.time)
    }

    private func reroute(from coordinate: Coordinate, at time: Date) async {
        guard let replan, !isRerouting else { return }
        let fix = NavigationFix(coordinate: coordinate, time: time)
        isRerouting = true
        lastRerouteAt = fix.time
        say("Rerouting.")
        defer {
            isRerouting = false
            offRouteSince = nil
            offRouteReadings = 0
        }
        do {
            guard let route = try await replan(fix.coordinate, fix.time), !route.legs.isEmpty else {
                rerouteMessage = "No route found from here. Head back to the route shown."
                return
            }
            // Navigation may have been ended while the router was working.
            guard isActive else { return }
            itinerary = route
            guide = TripGuide(itinerary: route, destinationName: destinationName, units: units)
            rerouteCount += 1
            rerouteMessage = nil
            // The new plan has its own connections; the rider's measured pace is kept.
            warnedConnections = []
            // Start the new route from the latest position, which also announces its first step.
            let result = guide.update(position: position ?? fix.coordinate, time: fix.time)
            self.status = result.status
            result.prompts.filter { $0.kind != .offRoute }.forEach(announce)
            // The arrival for the new route at the rider's pace, straight away: showing the new plan's own
            // time first would make the arrival jump for a moment. It is not announced; "Rerouting." was.
            let fresh = estimator.update(itinerary: route, status: result.status, legLength: guide.currentLegLength,
                                         fix: NavigationFix(coordinate: position ?? fix.coordinate, time: lastFixTime ?? fix.time))
            estimate = fresh
            spokenArrival = fresh.arrival
        } catch {
            if error is CancellationError { return }
            rerouteMessage = "Could not get a new route. Head back to the route shown."
        }
    }
}
