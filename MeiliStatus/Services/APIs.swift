import Foundation

enum APIError: LocalizedError {
    case http(status: Int, message: String?)
    case invalidURL
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .http(let status, let message):
            if let message, !message.isEmpty { return message }
            switch status {
            case 401: return "The token was refused (401). Check it in Settings."
            case 403: return "The token isn't allowed to read this (403)."
            case 404: return "Not found (404)."
            default: return "Request failed (HTTP \(status))."
            }
        case .invalidURL: return "Invalid URL."
        case .decoding(let detail): return "Unexpected response: \(detail)"
        }
    }

    var status: Int? {
        if case .http(let status, _) = self { return status }
        return nil
    }
}

/// Shared request plumbing: bearer auth, timeouts, error bodies, lenient decoding errors.
struct HTTPClient {
    /// No cache: everything here is fetched to be current, and account data shouldn't be left on disk.
    static let uncached: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    var session: URLSession = HTTPClient.uncached

    func data(_ url: URL, token: String?) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let body = try? JSONDecoder().decode(ManagementErrorBody.self, from: data)
            throw APIError.http(status: status, message: body?.message)
        }
        return data
    }

    func get<T: Decodable>(_ url: URL, token: String?, as type: T.Type = T.self) async throws -> T {
        let data = try await data(url, token: token)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch let DecodingError.keyNotFound(key, context) {
            throw APIError.decoding("missing \(([key] + context.codingPath).map(\.stringValue).reversed().joined(separator: "."))")
        } catch let DecodingError.typeMismatch(_, context) {
            throw APIError.decoding("wrong type at \(context.codingPath.map(\.stringValue).joined(separator: "."))")
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }
}

/// Meilisearch Cloud Management API. Read-only routes only.
struct ManagementAPI {
    let token: String
    var base = URL(string: "https://api.meilisearch.com/api/v2")!
    var http = HTTPClient()

    private func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return components.url!
    }

    func me() async throws -> CloudUser { try await http.get(url("me"), token: token) }

    func teams() async throws -> [CloudTeam] {
        try await http.get(url("teams", ["limit": "100"]), token: token, as: ListEnvelope<CloudTeam>.self).results
    }

    func regions() async throws -> [CloudRegion] {
        // Some list routes are paginated and some aren't; accept either.
        let data = try await http.data(url("regions", ["limit": "100"]), token: token)
        if let page = try? JSONDecoder().decode(ListEnvelope<CloudRegion>.self, from: data) { return page.results }
        return (try? JSONDecoder().decode([CloudRegion].self, from: data)) ?? []
    }

    func projects() async throws -> [CloudProject] {
        var all: [CloudProject] = []
        var offset = 0
        while true {
            let page = try await http.get(url("projects", ["limit": "100", "offset": String(offset)]), token: token,
                                          as: ListEnvelope<CloudProject>.self)
            all += page.results
            offset += page.results.count
            if page.results.isEmpty || offset >= (page.total ?? 0) { break }
        }
        return all
    }

    func usage(projectId: FlexID, from: String, to: String) async throws -> ProjectUsage {
        try await http.get(url("projects/\(projectId)/usage", ["from": from, "to": to]), token: token)
    }

    func cost(projectId: FlexID, from: String, to: String) async throws -> ProjectCost {
        try await http.get(url("projects/\(projectId)/cost", ["from": from, "to": to]), token: token)
    }

    /// Raw bodies for `--dump`, so field names and units can be checked against what the API really sends.
    func raw(_ path: String, _ query: [String: String] = [:]) async throws -> Data {
        try await http.data(url(path, query), token: token)
    }
}

/// A single Meilisearch instance (a Cloud project's URL), with a read-only API key.
struct InstanceAPI {
    let baseURL: URL
    let key: String?
    var http = HTTPClient()

    private func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return components.url!
    }

    /// No key needed.
    func health() async throws -> InstanceHealth { try await http.get(url("health"), token: nil) }

    func stats() async throws -> InstanceStats { try await http.get(url("stats"), token: key) }

    func version() async throws -> InstanceVersion { try await http.get(url("version"), token: key) }

    func failedTasks(since: Date, limit: Int = 20) async throws -> TaskList {
        try await http.get(url("tasks", [
            "statuses": "failed",
            "limit": String(limit),
            "afterEnqueuedAt": Formatting.isoNoFraction.string(from: since),
        ]), token: key)
    }

    func pendingTasks() async throws -> TaskList {
        try await http.get(url("tasks", ["statuses": "enqueued,processing", "limit": "1"]), token: key)
    }
}

struct StatusPageAPI {
    /// `/index.json` redirects here.
    var url = URL(string: "https://status.meilisearch.com/en/index.json")!
    var http = HTTPClient()

    func summary() async throws -> BetterStackStatus { try await http.get(url, token: nil) }
}
