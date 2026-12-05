import BayTripKit
import Foundation

/// Something to tell the rider now: on screen, by voice, or as a notification on a watch.
public struct GuidancePrompt: Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A turn is coming up ("In 650 ft, turn left onto ...").
        case approach
        /// Do it now ("Turn left onto ...").
        case now
        /// Get on a vehicle.
        case board
        /// The stop to get off at is next.
        case exitNext
        case arrive
        case offRoute
    }

    /// Stable for the same event of the same trip, so nothing is said twice.
    public let id: String
    public let kind: Kind
    public let text: String
    public let side: TurnSide
    public let legIndex: Int

    public init(id: String, kind: Kind, text: String, side: TurnSide, legIndex: Int) {
        self.id = id
        self.kind = kind
        self.text = text
        self.side = side
        self.legIndex = legIndex
    }
}

/// Where the rider is in the trip.
public struct GuidanceStatus: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Walking, biking or driving.
        case street
        /// At (or on the way to) the stop, before the vehicle is expected to leave.
        case waitingToBoard
        case riding
        case arrived
    }

    public var legIndex: Int
    public var phase: Phase
    /// "Turn left onto Sloat Boulevard", "Board the 28 to Daly City BART", "Get off at Colma".
    public var headline: String
    /// "650 ft", "Leaves 8:49 AM", "2 stops to go".
    public var detail: String
    public var side: TurnSide
    /// Metres to the next turn (street legs).
    public var distanceToNext: Double?
    /// Metres to the end of the current leg along its line.
    public var remainingInLeg: Double
    /// Metres between the rider and the planned line.
    public var offRouteDistance: Double
    public var isOffRoute: Bool
}

/// Distances at which turns are announced, by how fast the rider moves.
public struct PromptDistances: Equatable, Sendable {
    /// "In ..., turn left": `nil` for no early announcement.
    public var approach: Double?
    /// "Turn left".
    public var now: Double
    /// Further from the line than this is off the route.
    public var offRoute: Double

    public static func `for`(_ mode: LegMode) -> PromptDistances {
        switch mode {
        case .bicycle: return PromptDistances(approach: 200, now: 35, offRoute: 50)
        case .car: return PromptDistances(approach: 400, now: 60, offRoute: 60)
        default: return PromptDistances(approach: nil, now: 20, offRoute: 40)
        }
    }
}

/// Follows a planned trip from position updates and says what comes next. Pure logic: feed it
/// positions (from CoreLocation in the app, from a list in tests) and it returns what to announce.
public struct TripGuide: Sendable {
    public struct LegGuide: Sendable {
        public let leg: Leg
        public let line: RouteLine
        public let maneuvers: [Maneuver]
        /// Metres along the line of the stops between boarding and getting off, with their names.
        public let stops: [(name: String, distanceAlong: Double)]
    }

    public private(set) var itinerary: Itinerary
    public private(set) var legs: [LegGuide]
    /// Metres of the current leg's line, to tell what share of the leg is still ahead.
    public var currentLegLength: Double { legs.indices.contains(legIndex) ? legs[legIndex].line.length : 0 }
    public let destinationName: String
    public var units: DistanceUnits

    /// Within this distance of the end of a leg the rider has reached it.
    static let arrivalRadius = 30.0
    /// A vehicle has left the stop once the rider is this far from it.
    static let departedRadius = 120.0

    public private(set) var legIndex = 0
    /// A position is matched to the route within this many metres ahead of the last one.
    static let lookAhead = 150.0
    /// A position this close to a part of the route further on has rejoined it there (after a gap in the positions or a shortcut).
    static let rejoinRadius = 25.0
    /// Turns closer together than this are announced as one: "Turn left onto A, then turn right onto B".
    static let chainDistance = 40.0

    private var progress = 0.0
    /// Metres between the latest position and the route.
    private var offset = 0.0
    private var announced: Set<String> = []
    private var boarded = false
    public private(set) var hasArrived = false

    public init(itinerary: Itinerary, destinationName: String? = nil, units: DistanceUnits = .imperial) {
        self.itinerary = itinerary
        self.units = units
        self.destinationName = destinationName ?? itinerary.legs.last.map { PlacePresentation.name($0.to, fallback: "your destination") } ?? "your destination"
        legs = itinerary.legs.map { leg in
            var points = leg.coordinates
            if points.count < 2 { points = [leg.from.coordinate, leg.to.coordinate] }
            let line = RouteLine(points)
            var along = 0.0
            let stops: [(String, Double)] = (leg.intermediateStops ?? []).map { stop in
                along = line.project(Coordinate(lat: stop.lat, lon: stop.lon), minimumAlong: along).distanceAlong
                return (stop.name ?? "the next stop", along)
            }
            return LegGuide(leg: leg, line: line, maneuvers: leg.isTransit ? [] : StepInstruction.maneuvers(for: leg, line: line), stops: stops)
        }
    }

    /// Metres still to go on legs of a mode before the next transit leg, from the current position
    /// ("how far to the ferry"). `nil` when no transit leg lies ahead.
    public func distanceToNextTransit() -> (leg: Leg, meters: Double)? {
        guard legs.indices.contains(legIndex), !legs[legIndex].leg.isTransit else { return nil }
        var meters = max(0, legs[legIndex].line.length - progress)
        for guide in legs[(legIndex + 1)...] {
            if guide.leg.isTransit { return (guide.leg, meters) }
            meters += guide.line.length
        }
        return nil
    }

    /// Takes over new times for the same trip (live delays) without losing the rider's place in it.
    /// Returns false, changing nothing, if the itinerary is not the same sequence of legs.
    public mutating func updateTimes(from updated: Itinerary) -> Bool {
        guard updated.legs.count == legs.count,
              zip(updated.legs, legs).allSatisfy({ $0.mode == $1.leg.mode && $0.trip?.gtfsId == $1.leg.trip?.gtfsId }) else { return false }
        itinerary = updated
        legs = zip(updated.legs, legs).map { LegGuide(leg: $0, line: $1.line, maneuvers: $1.maneuvers, stops: $1.stops) }
        return true
    }

    /// True once the rider is on the vehicle of the current leg.
    public var hasBoarded: Bool { boarded }

    // MARK: Updates

    /// Takes a new position. Returns the current status and what should be announced now
    /// (each announcement is returned once).
    public mutating func update(position: Coordinate, time: Date) -> (status: GuidanceStatus, prompts: [GuidancePrompt]) {
        guard !legs.isEmpty else {
            return (GuidanceStatus(legIndex: 0, phase: .arrived, headline: "No trip", detail: "", side: .other,
                                   distanceToNext: nil, remainingInLeg: 0, offRouteDistance: 0, isOffRoute: false), [])
        }
        var prompts: [GuidancePrompt] = []
        // A position can finish one leg and start the next; a few rounds cover very short legs.
        for _ in 0..<4 {
            let guide = legs[legIndex]
            let located: (along: Double, offset: Double)
            if guide.leg.isTransit {
                let projection = guide.line.project(position, minimumAlong: progress)
                located = (projection.distanceAlong, projection.offset)
                // On the vehicle once it has moved away from the stop where the rider boards.
                if !boarded, guide.leg.from.coordinate.distance(to: position) > TripGuide.departedRadius, located.along > TripGuide.departedRadius {
                    boarded = true
                }
                if boarded { progress = located.along }
            } else {
                located = locate(position, on: guide)
                progress = located.along
            }
            offset = located.offset
            let remaining = max(0, guide.line.length - located.along)
            let isLast = legIndex == legs.count - 1
            let atEnd = remaining <= TripGuide.arrivalRadius && located.offset <= 3 * TripGuide.arrivalRadius
            let finished = guide.leg.isTransit ? (boarded && atEnd) : atEnd
            guard finished else { break }
            if isLast {
                hasArrived = true
                break
            }
            legIndex += 1
            progress = 0
            boarded = false
        }

        let status = makeStatus(position: position, time: time)
        collectPrompts(status: status, into: &prompts)
        return (status, prompts)
    }

    /// Where a position is on a street leg. A position beside the route does not move progress: without
    /// this, a rider who has left the route would be matched to whatever part of it comes closest further
    /// on, and turns in between would be skipped.
    private func locate(_ position: Coordinate, on guide: LegGuide) -> (along: Double, offset: Double) {
        let limit = PromptDistances.for(guide.leg.kind).offRoute
        let windowEnd = progress + TripGuide.lookAhead
        let near = guide.line.project(position, minimumAlong: progress, maximumAlong: windowEnd)
        // On the route just ahead: the normal case.
        if near.offset <= limit, near.distanceAlong < windowEnd { return (near.distanceAlong, near.offset) }
        // Right on the route further on: positions were missing for a while, or the rider took a shortcut.
        let ahead = guide.line.project(position, minimumAlong: progress)
        if ahead.offset <= TripGuide.rejoinRadius { return (ahead.distanceAlong, ahead.offset) }
        if near.offset <= limit { return (near.distanceAlong, near.offset) }
        // Beside the route: stay where the rider left it.
        return (progress, near.offset)
    }

    /// The instruction that applies now: the first step ("Head east on ...") until the rider has set off,
    /// then the first turn that is still ahead.
    private func nextManeuver(in guide: LegGuide) -> Maneuver? {
        if progress < 15, let first = guide.maneuvers.first, first.distanceAlong <= 15 { return first }
        return guide.maneuvers.first { $0.distanceAlong > progress + 5 }
    }

    private func makeStatus(position: Coordinate, time: Date) -> GuidanceStatus {
        let guide = legs[legIndex]
        let leg = guide.leg
        let presentation = LegPresentation(leg)
        let remaining = max(0, guide.line.length - progress)
        var status = GuidanceStatus(legIndex: legIndex, phase: .street, headline: "", detail: "", side: .straight,
                                    distanceToNext: nil, remainingInLeg: remaining, offRouteDistance: offset, isOffRoute: false)
        if hasArrived {
            status.phase = .arrived
            status.headline = "You have arrived at \(destinationName)"
            status.side = .other
            return status
        }
        if leg.isTransit {
            let stopName = PlacePresentation.name(leg.to, fallback: "your stop")
            if !boarded {
                status.phase = .waitingToBoard
                status.side = .other
                status.headline = "Board \(TripGuide.vehicleName(presentation))" + ((leg.headsign ?? leg.trip?.tripHeadsign).map { " to \($0)" } ?? "")
                var parts = ["Leaves \(Formatting.clockTime(leg.startDate))"]
                if let place = PlacePresentation.detail(leg.from) { parts.append(place) }
                if let live = presentation.liveDepartureStatus { parts.append(live) }
                status.detail = parts.joined(separator: " · ")
            } else {
                status.phase = .riding
                status.side = .other
                let stopsLeft = guide.stops.filter { $0.distanceAlong > progress + TripGuide.arrivalRadius }.count
                status.headline = stopsLeft == 0 ? "Get off at the next stop: \(stopName)" : "Get off at \(stopName)"
                status.detail = stopsLeft == 0 ? "Arrives \(Formatting.clockTime(leg.endDate))"
                    : (stopsLeft == 1 ? "1 stop before yours" : "\(stopsLeft) stops before yours") + " · arrives \(Formatting.clockTime(leg.endDate))"
            }
            return status
        }

        let distances = PromptDistances.for(leg.kind)
        status.isOffRoute = offset > distances.offRoute
        // The next turn: the first one that is still ahead. The first step ("Head south") counts until the rider has set off.
        if let next = nextManeuver(in: guide) {
            let distance = max(0, next.distanceAlong - progress)
            status.headline = next.instruction
            status.side = next.side
            status.distanceToNext = distance
            status.detail = distance > 5 ? Formatting.distance(distance, units: units) : ""
        } else {
            // No more turns: the leg ends at a stop, a dock or the destination.
            let target = legIndex == legs.count - 1 ? destinationName : PlacePresentation.name(leg.to, fallback: "the next stop")
            status.headline = "Continue to \(target)"
            status.detail = Formatting.distance(remaining, units: units)
            status.distanceToNext = remaining
        }
        if status.isOffRoute {
            status.detail = "\(Formatting.distance(offset, units: units)) from the route"
        }
        return status
    }

    private mutating func collectPrompts(status: GuidanceStatus, into prompts: inout [GuidancePrompt]) {
        func once(_ id: String, _ kind: GuidancePrompt.Kind, _ text: String, side: TurnSide = .other) -> GuidancePrompt? {
            announced.contains(id) ? nil : GuidancePrompt(id: id, kind: kind, text: text, side: side, legIndex: legIndex)
        }
        var new: [GuidancePrompt?] = []
        let guide = legs[legIndex]
        let leg = guide.leg
        switch status.phase {
        case .arrived:
            new.append(once("arrive", .arrive, status.headline))
        case .waitingToBoard:
            let place = PlacePresentation.name(leg.from, fallback: "the stop")
            new.append(once("leg\(legIndex)-board", .board, "\(status.headline) at \(place). \(status.detail.replacingOccurrences(of: " · ", with: ", "))."))
        case .riding:
            if status.headline.hasPrefix("Get off at the next stop") {
                new.append(once("leg\(legIndex)-exit", .exitNext, status.headline))
            }
        case .street:
            let distances = PromptDistances.for(leg.kind)
            if status.isOffRoute {
                new.append(once("leg\(legIndex)-offroute", .offRoute, "You are off the route."))
            } else {
                // Back on the route: the warning may be given again next time.
                announced.remove("leg\(legIndex)-offroute")
            }
            // Turns are only announced while the rider is on the route.
            if !status.isOffRoute, let next = nextManeuver(in: guide),
               let index = guide.maneuvers.firstIndex(of: next) {
                let distance = max(0, next.distanceAlong - progress)
                // A turn that follows within a few metres is announced together with this one.
                var instruction = next.instruction
                var chained: Int?
                if index + 1 < guide.maneuvers.count, guide.maneuvers[index + 1].distanceAlong - next.distanceAlong <= TripGuide.chainDistance {
                    chained = index + 1
                    instruction += ", then \(StepInstruction.lowercasedFirst(guide.maneuvers[index + 1].instruction))"
                }
                var fired = false
                if distance <= distances.now {
                    let prompt = once("leg\(legIndex)-m\(index)-now", .now, instruction, side: next.side)
                    fired = prompt != nil
                    new.append(prompt)
                    // Close already: the early announcement is not needed any more.
                    announced.insert("leg\(legIndex)-m\(index)-approach")
                } else if let approach = distances.approach, distance <= approach {
                    let prompt = once("leg\(legIndex)-m\(index)-approach", .approach,
                                      "In \(Formatting.distance(distance, units: units)), \(StepInstruction.lowercasedFirst(instruction))", side: next.side)
                    fired = prompt != nil
                    new.append(prompt)
                }
                if fired, let chained {
                    // The second turn has been said; it is not announced again a few seconds later.
                    announced.insert("leg\(legIndex)-m\(chained)-approach")
                    announced.insert("leg\(legIndex)-m\(chained)-now")
                }
            }
        }
        for prompt in new.compactMap({ $0 }) {
            announced.insert(prompt.id)
            prompts.append(prompt)
        }
    }

    /// "the 28", "BART Red-S", "the ferry".
    public static func vehicleName(_ presentation: LegPresentation) -> String {
        guard let route = presentation.routeName else { return "the \(presentation.modeLabel.lowercased())" }
        switch presentation.leg.kind {
        case .bus, .tram, .cableCar: return "the \(route)"
        case .subway: return "BART \(route)"
        default: return "the \(route) \(presentation.modeLabel.lowercased())"
        }
    }
}
