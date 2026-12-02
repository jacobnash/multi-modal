// NOT YET COMPILED, see ios/README.md.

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
