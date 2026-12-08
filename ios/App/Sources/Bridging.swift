import BayTripKit
import MapKit
import SwiftUI

// Conversions between the UI-free types of BayTripKit and SwiftUI / MapKit.

extension Color {
    init(_ rgb: RGBColor) {
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

extension Coordinate {
    var location: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

extension BoundingBox {
    init(_ region: MKCoordinateRegion) {
        self.init(
            center: Coordinate(lat: region.center.latitude, lon: region.center.longitude),
            latitudeDelta: region.span.latitudeDelta,
            longitudeDelta: region.span.longitudeDelta)
    }

    var region: MKCoordinateRegion {
        MKCoordinateRegion(
            center: center.location,
            span: MKCoordinateSpan(latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta))
    }
}

extension Binding {
    /// A switch for the membership of an element in a set.
    static func contains<Element: Hashable>(_ element: Element, in set: Binding<Set<Element>>, inverted: Bool = false) -> Binding<Bool>
    where Value == Bool {
        Binding<Bool>(
            get: { set.wrappedValue.contains(element) != inverted },
            set: { isOn in
                if isOn != inverted {
                    set.wrappedValue.insert(element)
                } else {
                    set.wrappedValue.remove(element)
                }
            })
    }
}

/// A vehicle of the trip on the map: the line's badge in its colour, pointing the way it is heading.
struct VehicleMarker: View {
    let vehicle: TripVehicle
    /// Seconds between positions from the backend: how long the ring takes to run down.
    let interval: TimeInterval

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let diameter: CGFloat = 30
    private static let ringWidth: CGFloat = 3.5

    var body: some View {
        let presentation = LegPresentation(vehicle.leg)
        let countdown = vehicle.countdown(interval: interval)
        // One schedule drives the ring; nothing is kept per marker. With Reduce Motion the ring moves in
        // eight steps instead of sweeping, so it is looked at less often.
        TimelineView(.periodic(from: .now, by: reduceMotion ? 5 : 1)) { timeline in
            let fraction = reduceMotion
                ? countdown.steppedFraction(now: timeline.date)
                : countdown.remainingFraction(now: timeline.date)
            VStack(spacing: 2) {
                ZStack {
                    Circle()
                        .fill(Color(presentation.color))
                        .padding(Self.ringWidth - 0.5)
                    // White is the time used up; blue is what is left before the next position. The white
                    // grows clockwise from 12 o'clock, like the hand of a clock.
                    Circle()
                        .inset(by: Self.ringWidth / 2)
                        .stroke(.white, lineWidth: Self.ringWidth)
                    Circle()
                        .inset(by: Self.ringWidth / 2)
                        .trim(from: 1 - fraction, to: 1)
                        .stroke(.blue, style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .linear(duration: 1), value: fraction)
                    Image(systemName: presentation.symbolName)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(presentation.textColor))
                }
                .frame(width: Self.diameter, height: Self.diameter)
                .shadow(radius: 2)

                Text(vehicle.badge)
                    .font(.caption2.weight(.bold))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .foregroundStyle(Color(presentation.textColor))
                    .background(Color(presentation.color), in: Capsule())
                    .overlay(Capsule().stroke(.white, lineWidth: 1))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(presentation.modeLabel) \(vehicle.badge)\(vehicle.stopText.map { ", \($0)" } ?? ""), \(countdown.accessibilityText(now: timeline.date))")
        }
        .accessibilityIdentifier("vehicle-marker")
    }
}
