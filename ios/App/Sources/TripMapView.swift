import BayTripAppModel
import BayTripKit
import MapKit
import SwiftUI

/// A trip on Apple's map: one line per leg, the places where the rider changes, and
/// Bay Wheels docks with live bike counts once the map is zoomed in.
@MainActor
struct TripMapView: View {
    let itinerary: Itinerary
    /// Seconds between vehicle positions from the backend, for the ring around each vehicle marker.
    let vehicleInterval: TimeInterval

    @State private var position: MapCameraPosition
    @State private var bikeshare: BikeshareModel
    @State private var vehicles: VehiclesModel

    init(itinerary: Itinerary, vehicleInterval: TimeInterval = LiveVehicles.defaultPositionInterval,
         planner: @escaping @MainActor () throws -> TripPlannerClient) {
        self.itinerary = itinerary
        self.vehicleInterval = vehicleInterval
        let box = (ItineraryPresentation(itinerary).boundingBox ?? .bayArea).padded()
        _position = State(initialValue: .region(box.region))
        _bikeshare = State(initialValue: BikeshareModel(planner: planner))
        _vehicles = State(initialValue: VehiclesModel(planner: planner))
    }

    var body: some View {
        Map(position: $position) {
            // The rider's own position, once location access has been granted.
            UserAnnotation()

            ForEach(lines) { line in
                MapPolyline(coordinates: line.coordinates)
                    .stroke(line.color, style: line.style)
            }

            ForEach(bikeshare.visibleStations) { station in
                Annotation(station.name, coordinate: station.coordinate.location, anchor: .center) {
                    DockBadge(station: station)
                }
                .annotationTitles(.hidden)
            }

            ForEach(changes) { change in
                Annotation(change.name, coordinate: change.coordinate, anchor: .center) {
                    Circle()
                        .fill(.white)
                        .stroke(change.color, lineWidth: 3)
                        .frame(width: 12, height: 12)
                }
                .annotationTitles(.hidden)
            }

            // Where the trip's vehicles are right now, when the backend knows.
            ForEach(vehicles.vehicles) { vehicle in
                Annotation(vehicle.badge, coordinate: vehicle.coordinate.location, anchor: .center) {
                    VehicleMarker(vehicle: vehicle, interval: vehicleInterval)
                }
                .annotationTitles(.hidden)
            }

            ForEach(ends) { end in
                Marker(end.name, systemImage: end.symbol, coordinate: end.coordinate)
                    .tint(end.color)
            }
        }
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
        .task {
            while !Task.isCancelled {
                await vehicles.refresh(itinerary)
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            let visible = BoundingBox(context.region)
            Task { await bikeshare.regionChanged(visible) }
        }
    }

    // MARK: What is drawn

    private struct Line: Identifiable {
        let id: Int
        let coordinates: [CLLocationCoordinate2D]
        let color: Color
        let style: StrokeStyle
    }

    private struct MapPoint: Identifiable {
        let id: String
        let name: String
        let coordinate: CLLocationCoordinate2D
        let color: Color
        var symbol = "mappin"
    }

    private var lines: [Line] {
        itinerary.legs.enumerated().compactMap { index, leg in
            var points = leg.coordinates
            if points.count < 2 {
                // No geometry: a straight line is better than nothing.
                points = [leg.from.coordinate, leg.to.coordinate]
            }
            let presentation = LegPresentation(leg)
            // Walking is dotted, everything else a solid line in the colour of the line or mode.
            let dash: [CGFloat] = leg.kind == .walk ? [1, 8] : []
            return Line(
                id: index,
                coordinates: points.map(\.location),
                color: Color(presentation.color),
                style: StrokeStyle(lineWidth: leg.kind == .walk ? 4 : 5, lineCap: .round, lineJoin: .round, dash: dash))
        }
    }

    /// Where one leg ends and the next begins.
    private var changes: [MapPoint] {
        itinerary.legs.enumerated().dropFirst().map { index, leg in
            MapPoint(id: "change-\(index)", name: PlacePresentation.name(leg.from),
                     coordinate: leg.from.coordinate.location, color: Color(LegPresentation(leg).color))
        }
    }

    private var ends: [MapPoint] {
        guard let first = itinerary.legs.first, let last = itinerary.legs.last else { return [] }
        return [
            MapPoint(id: "origin", name: PlacePresentation.name(first.from, fallback: "Start"),
                     coordinate: first.from.coordinate.location, color: .green, symbol: "figure.walk.departure"),
            MapPoint(id: "destination", name: PlacePresentation.name(last.to, fallback: "Destination"),
                     coordinate: last.to.coordinate.location, color: .red, symbol: "flag.checkered"),
        ]
    }
}

/// A Bay Wheels dock: the number of bikes that can be taken right now.
private struct DockBadge: View {
    let station: BikeRentalStation

    var body: some View {
        let bikes = station.bikesAvailable ?? 0
        HStack(spacing: 2) {
            Image(systemName: "bicycle")
            Text("\(bikes)")
        }
        .font(.caption2.weight(.bold))
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .foregroundStyle(.white)
        .background(bikes > 0 ? Color.pink : Color.gray, in: Capsule())
        .overlay(Capsule().stroke(.white, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bay Wheels dock \(station.name), \(bikes) bikes, \(station.spacesAvailable ?? 0) free docks")
    }
}
