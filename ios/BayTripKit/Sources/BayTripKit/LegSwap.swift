import Foundation

/// "Leg swap": do one part of a suggested trip differently. Sent to the trip-proxy
/// in the `pageCursor` variable of the plan query, see docs/API.md.
public struct LegSwap: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case bicycle = "BICYCLE"
        case car = "CAR"
        case walk = "WALK"
    }

    public struct SwapPlace: Codable, Equatable, Sendable {
        public var name: String
        public var lat: Double
        public var lon: Double
        /// The `gtfsId` when this end is a transit stop. Platforms are often not
        /// reachable from the street by their coordinates.
        public var stop: String?

        public init(name: String, lat: Double, lon: Double, stop: String? = nil) {
            self.name = name
            self.lat = lat
            self.lon = lon
            self.stop = stop
        }

        /// The place of a leg, optionally under another name (the trip's origin and
        /// destination are shown with the names the rider searched for).
        public init(_ place: Place, name: String? = nil) {
            self.init(name: name ?? place.name ?? "", lat: place.lat, lon: place.lon, stop: place.stop?.gtfsId)
        }

        public init(_ place: TripPlace) {
            self.init(name: place.name, lat: place.coordinate.lat, lon: place.coordinate.lon)
        }
    }

    public static let prefix = "legswap:"

    /// Where the changed part starts.
    public var a: SwapPlace
    /// Where the changed part ends.
    public var b: SwapPlace
    public var mode: Mode

    public init(a: SwapPlace, b: SwapPlace, mode: Mode) {
        self.a = a
        self.b = b
        self.mode = mode
    }

    /// `legswap:` + base64url(JSON), URL-safe alphabet without padding.
    public var pageCursor: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Encoding a struct of strings and finite numbers does not fail.
        let json = (try? encoder.encode(self)) ?? Data()
        return LegSwap.prefix + Base64URL.encode(json)
    }

    /// Reads a `pageCursor` value. `nil` if it is not a valid leg swap.
    public init?(pageCursor: String) {
        guard pageCursor.hasPrefix(LegSwap.prefix),
              let data = Base64URL.decode(String(pageCursor.dropFirst(LegSwap.prefix.count))),
              let swap = try? JSONDecoder().decode(LegSwap.self, from: data),
              swap.a.lat.isFinite, swap.a.lon.isFinite, swap.b.lat.isFinite, swap.b.lon.isFinite
        else { return nil }
        self = swap
    }

    /// "Adjusted trip: drive from Stern Grove to Millbrae Caltrain Station Southbound."
    public var bannerText: String {
        let verb: String
        switch mode {
        case .bicycle: verb = "bike"
        case .car: verb = "drive"
        case .walk: verb = "walk"
        }
        return "Adjusted trip: \(verb) from \(a.name) to \(b.name)."
    }
}

/// One entry of the "Change this part" menu of a leg.
public struct LegSwapOption: Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case bikeThis, driveThis, walkThis, driveToHere, bikeToHere
    }

    public let kind: Kind
    public let swap: LegSwap

    public var id: String { kind.rawValue }

    /// Wording of the web UI.
    public var title: String {
        switch kind {
        case .bikeThis: return "Bike this part instead"
        case .driveThis: return "Drive this part instead"
        case .walkThis: return "Walk this part instead"
        case .driveToHere: return "Drive to here"
        case .bikeToHere: return "Bike to here"
        }
    }
}

extension LegSwap {
    public static let menuTitle = "Change this part"
    public static let undoTitle = "Back to original"

    /// "Do this leg differently": `a` = `leg.from`, `b` = `leg.to`.
    public static func doLegDifferently(_ leg: Leg, by mode: Mode, fromName: String? = nil, toName: String? = nil) -> LegSwap {
        LegSwap(a: SwapPlace(leg.from, name: fromName), b: SwapPlace(leg.to, name: toName), mode: mode)
    }

    /// "Drive to here" / "Bike to here": `a` = the trip origin, `b` = `leg.from`.
    public static func travelToStart(of leg: Leg, from origin: TripPlace, by mode: Mode) -> LegSwap {
        LegSwap(a: SwapPlace(origin), b: SwapPlace(leg.from), mode: mode)
    }

    /// What the web UI offers for a leg: bike / drive / walk this part instead (not the
    /// leg's own mode) and, for every leg except the first, drive / bike to here.
    public static func options(
        forLegAt index: Int,
        of itinerary: Itinerary,
        origin: TripPlace,
        destination: TripPlace
    ) -> [LegSwapOption] {
        guard itinerary.legs.indices.contains(index) else { return [] }
        let leg = itinerary.legs[index]
        let isFirst = index == 0
        let isLast = index == itinerary.legs.count - 1
        // The router may call the ends of the trip "Origin" and "Destination"; use the names the rider searched for.
        let fromName = isFirst ? origin.name : nil
        let toName = isLast ? destination.name : nil

        var options: [LegSwapOption] = []
        let own: [(LegSwapOption.Kind, Mode)] = [(.bikeThis, .bicycle), (.driveThis, .car), (.walkThis, .walk)]
        for (kind, mode) in own where leg.mode != mode.rawValue {
            options.append(LegSwapOption(kind: kind, swap: doLegDifferently(leg, by: mode, fromName: fromName, toName: toName)))
        }
        if !isFirst {
            options.append(LegSwapOption(kind: .driveToHere, swap: travelToStart(of: leg, from: origin, by: .car)))
            options.append(LegSwapOption(kind: .bikeToHere, swap: travelToStart(of: leg, from: origin, by: .bicycle)))
        }
        return options
    }
}

/// URL-safe base64 without padding.
public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ text: String) -> Data? {
        var base64 = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}
