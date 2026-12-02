// NOT YET COMPILED, see ios/README.md.

import BayTripAppModel
import BayTripKit
import SwiftUI

/// The rider's choices, the same ones the web UI offers.
@MainActor
struct OptionsView: View {
    @Environment(TripPlannerModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        let units = model.settings.units
        NavigationStack {
            Form {
                Section("Transit") {
                    ForEach(TransitMode.allCases, id: \.self) { mode in
                        Toggle(mode.label, isOn: .contains(mode, in: $model.settings.transitModes))
                    }
                }

                if !model.configuration.operators.isEmpty {
                    Section {
                        ForEach(model.configuration.operators) { transitOperator in
                            // On means the operator may be used, so the switch shows the opposite of "banned".
                            Toggle(transitOperator.name, isOn: .contains(transitOperator.id, in: $model.settings.bannedOperatorIDs, inverted: true))
                        }
                    } header: {
                        Text("Operators")
                    } footer: {
                        Text("Switch an operator off to leave its lines out of your trips.")
                    }
                }

                Section {
                    Toggle("Bring my own bike", isOn: $model.settings.ownBike)
                    if model.settings.ownBike {
                        Picker("Bike", selection: Binding(
                            get: { model.settings.bikeType },
                            set: { model.settings.selectBikeType($0) })
                        ) {
                            ForEach(BikeType.allCases, id: \.self) { type in
                                Text(type.label).tag(type)
                            }
                        }
                        .pickerStyle(.segmented)
                        Picker("Biking speed", selection: $model.settings.bikeSpeed) {
                            ForEach(RiderSettings.bikeSpeedOptions, id: \.self) { speed in
                                Text(Formatting.speed(speed, units: units)).tag(speed)
                            }
                        }
                    }
                    Toggle("Bay Wheels bikeshare", isOn: $model.settings.bayWheels)
                        .disabled(model.settings.ownBike)
                } header: {
                    Text("Bike")
                } footer: {
                    Text(model.settings.ownBike
                        ? "With your own bike, trips only use vehicles that take bikes: not Muni light rail, streetcars or cable cars. Bay Wheels is not used while you bring your own bike."
                        : "With Bay Wheels on, trips may include a ride between two docks.")
                }

                Section("Walking") {
                    Picker("Walking speed", selection: $model.settings.walkSpeed) {
                        Text("Default (\(Formatting.speed(RiderSettings.routerDefaultWalkSpeed, units: units)))").tag(Double?.none)
                        ForEach(RiderSettings.walkSpeedOptions, id: \.self) { speed in
                            Text(Formatting.speed(speed, units: units)).tag(Double?.some(speed))
                        }
                    }
                    Toggle("Avoid walking", isOn: $model.settings.avoidWalking)
                    Toggle("Wheelchair accessible", isOn: $model.settings.wheelchair)
                }

                Section("Units") {
                    Picker("Distances", selection: $model.settings.units) {
                        ForEach(DistanceUnits.allCases, id: \.self) { units in
                            Text(units.label).tag(units)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
