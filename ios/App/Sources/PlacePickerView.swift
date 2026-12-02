// NOT YET COMPILED, see ios/README.md.

import BayTripAppModel
import BayTripKit
import SwiftUI

/// Type a place, pick a suggestion from the geocoder.
@MainActor
struct PlacePickerView: View {
    let model: TripPlannerModel
    let field: EndpointField

    @Environment(\.dismiss) private var dismiss
    @State private var search: PlaceSearchModel
    @State private var text = ""

    init(model: TripPlannerModel, field: EndpointField) {
        self.model = model
        self.field = field
        let search = PlaceSearchModel(geocoder: { try model.makeGeocoder() })
        // Rank results near the other end of the trip first; else near the middle of the covered area.
        if case .place(let other)? = (field == .origin ? model.destination : model.origin) {
            search.focus = other.coordinate
        } else {
            search.focus = model.configuration.bounds.center
        }
        _search = State(initialValue: search)
    }

    var body: some View {
        NavigationStack {
            List {
                if model.canUseCurrentLocation {
                    Button {
                        pick(.currentLocation)
                    } label: {
                        Label(TripEndpoint.currentLocationTitle, systemImage: "location.fill")
                    }
                }

                if let message = search.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                } else if search.showsNoResults {
                    Text("No places found for \"\(search.query)\".")
                        .foregroundStyle(.secondary)
                }

                ForEach(search.results) { feature in
                    Button {
                        if let place = feature.tripPlace {
                            pick(.place(place))
                        }
                    } label: {
                        SuggestionRow(feature: feature)
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .overlay(alignment: .top) {
                if search.isSearching {
                    ProgressView()
                        .padding(.top, 8)
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Address, place or station")
            .autocorrectionDisabled()
            .onChange(of: text) { _, newValue in
                search.updateQuery(newValue)
            }
            .navigationTitle(field.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func pick(_ endpoint: TripEndpoint) {
        switch field {
        case .origin: model.origin = endpoint
        case .destination: model.destination = endpoint
        }
        dismiss()
    }
}

private struct SuggestionRow: View {
    let feature: GeocoderFeature

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.name)
                if !feature.detail.isEmpty {
                    Text(feature.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private var symbol: String {
        if feature.isTransitStop { return "tram.fill" }
        switch feature.properties.layer {
        case "address", "street": return "mappin"
        default: return "mappin.and.ellipse"
        }
    }
}
