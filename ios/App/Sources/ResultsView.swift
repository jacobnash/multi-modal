import BayTripAppModel
import BayTripKit
import SwiftUI

/// The suggested trips.
@MainActor
struct ResultsView: View {
    @Environment(TripPlannerModel.self) private var model

    var body: some View {
        List {
            if let banner = model.swapBanner {
                Section {
                    SwapBanner(text: banner) { model.backToOriginal() }
                }
            }

            if case .failed(let message) = model.state {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        HStack {
                            Button("Try again") {
                                Task { await model.plan() }
                            }
                            if !model.itineraries.isEmpty {
                                Button("Dismiss") { model.dismissError() }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            if model.isLoading {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Planning your trip…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if model.itineraries.isEmpty {
                if model.state == .loaded {
                    ContentUnavailableView(
                        "No trips found",
                        systemImage: "tram",
                        description: Text(model.emptyMessage ?? "Try another time or allow more ways to travel."))
                }
            } else {
                Section {
                    ForEach(Array(model.itineraries.enumerated()), id: \.offset) { index, itinerary in
                        NavigationLink(value: Screen.itinerary(index)) {
                            ItineraryRow(itinerary: itinerary, units: model.settings.units)
                        }
                    }
                } footer: {
                    Text(model.itineraries.contains { ItineraryPresentation($0).fare != nil }
                        ? "\(Fares.disclaimer) Times are Pacific time."
                        : "Times are Pacific time.")
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.plan()
        }
    }

    private var title: String {
        guard let trip = model.trip else { return "Trips" }
        return "To \(trip.destination.name)"
    }
}

/// "Adjusted trip: drive from A to B." with "Back to original".
struct SwapBanner: View {
    let text: String
    let undo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "arrow.triangle.swap")
                .font(.subheadline)
            Button(LegSwap.undoTitle, action: undo)
                .buttonStyle(.bordered)
        }
        .accessibilityElement(children: .contain)
    }
}

struct ItineraryRow: View {
    let itinerary: Itinerary
    let units: DistanceUnits

    var body: some View {
        let presentation = ItineraryPresentation(itinerary)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(presentation.timeRange)
                    .font(.headline)
                Spacer()
                Text(presentation.duration)
                    .font(.headline)
            }
            LegStrip(legs: presentation.stripLegs)
            if let fare = presentation.fare {
                Text(fare)
                    .font(.subheadline.weight(.medium))
                    .accessibilityLabel("Fare \(fare)")
            }
            let summary = presentation.summary(units: units)
            if !summary.isEmpty {
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            // Shown once the backend labels bike steps; nothing until then.
            if let bikeways = presentation.bikeFacilitySummary {
                Label(bikeways, systemImage: "bicycle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let departure = presentation.firstDeparture {
                HStack(spacing: 4) {
                    if presentation.hasLiveData {
                        LiveDot(isDelayed: itinerary.legs.contains { LegPresentation($0).isDelayed })
                    }
                    Text(departure)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// The legs of a trip in one line: icons, and line names in the lines' colours.
struct LegStrip: View {
    let legs: [Leg]

    var body: some View {
        // Full chips if they fit, icons only for trips with many legs.
        ViewThatFits(in: .horizontal) {
            strip(compact: false)
            strip(compact: true)
        }
    }

    private func strip(compact: Bool) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(legs.enumerated()), id: \.offset) { index, leg in
                if index > 0 {
                    Image(systemName: "chevron.compact.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                LegChip(leg: leg, compact: compact)
            }
        }
    }
}

struct LegChip: View {
    let leg: Leg
    var compact = false

    var body: some View {
        let presentation = LegPresentation(leg)
        if leg.isTransit {
            HStack(spacing: 3) {
                Image(systemName: presentation.symbolName)
                if !compact {
                    Text(presentation.badgeText)
                        .lineLimit(1)
                    // "+6 min" when live data puts the departure behind (or ahead of) schedule.
                    if let delay = presentation.delayBadge {
                        Text(delay)
                            .lineLimit(1)
                    }
                }
                if leg.isLive {
                    LiveDot(isDelayed: presentation.isDelayed)
                }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .foregroundStyle(Color(presentation.textColor))
            .background(Color(presentation.color), in: RoundedRectangle(cornerRadius: 5))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(presentation.modeLabel) \(presentation.routeName ?? "")\(presentation.liveDepartureStatus.map { ", \($0)" } ?? "")")
        } else {
            HStack(spacing: 2) {
                Image(systemName: presentation.symbolName)
                if !compact {
                    Text(Formatting.duration(presentation.durationSeconds))
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(Color(presentation.color))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(presentation.modeLabel) \(Formatting.duration(presentation.durationSeconds))")
        }
    }
}

/// Marks a time that comes from live data: green on time, orange when late.
struct LiveDot: View {
    let isDelayed: Bool

    var body: some View {
        Image(systemName: "dot.radiowaves.left.and.right")
            .font(.caption2)
            .foregroundStyle(isDelayed ? Color.orange : Color.green)
            .accessibilityLabel(isDelayed ? "Live, delayed" : "Live, on time")
    }
}
