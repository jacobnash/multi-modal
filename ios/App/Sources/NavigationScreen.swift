import BayTripAppModel
import BayTripKit
import BayTripNavigation
import MapKit
import SwiftUI

/// Turn-by-turn along a planned trip: a large arrow and instruction on top, the map following the
/// rider, spoken prompts, and a new route when the rider leaves the planned one.
@MainActor
struct NavigationScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var navigation: NavigationModel
    @State private var location = DeviceLocation()
    @State private var speaker: SystemSpeaker
    @State private var watch = WatchLink()
    @State private var vehicles: VehiclesModel
    /// Seconds between vehicle positions from the backend, for the ring around each vehicle marker.
    private let vehicleInterval: TimeInterval
    @State private var camera: MapCameraPosition = .userLocation(followsHeading: true, fallback: .automatic)

    init(itinerary: Itinerary, planner: TripPlannerModel) {
        let speaker = SystemSpeaker()
        vehicleInterval = planner.configuration.vehiclePositionInterval
        _speaker = State(initialValue: speaker)
        _vehicles = State(initialValue: VehiclesModel(planner: { try planner.makePlanner() }))
        _navigation = State(initialValue: NavigationModel(
            itinerary: itinerary,
            destinationName: planner.trip?.destination.name,
            units: planner.settings.units,
            speaker: speaker,
            refreshTimes: { itinerary, firstLeg in await planner.refreshLiveTimes(of: itinerary, fromLeg: firstLeg) },
            replan: { position, time in try await planner.replan(from: position, now: time) }))
    }

    var body: some View {
        @Bindable var navigation = navigation
        ZStack(alignment: .top) {
            Map(position: $camera) {
                UserAnnotation()
                ForEach(lines) { line in
                    MapPolyline(coordinates: line.coordinates)
                        .stroke(line.color, style: line.style)
                }
                // Where the vehicles still to catch are, when the backend knows.
                ForEach(vehicles.vehicles) { vehicle in
                    Annotation(vehicle.badge, coordinate: vehicle.coordinate.location, anchor: .center) {
                        VehicleMarker(vehicle: vehicle, interval: vehicleInterval)
                    }
                    .annotationTitles(.hidden)
                }
                ForEach(destination) { end in
                    Marker(end.name, systemImage: "flag.checkered", coordinate: end.coordinate)
                        .tint(.red)
                }
            }
            .mapControls {
                MapUserLocationButton()
                MapCompass()
            }
            .safeAreaInset(edge: .bottom) {
                bottomBar(isMuted: $navigation.isMuted)
            }

            VStack(spacing: 8) {
                InstructionBanner(navigation: navigation)
                if navigation.isRerouting {
                    Label("Finding a new route…", systemImage: "arrow.triangle.2.circlepath")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                } else if navigation.isConnectionAtRisk, navigation.canReplan {
                    // "You'll miss the 5:45 PM Caltrain" is in the bar below; this is the way out.
                    Button {
                        Task { await navigation.replanNow() }
                    } label: {
                        Label("Find a new route", systemImage: "arrow.triangle.branch")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                } else if let message = navigation.rerouteMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: begin)
        .onDisappear(perform: end)
        .task {
            // Vehicles move: look again every 20 seconds while this screen is up.
            while !Task.isCancelled {
                await vehicles.refresh(navigation.itinerary, fromLeg: navigation.status?.legIndex ?? 0)
                try? await Task.sleep(for: .seconds(20))
            }
        }
        // Keep the watch showing what this screen shows.
        .onChange(of: navigation.headline) { watch.send(navigation) }
        .onChange(of: navigation.detail) { watch.send(navigation) }
        .onChange(of: navigation.arrivalText) { watch.send(navigation) }
    }

    private func bottomBar(isMuted: Binding<Bool>) -> some View {
        HStack(spacing: 16) {
            Button {
                isMuted.wrappedValue.toggle()
            } label: {
                Image(systemName: isMuted.wrappedValue ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(isMuted.wrappedValue ? "Unmute voice" : "Mute voice")

            VStack(alignment: .leading, spacing: 2) {
                Text(navigation.arrivalText)
                    .font(.headline)
                    .foregroundStyle(navigation.isConnectionAtRisk ? Color.orange : Color.primary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("navigation-arrival")
                // On the way to a vehicle: its live time. Otherwise where the trip goes.
                Text(navigation.nextVehicleText ?? "To \(navigation.destinationName)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("navigation-next-vehicle")
            }
            Spacer()
            Button(navigation.hasArrived ? "Done" : "End") {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .tint(navigation.hasArrived ? .green : .red)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
    }

    // MARK: Start and end

    private func begin() {
        navigation.start()
        // Every announcement also goes to the watch, which taps the wrist for it.
        navigation.onPrompt = { prompt in watch.send(navigation, prompt: prompt) }
        // The screen stays on while navigating; the phone is on the handlebars.
        UIApplication.shared.isIdleTimerDisabled = true
        location.startUpdates(
            onFix: { fix in
                Task { await navigation.handle(fix) }
            },
            onFailure: { error in
                navigation.locationMessage = error.errorDescription
            })
    }

    /// Everything that was started for navigation is stopped: positions, background use, voice.
    private func end() {
        location.stopUpdates()
        navigation.stop()
        navigation.onPrompt = nil
        watch.sendEnded()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: What is drawn

    private struct Line: Identifiable {
        let id: Int
        let coordinates: [CLLocationCoordinate2D]
        let color: Color
        let style: StrokeStyle
    }

    private struct End: Identifiable {
        let id = "destination"
        let name: String
        let coordinate: CLLocationCoordinate2D
    }

    private var lines: [Line] {
        navigation.itinerary.legs.enumerated().map { index, leg in
            var points = leg.coordinates
            if points.count < 2 { points = [leg.from.coordinate, leg.to.coordinate] }
            let dash: [CGFloat] = leg.kind == .walk ? [1, 8] : []
            return Line(id: index, coordinates: points.map(\.location), color: Color(LegPresentation(leg).color),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round, dash: dash))
        }
    }

    private var destination: [End] {
        guard let last = navigation.itinerary.legs.last else { return [] }
        return [End(name: navigation.destinationName, coordinate: last.to.coordinate.location)]
    }
}

/// The next thing to do, readable at a glance from a handlebar mount.
private struct InstructionBanner: View {
    let navigation: NavigationModel

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: navigation.symbolName)
                .font(.system(size: 44, weight: .bold))
                .frame(width: 60)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if !navigation.detail.isEmpty {
                    Text(navigation.detail)
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                }
                Text(navigation.headline)
                    .font(.title3.weight(.semibold))
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("navigation-instruction")
    }

    private var background: Color {
        if navigation.hasArrived { return .green }
        if navigation.status?.isOffRoute == true { return .orange }
        return Color(red: 0.07, green: 0.33, blue: 0.24)
    }
}
