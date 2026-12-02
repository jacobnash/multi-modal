import BayTripGuidance
import BayTripKit
import Foundation

/// One reading from the phone's location service and any connected sensors.
public struct LocationSample: Equatable, Sendable {
    public var coordinate: Coordinate
    public var time: Date
    /// Metres per second, if the device reports it; otherwise it is worked out from the previous sample.
    public var speed: Double?
    /// Metres above sea level.
    public var altitude: Double?
    public var heartRate: Int?
    public var cadence: Int?
    public var power: Int?

    public init(coordinate: Coordinate, time: Date, speed: Double? = nil, altitude: Double? = nil, heartRate: Int? = nil, cadence: Int? = nil, power: Int? = nil) {
        self.coordinate = coordinate
        self.time = time
        self.speed = speed
        self.altitude = altitude
        self.heartRate = heartRate
        self.cadence = cadence
        self.power = power
    }
}

public enum PauseReason: Equatable, Sendable {
    /// The plan says this part is not ridden: "On the LF ferry", "Walking".
    case planned(String)
    /// Standing still, for example at a light.
    case stopped
    /// Faster than anyone rides a bike: probably on a vehicle that was not in the plan.
    case tooFast

    public var text: String {
        switch self {
        case .planned(let what): return what
        case .stopped: return "Stopped"
        case .tooFast: return "Moving too fast for a bike"
        }
    }
}

public enum RecorderEvent: Equatable, Sendable {
    case started
    case paused(PauseReason)
    case resumed
    case finished
}

public struct RideSummary: Equatable, Sendable {
    /// Metres ridden while recording.
    public var distance: Double
    /// Seconds spent recording.
    public var movingTime: TimeInterval
    /// Seconds from the first to the last recorded point, pauses included.
    public var elapsedTime: TimeInterval
    /// Stretches recorded without a pause.
    public var segments: Int
    /// Metres per second while recording.
    public var averageSpeed: Double { movingTime > 0 ? distance / movingTime : 0 }
}

/// Records the parts of a planned trip that are ridden and pauses by itself for the rest:
/// on the ferry, the train or the bus, while walking, and while standing still.
///
/// It knows the plan, so the pause does not depend on guessing from speed alone: a ferry
/// moves, and a speed-based pause would record the crossing as a ride. Speed is only a
/// cross-check for trips that do not go as planned.
public struct RideRecorder: Sendable {
    public enum State: Equatable, Sendable {
        /// Nothing recorded yet.
        case waiting
        case recording
        case paused(PauseReason)
        case finished
    }

    public struct Settings: Equatable, Sendable {
        /// Which legs count as the ride.
        public var recordedModes: Set<LegMode> = [.bicycle]
        /// Slower than this (m/s) for `stopDelay` seconds pauses the recording.
        public var stoppedSpeed = 0.5
        public var stopDelay: TimeInterval = 10
        /// Faster than this resumes it.
        public var movingSpeed = 1.5
        /// Faster than this (m/s, about 54 km/h or 34 mph) for `tooFastCount` readings in a row is not a bike ride.
        public var tooFastSpeed = 15.0
        public var tooFastCount = 3

        public init() {}
    }

    public let settings: Settings
    public private(set) var state: State = .waiting
    /// The recorded points. A new segment starts after every pause.
    public private(set) var segments: [[LocationSample]] = []
    public private(set) var distance = 0.0
    public private(set) var movingTime: TimeInterval = 0
    public private(set) var guide: TripGuide

    private var previous: LocationSample?
    private var slowSince: Date?
    private var fastCount = 0
    private var isStopped = false
    private var isTooFast = false

    public init(itinerary: Itinerary, settings: Settings = Settings()) {
        self.settings = settings
        guide = TripGuide(itinerary: itinerary)
    }

    /// Takes the next reading. Returns what changed, to tell the rider (and a watch).
    public mutating func add(_ sample: LocationSample) -> [RecorderEvent] {
        guard state != .finished else { return [] }
        defer { previous = sample }
        let speed = sample.speed ?? previous.flatMap { last -> Double? in
            let seconds = sample.time.timeIntervalSince(last.time)
            return seconds > 0 ? last.coordinate.distance(to: sample.coordinate) / seconds : nil
        }
        let status = guide.update(position: sample.coordinate, time: sample.time).status
        if guide.hasArrived {
            // The last point belongs to the ride only if the rider was riding when they arrived.
            if state == .recording { append(sample) }
            state = .finished
            return [.finished]
        }

        // What the plan says about this part of the trip.
        let leg = guide.itinerary.legs[status.legIndex]
        var reason: PauseReason?
        if !settings.recordedModes.contains(leg.kind) {
            reason = .planned(RideRecorder.description(of: leg, phase: status.phase))
        }

        // Cross-checks from speed, for trips that do not go as planned.
        if let speed {
            fastCount = speed > settings.tooFastSpeed ? fastCount + 1 : 0
            if fastCount >= settings.tooFastCount { isTooFast = true }
            if isTooFast, speed < settings.tooFastSpeed * 0.8 { isTooFast = false }

            if speed < settings.stoppedSpeed {
                slowSince = slowSince ?? sample.time
                if let slowSince, sample.time.timeIntervalSince(slowSince) >= settings.stopDelay { isStopped = true }
            } else {
                slowSince = nil
                if speed >= settings.movingSpeed { isStopped = false }
            }
        }
        if reason == nil, isTooFast { reason = .tooFast }
        if reason == nil, isStopped { reason = .stopped }

        if let reason {
            switch state {
            case .recording:
                // The point where the rider stops still belongs to the ride.
                append(sample)
                state = .paused(reason)
                return [.paused(reason)]
            case .paused(let current) where current != reason:
                state = .paused(reason)
                return [.paused(reason)]
            case .waiting:
                // Not riding yet (for example a walk to the bike): nothing to announce.
                return []
            default:
                return []
            }
        }

        switch state {
        case .waiting:
            segments.append([])
            append(sample)
            state = .recording
            return [.started]
        case .paused:
            segments.append([])
            append(sample)
            state = .recording
            return [.resumed]
        default:
            append(sample)
            return []
        }
    }

    /// Ends the recording by hand.
    public mutating func finish() -> [RecorderEvent] {
        guard state != .finished else { return [] }
        state = .finished
        return [.finished]
    }

    private mutating func append(_ sample: LocationSample) {
        if segments.isEmpty { segments.append([]) }
        if let last = segments[segments.count - 1].last {
            distance += last.coordinate.distance(to: sample.coordinate)
            movingTime += max(0, sample.time.timeIntervalSince(last.time))
        }
        segments[segments.count - 1].append(sample)
    }

    static func description(of leg: Leg, phase: GuidanceStatus.Phase) -> String {
        if leg.isTransit {
            let vehicle = TripGuide.vehicleName(LegPresentation(leg))
            return phase == .waitingToBoard ? "Waiting for \(vehicle)" : "On \(vehicle)"
        }
        switch leg.kind {
        case .walk: return "Walking"
        case .car: return "Driving"
        case .bicycle: return "Biking"
        default: return LegPresentation(leg).modeLabel
        }
    }

    // MARK: Results

    public var summary: RideSummary {
        let points = segments.flatMap { $0 }
        let elapsed = points.first.flatMap { first in points.last.map { $0.time.timeIntervalSince(first.time) } } ?? 0
        return RideSummary(distance: distance, movingTime: movingTime, elapsedTime: elapsed, segments: segments.filter { $0.count > 1 }.count)
    }

    /// "3.2 mi · 14 min riding"
    public func summaryText(units: DistanceUnits) -> String {
        "\(Formatting.distance(distance, units: units)) · \(Formatting.duration(movingTime)) riding"
    }

    /// The ride as a GPX file, one track segment per stretch between pauses. This is what Strava and
    /// other services accept as an upload.
    public func gpx(name: String) -> String {
        GPX.document(name: name, activityType: "cycling", segments: segments.map { segment in
            segment.map { GPX.Point(coordinate: $0.coordinate, time: $0.time, elevation: $0.altitude, heartRate: $0.heartRate, cadence: $0.cadence, power: $0.power) }
        })
    }
}
