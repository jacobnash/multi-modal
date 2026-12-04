import BayTripAppModel
import BayTripKit
import SwiftUI

/// Where the backend lives. Defaults come from the bundled Config.plist.
@MainActor
struct BackendSettingsView: View {
    let model: TripPlannerModel

    @Environment(\.dismiss) private var dismiss
    @State private var tripPlanning: String
    @State private var geocoder: String
    @State private var check: Check = .none

    private enum Check: Equatable {
        case none, running
        case ok(String)
        case failed(String)
    }

    init(model: TripPlannerModel) {
        self.model = model
        _tripPlanning = State(initialValue: model.endpoints.tripPlanningBaseURL)
        _geocoder = State(initialValue: model.endpoints.geocoderBaseURL)
    }

    private var edited: ServiceEndpoints {
        ServiceEndpoints(
            tripPlanningBaseURL: tripPlanning.trimmingCharacters(in: .whitespacesAndNewlines),
            geocoderBaseURL: geocoder.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var isValid: Bool {
        (try? edited.graphQLURL()) != nil && (try? edited.geocoderURL()) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    addressField("Trip planning", text: $tripPlanning, placeholder: model.configuration.defaultEndpoints.tripPlanningBaseURL)
                    addressField("Geocoder", text: $geocoder, placeholder: model.configuration.defaultEndpoints.geocoderBaseURL)
                } header: {
                    Text("Server addresses")
                } footer: {
                    Text(isValid
                        ? "The default is \(model.configuration.defaultEndpoints.tripPlanningBaseURL) for both. An address saved here is used until you reset it. A server on the internet needs an https:// address."
                        : "Each address must start with http:// or https:// and name a host.")
                }

                Section {
                    Button("Test connection") {
                        Task { await runCheck() }
                    }
                    .disabled(!isValid || check == .running)
                    switch check {
                    case .none:
                        EmptyView()
                    case .running:
                        ProgressView()
                    case .ok(let message):
                        Label(message, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .failed(let message):
                        Label(message, systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button("Reset to defaults") {
                        tripPlanning = model.configuration.defaultEndpoints.tripPlanningBaseURL
                        geocoder = model.configuration.defaultEndpoints.geocoderBaseURL
                        check = .none
                    }
                    .disabled(edited == model.configuration.defaultEndpoints)
                    Button("Use a stack on this Mac") {
                        tripPlanning = ServiceEndpoints.localStack.tripPlanningBaseURL
                        geocoder = ServiceEndpoints.localStack.geocoderBaseURL
                        check = .none
                    }
                    .disabled(edited == .localStack)
                } footer: {
                    Text("\"Use a stack on this Mac\" is for the simulator: http://localhost:8085 and http://localhost:4000, where \"make start\" or the mock backend serve.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.endpoints = edited
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
    }

    private func addressField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    /// Asks both services something small, with the addresses as typed (not yet saved).
    private func runCheck() async {
        check = .running
        do {
            let agencies = try await TripPlannerClient(endpoints: edited).agencies()
            let places = try await GeocoderClient(endpoints: edited, bounds: model.configuration.bounds).autocomplete("Embarcadero", size: 1)
            check = .ok("Trip planning answers (\(agencies.count) operators). Geocoder answers (\(places.isEmpty ? "no result for the test search" : "found \(places[0].name)")).")
        } catch {
            check = .failed(userMessage(for: error))
        }
    }
}
