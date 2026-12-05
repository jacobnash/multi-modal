import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Talks GraphQL to the trip-proxy / OpenTripPlanner.
public struct TripPlannerClient: Sendable {
    public let endpoint: URL
    private let transport: HTTPTransport

    public init(endpoint: URL, transport: HTTPTransport = URLSessionTransport()) {
        self.endpoint = endpoint
        self.transport = transport
    }

    public init(endpoints: ServiceEndpoints, transport: HTTPTransport = URLSessionTransport()) throws {
        self.init(endpoint: try endpoints.graphQLURL(), transport: transport)
    }

    // MARK: Queries

    public func plan(_ variables: PlanVariables) async throws -> Plan {
        let data: PlanData = try await perform(query: PlanQuery.text, variables: variables)
        guard let plan = data.plan else { throw BackendError.invalidResponse("The answer has no plan") }
        return plan
    }

    /// All bikeshare docks with live counts.
    public func bikeRentalStations() async throws -> [BikeRentalStation] {
        let data: BikeRentalStationsData = try await perform(query: PlanQuery.bikeRentalStations, variables: NoVariables?.none)
        return data.bikeRentalStations ?? []
    }

    /// The next departures of a stop with live predictions. `nil` if the stop does not exist.
    public func departures(stopID: String, count: Int = 5) async throws -> StopDepartures? {
        let data: StopDeparturesData = try await perform(
            query: PlanQuery.stopDepartures,
            variables: StopDeparturesVariables(id: stopID, numberOfDepartures: count))
        return data.stop
    }

    /// The live times of one vehicle at its stops. `serviceDate` is `YYYYMMDD`. `nil` if the trip is not known.
    public func tripTimes(tripID: String, serviceDate: String) async throws -> [TripStopTime]? {
        let data: TripTimesData = try await perform(
            query: PlanQuery.tripTimes, variables: TripTimesVariables(id: tripID, serviceDate: serviceDate))
        return data.trip?.stoptimesForDate
    }

    /// The positions of the vehicles on the same pattern as a trip (the trip's own vehicle among them, if it reports).
    public func vehiclePositions(tripID: String) async throws -> [VehiclePosition] {
        let data: VehiclePositionsData = try await perform(query: PlanQuery.vehiclePositions, variables: VehiclePositionsVariables(id: tripID))
        return data.trip?.pattern?.vehiclePositions ?? []
    }

    public func agencies() async throws -> [Agency] {
        let data: AgenciesData = try await perform(query: PlanQuery.agencies, variables: NoVariables?.none)
        return data.agencies ?? []
    }

    // MARK: Transport

    struct NoVariables: Encodable {}

    struct StopDeparturesVariables: Encodable {
        let id: String
        let numberOfDepartures: Int
    }

    struct VehiclePositionsVariables: Encodable {
        let id: String
    }

    struct TripTimesVariables: Encodable {
        let id: String
        let serviceDate: String
    }

    struct RequestBody<Variables: Encodable>: Encodable {
        let query: String
        let variables: Variables?
    }

    struct ResponseBody<T: Decodable>: Decodable {
        struct Message: Decodable {
            let message: String?
        }

        let data: T?
        let errors: [Message]?

        private enum CodingKeys: String, CodingKey { case data, errors }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            errors = try? container.decodeIfPresent([Message].self, forKey: .errors)
            // `data` may be null or partly null next to `errors`; that is decided by the caller.
            data = try container.decodeIfPresent(T.self, forKey: .data)
        }
    }

    /// The HTTP request for a query, as `POST {"query": ..., "variables": ...}`.
    public func request<Variables: Encodable>(query: String, variables: Variables?) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 60
        request.httpBody = try JSONEncoder().encode(RequestBody(query: query, variables: variables))
        return request
    }

    func perform<T: Decodable, Variables: Encodable>(query: String, variables: Variables?) async throws -> T {
        let response = try await transport.send(try request(query: query, variables: variables))
        return try TripPlannerClient.decode(T.self, from: response)
    }

    /// Reads a GraphQL answer. The router sometimes reports errors for single fields and still
    /// delivers the rest (see the samples), so `errors` only fail the call when there is no data.
    public static func decode<T: Decodable>(_ type: T.Type, from response: HTTPResponse) throws -> T {
        let body: ResponseBody<T>
        do {
            body = try JSONDecoder().decode(ResponseBody<T>.self, from: response.body)
        } catch {
            if response.statusCode != 200 {
                // For example the proxy's plain text "OpenTripPlanner is not reachable".
                let text = String(data: response.body.prefix(300), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                throw BackendError.http(status: response.statusCode, message: text.flatMap { $0.hasPrefix("<") ? nil : $0 })
            }
            throw BackendError.invalidResponse(String(describing: error))
        }
        let messages = (body.errors ?? []).compactMap(\.message)
        if let data = body.data, response.statusCode == 200 {
            return data
        }
        if !messages.isEmpty {
            throw BackendError.graphQL(messages: messages)
        }
        if response.statusCode != 200 {
            throw BackendError.http(status: response.statusCode, message: nil)
        }
        throw BackendError.invalidResponse("The answer has no data")
    }
}
