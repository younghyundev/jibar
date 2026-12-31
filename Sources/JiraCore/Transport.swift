import Foundation

public protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// A GET that gives up on anything but an image of at most `limit` bytes, before reading it all.
    func image(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse)
    /// Sends `body`, and tells how much of it has gone, from 0 to 1.
    func upload(_ request: URLRequest, _ body: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, HTTPURLResponse)
    /// Only the head of the answer. A redirect is the answer then, and isn't followed.
    func head(of request: URLRequest) async throws -> HTTPURLResponse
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

    public func upload(_ request: URLRequest, _ body: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.upload(for: request, from: body, delegate: Staying(progress: progress))
        guard let http = response as? HTTPURLResponse else { throw JiraError.badResponse }
        return (data, http)
    }

    public func head(of request: URLRequest) async throws -> HTTPURLResponse {
        let (bytes, response) = try await session.bytes(for: request, delegate: Staying { _ in })
        bytes.task.cancel()
        guard let http = response as? HTTPURLResponse else { throw JiraError.badResponse }
        return http
    }

    /// For a request that goes nowhere else.
    private final class Staying: NSObject, URLSessionTaskDelegate {
        private let progress: @Sendable (Double) -> Void
        init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData sent: Int64, totalBytesSent all: Int64, totalBytesExpectedToSend expected: Int64) {
            if expected > 0 { progress(min(Double(all) / Double(expected), 1)) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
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
