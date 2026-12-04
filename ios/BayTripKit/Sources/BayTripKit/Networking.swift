import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPResponse: Sendable {
    public var statusCode: Int
    public var body: Data

    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

/// Sends HTTP requests. The clients talk to this protocol, so tests can answer with canned responses.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

/// The real thing.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        // A data task wrapped by hand: works the same with Foundation on Apple platforms and on Linux.
        let box = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HTTPResponse, Error>) in
                let task = session.dataTask(with: request) { data, response, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let http = response as? HTTPURLResponse {
                        continuation.resume(returning: HTTPResponse(statusCode: http.statusCode, body: data ?? Data()))
                    } else {
                        continuation.resume(throwing: URLError(.badServerResponse))
                    }
                }
                box.set(task)
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
    }

    private final class TaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDataTask?
        private var cancelled = false

        func set(_ task: URLSessionDataTask) {
            lock.lock()
            self.task = task
            let cancelNow = cancelled
            lock.unlock()
            if cancelNow { task.cancel() }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let task = self.task
            lock.unlock()
            task?.cancel()
        }
    }
}

public enum BackendError: Error, Equatable, LocalizedError, Sendable {
    /// The server answered with something other than 200 and no GraphQL error message.
    case http(status: Int, message: String?)
    /// GraphQL errors without usable data.
    case graphQL(messages: [String])
    /// The answer could not be read.
    case invalidResponse(String)
    case invalidURL(String)

    public var errorDescription: String? {
        switch self {
        case .http(let status, let message):
            if let message, !message.isEmpty { return message }
            return "The server answered with an error (HTTP \(status))."
        case .graphQL(let messages):
            return messages.first ?? "The trip planner reported an error."
        case .invalidResponse:
            return "The server's answer could not be read."
        case .invalidURL(let text):
            return "\"\(text)\" is not a valid server address."
        }
    }
}

/// Where the backend lives. Base URLs come from configuration, see docs/API.md.
public struct ServiceEndpoints: Codable, Equatable, Sendable {
    public static let graphQLPath = "otp/routers/default/index/graphql"
    public static let geocoderPath = "v1"

    /// e.g. `http://localhost:8085` (the trip-proxy)
    public var tripPlanningBaseURL: String
    /// e.g. `http://localhost:4000` (Pelias)
    public var geocoderBaseURL: String

    public init(tripPlanningBaseURL: String, geocoderBaseURL: String) {
        self.tripPlanningBaseURL = tripPlanningBaseURL
        self.geocoderBaseURL = geocoderBaseURL
    }

    /// The project's own server: trip planning and the geocoder behind one address (docs/DEPLOY.md).
    public static let hosted = ServiceEndpoints(tripPlanningBaseURL: "https://trip.nash.engineering", geocoderBaseURL: "https://trip.nash.engineering")

    /// A stack started with `make start` on the same Mac, as seen from the simulator.
    public static let localStack = ServiceEndpoints(tripPlanningBaseURL: "http://localhost:8085", geocoderBaseURL: "http://localhost:4000")

    public func graphQLURL() throws -> URL {
        try ServiceEndpoints.url(base: tripPlanningBaseURL, path: ServiceEndpoints.graphQLPath)
    }

    public func geocoderURL() throws -> URL {
        try ServiceEndpoints.url(base: geocoderBaseURL, path: ServiceEndpoints.geocoderPath)
    }

    /// Joins a base URL typed by a person (spaces, trailing slashes, or already including the path) with a path.
    static func url(base: String, path: String) throws -> URL {
        var text = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { throw BackendError.invalidURL(base) }
        if !text.hasSuffix("/" + path) { text += "/" + path }
        guard let url = URL(string: text) else { throw BackendError.invalidURL(base) }
        return url
    }
}
