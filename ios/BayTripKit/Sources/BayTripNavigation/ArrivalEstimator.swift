import BayTripGuidance
import BayTripKit
import Foundation

/// When the rider will arrive, worked out again as they travel.
public struct ArrivalEstimate: Equatable, Sendable {
    public enum Connection: Equatable, Sendable {
        /// Seconds between reaching the stop and the vehicle leaving.
        case spare(TimeInterval)
        /// At this pace the rider reaches the stop after the vehicle has left.
        case missed(vehicle: String, departure: Date)
    }

    /// Arrival at the destination. When a connection will be missed this is the plan's time and no longer reachable.
    public var arrival: Date
    /// The next vehicle to catch, if one lies ahead.
    public var connection: Connection?

    public var isConnectionAtRisk: Bool {
        if case .missed = connection { return true }
        return false
    }

    /// "Arrive 6:52 PM · 4 min to spare", "Arrive 3:40 PM", "You'll miss the 5:45 PM Caltrain".
    public var text: String {
        switch connection {
        case .missed(let vehicle, let departure):
            return "You'll miss the \(Formatting.clockTime(departure)) \(vehicle)"
        case .spare(let seconds) where seconds >= 60:
            return "Arrive \(Formatting.clockTime(arrival)) · \(Int(seconds / 60)) min to spare"
        case .spare:
            return "Arrive \(Formatting.clockTime(arrival)) · no time to spare"
        case nil:
            return "Arrive \(Formatting.clockTime(arrival))"
        }
    }
}

/// Estimates the arrival from how fast the rider really moves.
///
/// - Walking, biking and driving: the time the plan gives for what is still ahead, divided by how much
///   faster or slower than the plan the rider has been moving. Using the plan's time rather than plain
///   distance keeps hills and slow stretches ahead in the estimate. The rider's pace is measured while
///   moving (waiting at a light is not a slower pace), smoothed over a couple of minutes, and trusted
///   gradually: at the start the plan counts, after a few minutes of riding the rider does.
/// - Transit: the vehicle's own times. Nobody speeds up a train.
/// - Connections: if the rider reaches a stop after the vehicle leaves, that is said instead of an arrival time.
public struct ArrivalEstimator: Sendable {
    public struct Settings: Equatable, Sendable {
        /// Seconds over which the measured pace is smoothed.
        public var smoothing: TimeInterval = 120
        /// Seconds of movement after which the measured pace fully replaces the plan's.
        public var trustAfter: TimeInterval = 180
        /// Slower than this (m/s) is standing, not moving.
        public var movingSpeed = 1.0
        /// The rider's pace is taken to be within these bounds of the plan's.
        public var paceBounds: ClosedRange<Double> = 0.5...2.0
        /// Seconds needed at a stop before the vehicle leaves (lock the bike, find the platform).
        public var boardingMargin: TimeInterval = 60

        public init() {}
    }

    public var settings: Settings
    /// Per kind of street leg: how fast the rider moves compared with the plan (1 = as planned), and for how long that was measured.
    private var pace: [LegMode: (ratio: Double, seconds: TimeInterval)] = [:]
    private var previous: NavigationFix?

    public init(settings: Settings = Settings()) {
        self.settings = settings
    }

    /// The rider's pace relative to the plan for a kind of leg, blended with the plan while little has been measured.
    public func paceFactor(for mode: LegMode) -> Double {
        guard let measured = pace[mode] else { return 1 }
        let trust = min(1, measured.seconds / settings.trustAfter)
        let blended = 1 + trust * (measured.ratio - 1)
        return min(max(blended, settings.paceBounds.lowerBound), settings.paceBounds.upperBound)
    }

    /// Takes a position reading together with where the guide says the rider is, and returns the new estimate.
    ///
    /// - Parameter legLength: metres of the current leg's line (`TripGuide.currentLegLength`).
    public mutating func update(itinerary: Itinerary, status: GuidanceStatus, legLength: Double, fix: NavigationFix) -> ArrivalEstimate {
        defer { previous = fix }
        guard itinerary.legs.indices.contains(status.legIndex), status.phase != .arrived else {
            return ArrivalEstimate(arrival: status.phase == .arrived ? fix.time : itinerary.endDate, connection: nil)
        }
        let leg = itinerary.legs[status.legIndex]
        measure(leg: leg, status: status, fix: fix)

        var time = fix.time
        var connection: ArrivalEstimate.Connection?
        var missed = false

        // The rest of the current leg.
        if leg.isTransit {
            if status.phase == .waitingToBoard, fix.time > leg.startDate.addingTimeInterval(settings.boardingMargin) {
                // Still at the stop after the planned departure. The vehicle may be late; no claim is made.
                connection = nil
            } else if status.phase == .waitingToBoard {
                connection = .spare(leg.startDate.timeIntervalSince(fix.time))
            }
            time = max(time, leg.endDate)
        } else {
            let share = legLength > 0 ? min(1, max(0, status.remainingInLeg / legLength)) : 0
            time += plannedDuration(leg) * share / paceFactor(for: leg.kind)
        }

        // The legs after it.
        // Every vehicle still to catch is checked, not only the next one: a late ferry can leave plenty
        // of time to board it and still break the connection after it.
        for next in itinerary.legs.dropFirst(status.legIndex + 1) {
            if next.isTransit {
                let spare = next.startDate.timeIntervalSince(time) - settings.boardingMargin
                if !missed {
                    if spare < 0 {
                        missed = true
                        connection = .missed(vehicle: ArrivalEstimator.vehicleName(next), departure: next.startDate)
                    } else if connection == nil {
                        connection = .spare(next.startDate.timeIntervalSince(time))
                    }
                }
                time = max(time, next.endDate)
            } else {
                time += plannedDuration(next) / paceFactor(for: next.kind)
            }
        }
        // A missed connection makes everything after it unknown until a new route is planned.
        return ArrivalEstimate(arrival: missed ? itinerary.endDate : time, connection: connection)
    }

    private func plannedDuration(_ leg: Leg) -> TimeInterval {
        leg.duration ?? (leg.endTime - leg.startTime) / 1000
    }

    private mutating func measure(leg: Leg, status: GuidanceStatus, fix: NavigationFix) {
        guard !leg.isTransit, status.phase == .street, !status.isOffRoute, let previous else { return }
        let seconds = fix.time.timeIntervalSince(previous.time)
        guard seconds > 0, seconds < 30 else { return }
        let speed = fix.speed ?? previous.coordinate.distance(to: fix.coordinate) / seconds
        let planned = plannedDuration(leg)
        guard speed >= settings.movingSpeed, planned > 0, let distance = leg.distance, distance > 0 else { return }
        let ratio = speed / (distance / planned)
        var current = pace[leg.kind] ?? (ratio: ratio, seconds: 0)
        let weight = min(1, seconds / settings.smoothing)
        current.ratio += (ratio - current.ratio) * weight
        current.seconds += seconds
        pace[leg.kind] = current
    }

    /// "Caltrain", "28", "LF ferry": what follows the departure time in "You'll miss the 5:45 PM ...".
    static func vehicleName(_ leg: Leg) -> String {
        let presentation = LegPresentation(leg)
        let agency = leg.route?.agency?.name ?? ""
        switch leg.kind {
        case .rail where agency.localizedCaseInsensitiveContains("Caltrain"): return "Caltrain"
        case .subway: return "BART"
        case .ferry: return presentation.routeName.map { "\($0) ferry" } ?? "ferry"
        case .rail: return presentation.routeName.map { "\($0) train" } ?? "train"
        default: return presentation.routeName ?? presentation.modeLabel.lowercased()
        }
    }
}
