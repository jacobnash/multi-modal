import Foundation

// Fares, as filled in by the trip-proxy (see "Fares" in docs/API.md).

/// One fare charged at a leg, for one way of paying.
public struct FareProductUse: Decodable, Equatable, Sendable {
    public struct Product: Decodable, Equatable, Sendable {
        public struct Price: Decodable, Equatable, Sendable {
            public struct Currency: Decodable, Equatable, Sendable {
                public let code: String?
                public let digits: Int?
            }

            /// In dollars.
            public let amount: Double
            public let currency: Currency?
        }

        public struct Named: Decodable, Equatable, Sendable {
            public let id: String
            public let name: String?
        }

        public let id: String?
        /// "single ride", or why the amount is 0 ("free transfer from Muni within 120 min").
        public let name: String?
        public let price: Price?
        /// `id` is `cash` (cash or paper ticket) or `clipper`.
        public let medium: Named?
        public let riderCategory: Named?
    }

    public let id: String?
    public let product: Product?
}

public enum FareMedium: String, CaseIterable, Sendable {
    case cash
    case clipper
}

/// A price in integer cents. `complete` is false when a transit leg could not be priced,
/// so the real price is this much or more ("from $X").
public struct FareTotal: Equatable, Sendable {
    public var cents: Int
    public var complete: Bool

    public init(cents: Int, complete: Bool) {
        self.cents = cents
        self.complete = complete
    }

    /// "$12.20" or "from $7.00"
    public var text: String { (complete ? "" : "from ") + Fares.money(cents: cents) }
}

/// What a trip (or one leg) costs with cash and with Clipper. `nil` where nothing is known.
public struct FareSummary: Equatable, Sendable {
    public var cash: FareTotal?
    public var clipper: FareTotal?

    public init(cash: FareTotal? = nil, clipper: FareTotal? = nil) {
        self.cash = cash
        self.clipper = clipper
    }

    public subscript(medium: FareMedium) -> FareTotal? {
        medium == .cash ? cash : clipper
    }

    /// "$12.20 · Clipper $12.05"; only one value when both are equal; `nil` when nothing is known.
    public var text: String? {
        switch (cash, clipper) {
        case (nil, nil): return nil
        case (let cash?, nil): return cash.text
        case (nil, let clipper?): return "Clipper \(clipper.text)"
        case (let cash?, let clipper?):
            return cash == clipper ? cash.text : "\(cash.text) · Clipper \(clipper.text)"
        }
    }
}

public enum Fares {
    public static let disclaimer = "Regular adult single-ride fares. Passes and discounts are not included."

    /// "$12.20"
    public static func money(cents: Int) -> String {
        let value = abs(cents)
        let rest = value % 100
        return "\(cents < 0 ? "-" : "")$\(value / 100).\(rest < 10 ? "0" : "")\(rest)"
    }

    /// Dollars as delivered by the backend to integer cents.
    public static func cents(_ amount: Double) -> Int {
        Int((amount * 100).rounded())
    }

    /// The amount charged at a leg for a medium, `nil` if the leg has no priced entry for it.
    public static func cents(of leg: Leg, medium: FareMedium) -> Int? {
        let amounts = (leg.fareProducts ?? [])
            .filter { $0.product?.medium?.id == medium.rawValue }
            .compactMap { $0.product?.price?.amount }
        guard !amounts.isEmpty else { return nil }
        return amounts.reduce(0) { $0 + cents($1) }
    }

    /// The price of an itinerary per medium: the sum over its legs. A transit leg without an entry
    /// makes the sum a lower bound. `nil` for a medium when no leg is priced for it, which includes
    /// trips without transit (walking and your own bike cost nothing; Bay Wheels is not priced).
    public static func total(of itinerary: Itinerary, medium: FareMedium) -> FareTotal? {
        var sum = 0
        var priced = 0
        var complete = true
        for leg in itinerary.legs {
            if let cents = cents(of: leg, medium: medium) {
                sum += cents
                priced += 1
            } else if leg.isTransit {
                complete = false
            }
        }
        return priced == 0 ? nil : FareTotal(cents: sum, complete: complete)
    }

    public static func summary(of itinerary: Itinerary) -> FareSummary {
        FareSummary(cash: total(of: itinerary, medium: .cash), clipper: total(of: itinerary, medium: .clipper))
    }

    /// What one leg costs: "$3.00 · Clipper $2.85", "Free transfer from Muni within 120 min",
    /// "Free", or `nil` for legs without a fare.
    public static func text(for leg: Leg) -> String? {
        let summary = FareSummary(
            cash: cents(of: leg, medium: .cash).map { FareTotal(cents: $0, complete: true) },
            clipper: cents(of: leg, medium: .clipper).map { FareTotal(cents: $0, complete: true) })
        guard let text = summary.text else { return nil }
        let amounts = [summary.cash?.cents, summary.clipper?.cents].compactMap { $0 }
        guard amounts.allSatisfy({ $0 == 0 }) else { return text }
        // Nothing is charged here; the product's name says why, unless it is a ride that is simply free.
        let reason = (leg.fareProducts ?? []).compactMap { $0.product?.name }.first { $0 != "single ride" }
        guard let reason, let first = reason.first else { return "Free" }
        return reason.lowercased().hasPrefix("free") ? first.uppercased() + reason.dropFirst() : "Free: \(reason)"
    }
}
