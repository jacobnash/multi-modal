import BayTripAppModel
import BayTripGuidance
import BayTripKit
import SwiftUI

/// One suggested trip: the map and the legs, each with "Change this part".
@MainActor
struct ItineraryDetailView: View {
    @Environment(TripPlannerModel.self) private var model
    /// Index into `model.itineraries`.
    let index: Int
    let onSwap: (LegSwap) -> Void

    @State private var departuresStop: DeparturesStop?

    var body: some View {
        if model.itineraries.indices.contains(index) {
            content(model.itineraries[index])
        } else {
            ContentUnavailableView("This trip is no longer shown", systemImage: "arrow.uturn.backward",
                                   description: Text("Go back to the list of trips."))
        }
    }

    private func content(_ itinerary: Itinerary) -> some View {
        let presentation = ItineraryPresentation(itinerary)
        let units = model.settings.units
        return List {
            Section {
                TripMapView(itinerary: itinerary, vehicleInterval: model.configuration.vehiclePositionInterval, planner: { try model.makePlanner() })
                    .frame(height: 300)
                    .listRowInsets(EdgeInsets())
            }

            if let banner = model.swapBanner {
                Section {
                    SwapBanner(text: banner) { model.backToOriginal() }
                }
            }

            Section {
                HStack(alignment: .firstTextBaseline) {
                    Text(presentation.timeRange)
                        .font(.headline)
                    Spacer()
                    Text(presentation.duration)
                        .font(.headline)
                }
                if let fare = presentation.fare {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fare)
                            .font(.body.weight(.medium))
                        Text(Fares.disclaimer)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                let summary = presentation.summary(units: units)
                if !summary.isEmpty {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                NavigationLink(value: Screen.navigate(index)) {
                    Label("Start", systemImage: "location.north.line.fill")
                        .font(.body.weight(.semibold))
                }
                .accessibilityHint("Turn-by-turn directions along this trip")
            }

            Section {
                ForEach(Array(itinerary.legs.enumerated()), id: \.offset) { legIndex, leg in
                    LegRow(
                        leg: leg,
                        fromName: legIndex == 0 ? model.trip?.origin.name : nil,
                        toName: legIndex == itinerary.legs.count - 1 ? model.trip?.destination.name : nil,
                        operators: model.configuration.operators,
                        units: units,
                        swapOptions: model.swapOptions(forLegAt: legIndex, of: itinerary),
                        onSwap: onSwap,
                        onShowDepartures: { departuresStop = $0 })
                }
            } footer: {
                Text("Times are Pacific time.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Trip details")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $departuresStop) { stop in
            StopDeparturesView(stop: stop, planner: { try model.makePlanner() })
        }
    }
}

/// A stop whose departures are shown.
struct DeparturesStop: Identifiable {
    let id: String
    let name: String
}

/// One part of the trip.
struct LegRow: View {
    let leg: Leg
    /// The names the rider searched with, for the first and the last place of the trip.
    let fromName: String?
    let toName: String?
    let operators: [OperatorFilter]
    let units: DistanceUnits
    let swapOptions: [LegSwapOption]
    let onSwap: (LegSwap) -> Void
    let onShowDepartures: (DeparturesStop) -> Void

    var body: some View {
        let presentation = LegPresentation(leg)
        let from = fromName ?? PlacePresentation.name(leg.from)
        let to = toName ?? PlacePresentation.name(leg.to)
        VStack(alignment: .leading, spacing: 8) {
            // Where and when this part starts
            PlaceLine(time: leg.startDate, name: from, detail: PlacePresentation.detail(leg.from))

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: presentation.symbolName)
                    .font(.title3)
                    .foregroundStyle(Color(presentation.color))
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 4) {
                    if leg.isTransit {
                        LegChip(leg: leg)
                    }
                    Text(presentation.title(destinationName: to))
                        .font(.body.weight(.medium))
                    Text(presentation.subtitle(operators: operators, units: units))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let fare = Fares.text(for: leg) {
                        Label(fare, systemImage: "ticket")
                            .font(.footnote)
                    }
                    if let status = presentation.liveSummary {
                        HStack(spacing: 4) {
                            LiveDot(isDelayed: presentation.isDelayed || leg.isCancelled)
                            Text("Live: \(status)")
                        }
                        .font(.footnote)
                        .foregroundStyle(leg.isCancelled ? Color.red : presentation.isDelayed ? Color.orange : Color.green)
                    }
                    if leg.kind == .bicycle {
                        BikeFacilityBar(shares: BikeFacilityShares(leg: leg), units: units)
                    }
                    if !leg.isTransit, let steps = leg.steps, !steps.isEmpty {
                        DisclosureGroup(steps.count == 1 ? "1 step" : "\(steps.count) steps") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                                    StepLine(step: step, showsFacility: leg.kind == .bicycle, units: units)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.footnote)
                    }
                    if let stops = leg.intermediateStops, !stops.isEmpty {
                        DisclosureGroup(stops.count == 1 ? "1 stop in between" : "\(stops.count) stops in between") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(stops.enumerated()), id: \.offset) { _, stop in
                                    Text(stop.name ?? "Stop")
                                        .font(.footnote)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.footnote)
                    }
                }
            }

            // Where and when this part ends
            PlaceLine(time: leg.endDate, name: to, detail: PlacePresentation.detail(leg.to))

            HStack {
                if !swapOptions.isEmpty {
                    Menu {
                        ForEach(swapOptions) { option in
                            Button(option.title) { onSwap(option.swap) }
                        }
                    } label: {
                        Label(LegSwap.menuTitle, systemImage: "arrow.triangle.swap")
                    }
                }
                if leg.isTransit, let stop = leg.from.stop {
                    Spacer()
                    Button {
                        onShowDepartures(DeparturesStop(id: stop.gtfsId, name: from))
                    } label: {
                        Label("Departures", systemImage: "clock")
                    }
                }
            }
            .font(.footnote)
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }
}

private struct PlaceLine: View {
    let time: Date
    let name: String
    let detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Formatting.clockTime(time))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.subheadline)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// How a bike leg splits over bike paths, lanes, routes and plain roads. Empty until the backend says.
struct BikeFacilityBar: View {
    let shares: BikeFacilityShares
    let units: DistanceUnits

    var body: some View {
        if shares.isKnown, let summary = shares.summary {
            VStack(alignment: .leading, spacing: 3) {
                GeometryReader { geometry in
                    HStack(spacing: 1) {
                        ForEach(shares.breakdown, id: \.facility) { part in
                            Rectangle()
                                .fill(Color(part.facility.color))
                                .frame(width: max(2, geometry.size.width * part.meters / max(shares.total, 1)))
                        }
                    }
                }
                .frame(height: 6)
                .clipShape(Capsule())
                .accessibilityHidden(true)
                Text(summary)
                    .font(.footnote)
                if let detail = shares.detail(units: units) {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// One step of a walk or ride: the instruction, how far, and on a bike leg what there is for bikes.
private struct StepLine: View {
    let step: Step
    let showsFacility: Bool
    let units: DistanceUnits

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if showsFacility, step.facility != .unknown {
                Circle()
                    .fill(Color(step.facility.color))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(StepInstruction.text(step))
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var caption: String {
        var parts: [String] = []
        if let distance = step.distance { parts.append(Formatting.distance(distance, units: units)) }
        if showsFacility, step.facility != .unknown { parts.append(step.facility.label) }
        if showsFacility, step.isUnpaved { parts.append("Unpaved") }
        return parts.joined(separator: " · ")
    }
}
