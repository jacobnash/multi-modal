// NOT YET COMPILED, see ios/README.md.

import BayTripAppModel
import BayTripKit
import SwiftUI

/// The next departures of a stop, with live predictions where the operator provides them.
@MainActor
struct StopDeparturesView: View {
    let stop: DeparturesStop

    @Environment(\.dismiss) private var dismiss
    @State private var departures: DeparturesModel

    init(stop: DeparturesStop, planner: @escaping @MainActor () throws -> TripPlannerClient) {
        self.stop = stop
        _departures = State(initialValue: DeparturesModel(stopID: stop.id, planner: planner))
    }

    var body: some View {
        NavigationStack {
            List {
                switch departures.state {
                case .loading:
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Loading departures…")
                            .foregroundStyle(.secondary)
                    }
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                case .loaded(let result):
                    if result.stoptimesWithoutPatterns.isEmpty {
                        Text("No departures soon.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(result.stoptimesWithoutPatterns.enumerated()), id: \.offset) { _, time in
                        DepartureRow(time: time)
                    }
                }
            }
            .navigationTitle(stop.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await departures.load()
            }
            .refreshable {
                await departures.load()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct DepartureRow: View {
    let time: StopTime

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(time.title)
                if let status = time.liveStatus {
                    HStack(spacing: 4) {
                        LiveDot(isDelayed: (time.departureDelay ?? 0) >= 60)
                        Text("Live: \(status)")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                } else {
                    Text("Scheduled")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(Formatting.clockTime(time.departureDate))
                .font(.body.monospacedDigit().weight(.medium))
        }
    }
}
