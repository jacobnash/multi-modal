import BayTripAppModel
import BayTripKit
import SwiftUI

@main
@MainActor
struct BayTripApp: App {
    @State private var model: TripPlannerModel

    init() {
        // UI tests start from a clean state: nothing stored, and no location prompt in the way.
        // "-withLocation" keeps "Current location" for tests that feed positions to the simulator.
        let arguments = ProcessInfo.processInfo.arguments
        let isUITesting = arguments.contains("-uiTesting")
        let usesLocation = !isUITesting || arguments.contains("-withLocation")
        var configuration = AppConfiguration.bundled()
        if isUITesting {
            // UI tests run against a backend on the same Mac (the mock or a local stack), never the public server.
            configuration.defaultEndpoints = .localStack
        }
        _model = State(initialValue: TripPlannerModel(
            configuration: configuration,
            location: usesLocation ? DeviceLocation() : nil,
            store: isUITesting ? InMemoryStore() : UserDefaultsStore()))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

/// The screens that are pushed on top of the search form.
enum Screen: Hashable {
    case results
    /// Index into `TripPlannerModel.itineraries`.
    case itinerary(Int)
    /// Turn-by-turn navigation along that itinerary.
    case navigate(Int)
}

@MainActor
struct RootView: View {
    @Environment(TripPlannerModel.self) private var model
    @State private var path: [Screen] = []

    var body: some View {
        NavigationStack(path: $path) {
            SearchView {
                path = [.results]
                Task { await model.plan() }
            }
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .results:
                    ResultsView()
                case .itinerary(let index):
                    ItineraryDetailView(index: index) { swap in
                        // As in the web UI: back to the list, which shows the adjusted trip and the banner.
                        path = [.results]
                        Task { await model.apply(swap) }
                    }
                case .navigate(let index):
                    if model.itineraries.indices.contains(index) {
                        NavigationScreen(itinerary: model.itineraries[index], planner: model)
                    }
                }
            }
        }
    }
}
