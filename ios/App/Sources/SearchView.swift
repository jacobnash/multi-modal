// NOT YET COMPILED, see ios/README.md.

import BayTripAppModel
import BayTripKit
import SwiftUI

/// Which end of the trip is being edited.
enum EndpointField: String, Identifiable {
    case origin, destination

    var id: String { rawValue }
    var title: String { self == .origin ? "From" : "To" }
}

/// The search form: from, to, when, options.
@MainActor
struct SearchView: View {
    @Environment(TripPlannerModel.self) private var model
    let onPlan: () -> Void

    @State private var editing: EndpointField?
    @State private var showsOptions = false
    @State private var showsSettings = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                HStack {
                    VStack(spacing: 12) {
                        EndpointRow(field: .origin, endpoint: model.origin) { editing = .origin }
                        Divider()
                        EndpointRow(field: .destination, endpoint: model.destination) { editing = .destination }
                    }
                    Button {
                        model.swapEnds()
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .padding(8)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Swap start and destination")
                }
            }

            Section {
                Picker("When", selection: $model.timeChoice) {
                    ForEach(TimeChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                if model.timeChoice != .leaveNow {
                    DatePicker(model.timeChoice.label, selection: $model.date)
                        // Timetables are in Pacific time, wherever the phone is.
                        .environment(\.timeZone, PlanRequestBuilder.timeZone)
                }
            }

            Section {
                Button {
                    showsOptions = true
                } label: {
                    HStack {
                        Label("Options", systemImage: "slider.horizontal.3")
                        Spacer()
                        Text(OptionsSummary.text(model.settings))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Section {
                Button(action: onPlan) {
                    Text("Plan trip")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canPlan)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Bay Area Trip Planner")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }
        }
        .sheet(item: $editing) { field in
            PlacePickerView(model: model, field: field)
        }
        .sheet(isPresented: $showsOptions) {
            OptionsView()
        }
        .sheet(isPresented: $showsSettings) {
            BackendSettingsView(model: model)
        }
    }
}

private struct EndpointRow: View {
    let field: EndpointField
    let endpoint: TripEndpoint?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(field.title)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                if let endpoint {
                    if endpoint == .currentLocation {
                        Image(systemName: "location.fill")
                            .foregroundStyle(.tint)
                    }
                    Text(endpoint.title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                } else {
                    Text(field == .origin ? "Where from?" : "Where to?")
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One line that says how the rider travels, for the options row.
enum OptionsSummary {
    static func text(_ settings: RiderSettings) -> String {
        var parts: [String] = []
        if settings.ownBike {
            parts.append(settings.bikeType == .ebike ? "E-bike" : "Bike")
        } else if settings.bayWheels {
            parts.append("Bay Wheels")
        } else {
            parts.append("Walk")
        }
        let count = settings.transitModes.count
        if count == TransitMode.allCases.count {
            parts.append("all transit")
        } else if count == 0 {
            parts.append("no transit")
        } else {
            parts.append(TransitMode.allCases.filter(settings.transitModes.contains).map(\.label).joined(separator: ", "))
        }
        return parts.joined(separator: " + ")
    }
}
