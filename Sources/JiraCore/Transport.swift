import Foundation

public protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// A GET that gives up on anything but an image of at most `limit` bytes, before reading it all.
    func image(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse)
}

public final class NetworkTransport: NSObject, Transport, URLSessionTaskDelegate {
    private let session: URLSession
    private let mayRedirect: @Sendable (URL) -> Bool

    public init(mayRedirect: @escaping @Sendable (URL) -> Bool = { _ in true }) {
        self.mayRedirect = mayRedirect
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse else { throw JiraError.badResponse }
        return (data, http)
    }

    public func image(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse else { throw JiraError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            bytes.task.cancel()
            return (Data(), http)
        }
        guard http.mimeType?.hasPrefix("image/") == true, http.expectedContentLength <= Int64(limit) else {
            bytes.task.cancel()
            throw JiraError.badResponse
        }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            guard data.count <= limit else {
                bytes.task.cancel()
                throw JiraError.badResponse
            }
        }
        return (data, http)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, mayRedirect(url) else { return nil }
        return Self.redirected(request, from: response.url, method: task.originalRequest?.httpMethod)
    }

    /// Attachments redirect to a media host. The token must not follow them there, and a write
    /// (a comment's text) follows no redirect at all.
    static func redirected(_ request: URLRequest, from origin: URL?, method: String?) -> URLRequest? {
        guard method == nil || method == "GET", request.url?.scheme == "https" else { return nil }
        var request = request
        if request.url?.host() != origin?.host() { request.setValue(nil, forHTTPHeaderField: "Authorization") }
        return request
    }
}
