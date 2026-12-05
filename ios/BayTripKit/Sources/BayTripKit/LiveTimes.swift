import Foundation

// Live times of the vehicles of a planned trip. A plan carries the delays known when it was made;
// these let a trip that is under way be brought up to date without planning it again.

public struct TripTimesData: Decodable, Equatable, Sendable {
    public struct TripTimes: Decodable, Equatable, Sendable {
        public let gtfsId: String?
        public let stoptimesForDate: [TripStopTime]?
    }

    public let trip: TripTimes?
}

/// One vehicle at one stop. Times are seconds after midnight of `serviceDay` (epoch seconds).
public struct TripStopTime: Decodable, Equatable, Sendable {
    public struct Stop: Decodable, Equatable, Sendable {
        public let gtfsId: String

        public init(gtfsId: String) {
            self.gtfsId = gtfsId
        }
    }

    public var stop: Stop?
    public var scheduledArrival: Int?
    public var realtimeArrival: Int?
    public var arrivalDelay: Int?
    public var scheduledDeparture: Int?
    public var realtimeDeparture: Int?
    public var departureDelay: Int?
    public var realtime: Bool?
    public var realtimeState: String?
    public var serviceDay: Int

    public init(stop: String, scheduledArrival: Int, scheduledDeparture: Int? = nil, arrivalDelay: Int = 0, departureDelay: Int = 0,
                realtime: Bool = false, realtimeState: String? = nil, serviceDay: Int) {
        self.stop = Stop(gtfsId: stop)
        self.scheduledArrival = scheduledArrival
        self.scheduledDeparture = scheduledDeparture ?? scheduledArrival
        self.arrivalDelay = arrivalDelay
        self.departureDelay = departureDelay
        realtimeArrival = scheduledArrival + arrivalDelay
        realtimeDeparture = (scheduledDeparture ?? scheduledArrival) + departureDelay
        self.realtime = realtime
        self.realtimeState = realtimeState ?? (realtime ? "UPDATED" : "SCHEDULED")
        self.serviceDay = serviceDay
    }
}

public enum LiveTimes {
    /// A stop time belongs to a leg if its scheduled departure is within this many seconds of the leg's.
    static let matchTolerance = 180.0

    /// When the leg was scheduled to leave, in epoch seconds: its start without the delay it already carries.
    public static func scheduledStart(of leg: Leg) -> Double {
        leg.startTime / 1000 - (leg.departureDelay ?? 0)
    }

    /// Service dates (`YYYYMMDD`) to ask for a leg's vehicle: the one the router named, else the day the
    /// leg was scheduled to leave in the planner's time zone and the day before (trips after midnight
    /// belong to the previous service day).
    public static func serviceDateCandidates(for leg: Leg) -> [String] {
        if let named = leg.serviceDate?.replacingOccurrences(of: "-", with: ""), named.count == 8 {
            return [named]
        }
        let start = Date(timeIntervalSince1970: scheduledStart(of: leg))
        return [start, start.addingTimeInterval(-86_400)].map {
            PlanRequestBuilder.dateAndTime($0).date.replacingOccurrences(of: "-", with: "")
        }
    }

    /// The leg with the vehicle's current times. `nil` when the stop times are not this leg's vehicle on
    /// this departure: the stops are missing, or the scheduled time does not match.
    public static func updated(_ leg: Leg, with times: [TripStopTime]) -> Leg? {
        guard leg.isTransit, let fromID = leg.from.stop?.gtfsId, let toID = leg.to.stop?.gtfsId else { return nil }
        let scheduled = scheduledStart(of: leg)
        // A vehicle can call at a stop twice (loops); the right call is the one at the scheduled time.
        guard let boardIndex = times.firstIndex(where: { time in
            guard time.stop?.gtfsId == fromID, let departure = time.scheduledDeparture else { return false }
            return abs(Double(time.serviceDay + departure) - scheduled) <= matchTolerance
        }), let alightIndex = times[(boardIndex + 1)...].firstIndex(where: { $0.stop?.gtfsId == toID }) else { return nil }
        let board = times[boardIndex], alight = times[alightIndex]
        guard let scheduledDeparture = board.scheduledDeparture, let scheduledArrival = alight.scheduledArrival else { return nil }
        let isLive = (board.realtime ?? false) || (alight.realtime ?? false)
        let departure = board.realtime == true ? (board.realtimeDeparture ?? scheduledDeparture) : scheduledDeparture
        let arrival = alight.realtime == true ? (alight.realtimeArrival ?? scheduledArrival) : scheduledArrival
        let cancelled = board.realtimeState == "CANCELED" || alight.realtimeState == "CANCELED"
        return leg.retimed(
            startTime: Double(board.serviceDay + departure) * 1000,
            endTime: Double(alight.serviceDay + arrival) * 1000,
            realTime: isLive,
            realtimeState: cancelled ? "CANCELED" : (isLive ? "UPDATED" : "SCHEDULED"),
            departureDelay: Double(departure - scheduledDeparture),
            arrivalDelay: Double(arrival - scheduledArrival))
    }

    /// The itinerary with some legs replaced by their live versions. Walking, biking and driving that
    /// follow a vehicle start when it arrives; the trip ends when its last leg does.
    public static func applying(_ updates: [Int: Leg], to itinerary: Itinerary) -> Itinerary {
        var legs = itinerary.legs
        for (index, leg) in updates where legs.indices.contains(index) {
            legs[index] = leg
        }
        for index in legs.indices.dropFirst() where !legs[index].isTransit && legs[index - 1].isTransit {
            let leg = legs[index]
            let shift = legs[index - 1].endTime - leg.startTime
            if shift != 0 {
                legs[index] = leg.retimed(startTime: leg.startTime + shift, endTime: leg.endTime + shift)
            }
        }
        // Street legs that follow a shifted street leg move with it.
        for index in legs.indices.dropFirst() where !legs[index].isTransit && !legs[index - 1].isTransit {
            let leg = legs[index]
            let shift = legs[index - 1].endTime - leg.startTime
            if shift > 0 {
                legs[index] = leg.retimed(startTime: leg.startTime + shift, endTime: leg.endTime + shift)
            }
        }
        let end = legs.last?.endTime ?? itinerary.endTime
        return Itinerary(startTime: itinerary.startTime, endTime: end, duration: (end - itinerary.startTime) / 1000,
                         walkDistance: itinerary.walkDistance, elevationGained: itinerary.elevationGained,
                         elevationLost: itinerary.elevationLost, legs: legs)
    }

    /// Brings the transit legs from `firstLeg` on up to date. `fetch` returns a vehicle's stop times for a
    /// service date. A vehicle whose times can not be had keeps the times it has.
    public static func refreshed(
        _ itinerary: Itinerary,
        fromLeg firstLeg: Int = 0,
        fetch: (_ tripID: String, _ serviceDate: String) async throws -> [TripStopTime]?
    ) async -> Itinerary {
        var updates: [Int: Leg] = [:]
        for (index, leg) in itinerary.legs.enumerated() where index >= firstLeg && leg.isTransit {
            guard let tripID = leg.trip?.gtfsId else { continue }
            for date in serviceDateCandidates(for: leg) {
                guard let times = try? await fetch(tripID, date), let live = updated(leg, with: times) else { continue }
                updates[index] = live
                break
            }
        }
        return updates.isEmpty ? itinerary : applying(updates, to: itinerary)
    }

    /// "The 28 is now 6 minutes late", "BART is back on time", "The LF ferry is cancelled": what changed
    /// for a vehicle the rider has yet to catch, when it is worth saying. `nil` for small changes.
    public static func announcement(vehicle: String, old: Leg, new: Leg) -> String? {
        let name = vehicle.prefix(1).uppercased() + vehicle.dropFirst()
        if new.isCancelled { return old.isCancelled ? nil : "\(name) is cancelled." }
        let before = old.departureDelay ?? 0, after = new.departureDelay ?? 0
        guard abs(after - before) >= 120 else { return nil }
        let minutes = Int((abs(after) / 60).rounded())
        if minutes == 0 { return "\(name) is back on time." }
        return "\(name) is now \(minutes) \(minutes == 1 ? "minute" : "minutes") \(after > 0 ? "late" : "early")."
    }
}
