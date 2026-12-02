import Foundation

/// Svarer på alle forespørsler til demoverten (`DemoMode.host`) fra `DemoServer`, uten nettverk. Registrert i
/// `protocolClasses` på sesjonene til APIClient, ImagePipeline og «Se sammen» (se `DemoURLProtocol.install`).
/// Andre verter slipper rett gjennom, så protokollen kan stå på hele tiden.
final class DemoURLProtocol: URLProtocol {
    /// Legger protokollen først i en sesjonskonfigurasjon.
    static func install(in configuration: URLSessionConfiguration) {
        configuration.protocolClasses = [DemoURLProtocol.self] + (configuration.protocolClasses ?? [])
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host()?.lowercased() == DemoMode.host
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = DemoServer.shared.respond(method: request.httpMethod ?? "GET", url: url, body: Self.body(of: request))
        let headers = [
            "Content-Type": response.contentType,
            "Content-Length": String(response.data.count),
            "Cache-Control": "no-store",
        ]
        guard let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
            return
        }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession gjør `httpBody` om til en strøm før den når protokollen – les den tilbake.
    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
