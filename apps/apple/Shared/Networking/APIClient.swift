import Foundation

enum APIError: LocalizedError, Sendable {
    case invalidURL
    case unauthorized
    case notFound
    case server(status: Int, message: String?)
    case decoding(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Ugyldig serveradresse."
        case .unauthorized: "Økten er utløpt. Logg inn på nytt."
        case .notFound: "Fant ikke innholdet på serveren."
        case .server(let status, let message): message ?? "Serveren svarte med feil (\(status))."
        case .decoding(let detail): "Uventet svar fra serveren. \(detail)"
        case .transport(let detail): "Får ikke kontakt med serveren. \(detail)"
        }
    }

    var isConnectivity: Bool {
        if case .transport = self { return true }
        return false
    }
}

/// Thin async/await client for the Skjold REST API. Value type, safe to pass between actors.
struct APIClient: Sendable {
    let baseURL: URL
    let token: String?
    /// Lokal forbindelse: ved nettverksfeil spør klienten `failover` om en annen adresse og prøver én gang til.
    /// false for sjekkene av selve rutene (ServerRoutes.probe) og for andre forsøk.
    var allowsFailover = true

    /// Settes av AppModel (ServerRoutes.recover): gir en ny adresse til samme server etter en nettverksfeil, eller nil.
    nonisolated(unsafe) static var failover: (@Sendable (URL) async -> URL?)?

    /// Feil der forespørselen aldri nådde serveren – da er det trygt å prøve en POST/PUT/DELETE på nytt.
    private static let neverReachedServer: [URLError.Code] = [
        .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet,
        .secureConnectionFailed, .appTransportSecurityRequiresSecureConnection,
    ]

    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = false
        config.requestCachePolicy = .useProtocolCachePolicy
        // «Prøv uten server»: forespørsler til demoverten besvares i appen (Shared/Demo).
        DemoURLProtocol.install(in: config)
        return URLSession(configuration: config, delegate: RedirectGuard.shared, delegateQueue: nil)
    }()

    // MARK: URL building

    /// Absolute URL for an API path (e.g. "/api/items/1"). Relative paths returned by the server may
    /// already contain a query string. When `authenticated` the token is appended as `token=` so the
    /// URL can be handed to AVPlayer / image loaders.
    func url(_ path: String, query: [URLQueryItem] = [], authenticated: Bool = false) -> URL? {
        var full: String
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            full = path
        } else {
            var base = baseURL.absoluteString
            while base.hasSuffix("/") { base.removeLast() }
            full = base + (path.hasPrefix("/") ? path : "/" + path)
        }
        guard var components = URLComponents(string: full) else { return nil }
        var pairs: [String] = []
        if let existing = components.percentEncodedQuery, !existing.isEmpty { pairs.append(existing) }
        for item in query {
            guard let value = item.value else { continue }
            pairs.append(Self.encode(item.name) + "=" + Self.encode(value))
        }
        let isOwnServer = !(path.hasPrefix("http://") || path.hasPrefix("https://"))
        // /api/images/* and /api/hls/* are public (the HLS session id is the capability).
        let isPublic = path.hasPrefix("/api/images/") || path.hasPrefix("/api/hls/")
        if authenticated, isOwnServer, !isPublic, let token {
            pairs.append("token=" + Self.encode(token))
        }
        components.percentEncodedQuery = pairs.isEmpty ? nil : pairs.joined(separator: "&")
        return components.url
    }

    /// URL for media consumed by AVPlayer (stream, HLS, downloads) – always carries the token.
    func mediaURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return url(path, authenticated: true)
    }

    /// Image URL with a width hint. External (absolute) URLs are returned untouched.
    func imageURL(_ path: String?, width: Int?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        var query: [URLQueryItem] = []
        if let width, !Self.hasWidth(path) { query.append(URLQueryItem(name: "w", value: String(width))) }
        return url(path, query: query, authenticated: true)
    }

    /// Om adressen alt har en egen `w`-parameter. Serveren kan sende stier med spørring (`…/poster?v=TAG`); bare et
    /// eget `w=` teller, ikke slutten av et annet navn (`preview=`).
    private static func hasWidth(_ path: String) -> Bool {
        guard let mark = path.firstIndex(of: "?") else { return false }
        return path[path.index(after: mark)...].split(separator: "&").contains { $0.hasPrefix("w=") }
    }

    private static let unreserved: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    /// Percent-encodes an id for use as a single path component.
    static func pathComponent(_ id: String) -> String {
        encode(id)
    }

    // MARK: Requests

    func makeRequest(_ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil) throws -> URLRequest {
        guard let url = url(path, query: query) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(body)
            } catch {
                throw APIError.decoding("Kunne ikke kode forespørselen.")
            }
        }
        return request
    }

    func data(_ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil) async throws -> Data {
        let request = try makeRequest(method, path, query: query, body: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            // Nettverksfeil (ikke HTTP-feil): sjekk rutene og prøv én gang til på en annen adresse til samme server.
            if let retry = await failoverClient(after: error, method: method, path: path) {
                return try await retry.data(method, path, query: query, body: body)
            }
            throw APIError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { return data }
        switch http.statusCode {
        case 200..<300:
            return data
        case 401:
            throw APIError.unauthorized
        case 404:
            throw APIError.notFound
        default:
            throw APIError.server(status: http.statusCode, message: Self.errorMessage(from: data))
        }
    }

    private func failoverClient(after error: Error, method: String, path: String) async -> APIClient? {
        guard allowsFailover, !Task.isCancelled, !DemoMode.isActive, let failover = Self.failover,
              !(path.hasPrefix("http://") || path.hasPrefix("https://")) else { return nil }
        if method != "GET" {
            // En POST kan ha kommet fram før forbindelsen brøt; send den bare på nytt når den aldri nådde serveren.
            guard let urlError = error as? URLError, Self.neverReachedServer.contains(urlError.code) else { return nil }
        }
        guard let next = await failover(baseURL), next.absoluteString != baseURL.absoluteString else { return nil }
        return APIClient(baseURL: next, token: token, allowsFailover: false)
    }

    func send<T: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil, as type: T.Type = T.self) async throws -> T {
        let data = try await self.data(method, path, query: query, body: body)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding(Self.describe(error))
        }
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type = T.self) async throws -> T {
        try await send("GET", path, query: query, as: type)
    }

    /// Fires a request and ignores the response body.
    func perform(_ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil) async throws {
        _ = try await self.data(method, path, query: query, body: body)
    }

    private static func errorMessage(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (text?.isEmpty == false && (text?.count ?? 0) < 200) ? text : nil
        }
        return (object["error"] as? String) ?? (object["message"] as? String)
    }

    private static func describe(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return error.localizedDescription }
        switch error {
        case .keyNotFound(let key, let ctx):
            return "Mangler felt «\(key.stringValue)» (\(ctx.codingPath.map(\.stringValue).joined(separator: ".")))."
        case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx), .dataCorrupted(let ctx):
            return "Feil i «\(ctx.codingPath.map(\.stringValue).joined(separator: "."))»."
        @unknown default:
            return error.localizedDescription
        }
    }
}

/// Empty / `{ ok: true }` bodies.
struct OKResponse: Decodable, Sendable {
    var ok: Bool?
}

/// Omdirigering til en annen vert, port eller protokoll: `Authorization`-headeren (tokenet) sendes ikke videre.
/// Hjemmenettet bruker http, så omdirigeringer tillates, men tokenet skal bare til serveren selv.
final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = RedirectGuard()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        Self.stripped(request, from: response.url ?? task.currentRequest?.url)
    }

    static func stripped(_ request: URLRequest, from previous: URL?) -> URLRequest {
        guard let next = request.url, let previous, sameOrigin(previous, next) else {
            var copy = request
            copy.setValue(nil, forHTTPHeaderField: "Authorization")
            return copy
        }
        return request
    }

    private static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == b.scheme?.lowercased()
            && a.host?.lowercased() == b.host?.lowercased()
            && a.port == b.port
    }
}
