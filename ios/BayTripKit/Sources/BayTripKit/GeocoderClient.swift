import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Talks to the Pelias geocoder.
public struct GeocoderClient: Sendable {
    /// The geocoder's `/v1` URL.
    public let baseURL: URL
    /// Results are restricted to this area.
    public var bounds: BoundingBox?
    private let transport: HTTPTransport

    public init(baseURL: URL, bounds: BoundingBox? = .bayArea, transport: HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.bounds = bounds
        self.transport = transport
    }

    public init(endpoints: ServiceEndpoints, bounds: BoundingBox? = .bayArea, transport: HTTPTransport = URLSessionTransport()) throws {
        self.init(baseURL: try endpoints.geocoderURL(), bounds: bounds, transport: transport)
    }

    // MARK: Requests

    /// Suggestions while typing. `focus` ranks nearby results first.
    public func autocomplete(_ text: String, focus: Coordinate? = nil, size: Int = 8) async throws -> [GeocoderFeature] {
        try await fetch(try autocompleteURL(text, focus: focus, size: size))
    }

    /// A full query.
    public func search(_ text: String, focus: Coordinate? = nil, size: Int = 8) async throws -> [GeocoderFeature] {
        try await fetch(try searchURL(text, focus: focus, size: size))
    }

    /// "What is here".
    public func reverse(_ coordinate: Coordinate, size: Int = 1) async throws -> [GeocoderFeature] {
        try await fetch(try reverseURL(coordinate, size: size))
    }

    // MARK: URLs

    public func autocompleteURL(_ text: String, focus: Coordinate? = nil, size: Int = 8) throws -> URL {
        try url("autocomplete", [("text", text)] + focusItems(focus) + [("size", String(size))] + boundsItems())
    }

    public func searchURL(_ text: String, focus: Coordinate? = nil, size: Int = 8) throws -> URL {
        try url("search", [("text", text)] + focusItems(focus) + [("size", String(size))] + boundsItems())
    }

    public func reverseURL(_ coordinate: Coordinate, size: Int = 1) throws -> URL {
        try url("reverse", [("point.lat", "\(coordinate.lat)"), ("point.lon", "\(coordinate.lon)"), ("size", String(size))])
    }

    private func focusItems(_ focus: Coordinate?) -> [(String, String)] {
        guard let focus else { return [] }
        return [("focus.point.lat", "\(focus.lat)"), ("focus.point.lon", "\(focus.lon)")]
    }

    private func boundsItems() -> [(String, String)] {
        guard let bounds else { return [] }
        return [
            ("boundary.rect.min_lat", "\(bounds.minLat)"), ("boundary.rect.max_lat", "\(bounds.maxLat)"),
            ("boundary.rect.min_lon", "\(bounds.minLon)"), ("boundary.rect.max_lon", "\(bounds.maxLon)"),
        ]
    }

    private func url(_ path: String, _ items: [(String, String)]) throws -> URL {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw BackendError.invalidURL(baseURL.absoluteString)
        }
        components.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents leaves "+" alone, which servers read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw BackendError.invalidURL(baseURL.absoluteString) }
        return url
    }

    private func fetch(_ url: URL) async throws -> [GeocoderFeature] {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        let response = try await transport.send(request)
        return try GeocoderClient.decode(response)
    }

    public static func decode(_ response: HTTPResponse) throws -> [GeocoderFeature] {
        guard response.statusCode == 200 else {
            throw BackendError.http(status: response.statusCode, message: nil)
        }
        do {
            return try JSONDecoder().decode(GeocoderResponse.self, from: response.body).features
        } catch {
            throw BackendError.invalidResponse(String(describing: error))
        }
    }
}
