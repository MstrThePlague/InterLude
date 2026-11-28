//  HTTPServer.swift
//  InterLudeHTTP
//
//  The Linux server's web server: Hummingbird, bridged to InterLude's own request and response types.

import Foundation
import Hummingbird
import InterLudeCore

/// The portable counterpart of the Mac's LocalServer: Hummingbird on SwiftNIO, with the same handler shape, so the
/// session's routes and the remote's answer here exactly as they do on the Mac. Unlike LocalServer it keeps
/// connections alive, which suits a browser that fetches a playlist and a segment every few seconds.
public struct HTTPServer: Sendable {
    public typealias Handler = @Sendable (InterLudeCore.HTTPRequest) async -> InterLudeCore.HTTPResponse
    /// Answers with a stream of server-sent events, or nil to leave the request to the handler.
    public typealias EventsHandler = @Sendable (InterLudeCore.HTTPRequest) async -> AsyncStream<String>?

    /// The address to listen on; all of them by default.
    public let host: String
    public let port: Int
    private let handler: Handler
    private let events: EventsHandler

    public init(host: String = "0.0.0.0", port: Int, events: @escaping EventsHandler = { _ in nil }, handler: @escaping Handler) {
        self.host = host; self.port = port; self.events = events; self.handler = handler
    }

    /// Serves until the task is cancelled or the process is told to stop.
    public func run(onRunning: @escaping @Sendable () async -> Void = {}) async throws {
        let app = Application(responder: Bridge(handler: handler, events: events),
                              configuration: .init(address: .hostname(host, port: port), serverName: "InterLude"),
                              onServerRunning: { _ in await onRunning() })
        try await app.runService()
    }

    /// Turns Hummingbird's requests into InterLude's and the answers back again.
    private struct Bridge: HTTPResponder {
        typealias Context = BasicRequestContext
        let handler: Handler
        let events: EventsHandler

        func respond(to request: Request, context: Context) async throws -> Response {
            guard var req = InterLudeCore.HTTPRequest(requestLine: "\(request.method.rawValue) \(request.uri.description) HTTP/1.1") else {
                return Response(status: .methodNotAllowed)
            }
            for field in request.headers { req.headers[field.name.canonicalName] = field.value }
            // HTTP/1's Host header arrives as the authority, as in HTTP/2.
            if let authority = request.head.authority { req.headers["host"] = authority }
            if let stream = await events(req) {
                let headers: HTTPFields = [.contentType: "text/event-stream", .cacheControl: "no-cache"]
                return Response(status: .ok, headers: Self.secured(headers),
                                body: ResponseBody(asyncSequence: stream.map { ByteBuffer(string: $0) }))
            }
            let response = await handler(req)
            if let stream = response.stream {
                let headers: HTTPFields = [.contentType: response.contentType, .cacheControl: "no-cache"]
                return Response(status: .ok, headers: Self.secured(headers),
                                body: req.method == "HEAD" ? ResponseBody() : ResponseBody(asyncSequence: stream.map { ByteBuffer(bytes: $0) }))
            }
            var headers: HTTPFields = [.contentType: response.contentType, .accessControlAllowOrigin: "*"]
            if response.noCache { headers[.cacheControl] = "no-cache" }
            headers[.contentLength] = String(response.body.count)
            let body = req.method == "HEAD" ? ResponseBody() : ResponseBody(byteBuffer: ByteBuffer(bytes: response.body))
            return Response(status: .init(code: response.status), headers: Self.secured(headers), body: body)
        }

        /// `headers` with `HTTPResponse.securityHeaders` added.
        private static func secured(_ headers: HTTPFields) -> HTTPFields {
            var headers = headers
            for (name, value) in InterLudeCore.HTTPResponse.securityHeaders {
                if let field = HTTPFields.Element.Name(name) { headers[field] = value }
            }
            return headers
        }
    }
}
