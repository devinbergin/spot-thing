import Foundation
import Network

/// Catches Spotify's login redirect.
///
/// Spotify sends the browser back to http://127.0.0.1:<port>/callback once the
/// user approves the app. We listen on that address just long enough to read it.
final class LoginListener: Sendable {
    /// The port in the redirect URI registered in the Spotify dashboard.
    static let preferredPort: UInt16 = 8888

    let port: UInt16
    private let listener: NWListener
    private let redirects: AsyncStream<[String: String]>

    /// Spotify lets PKCE logins use any loopback port, so a busy 8888 is fine.
    static func start(state: String) async throws -> LoginListener {
        do {
            return try await LoginListener(port: preferredPort, state: state)
        } catch is NWError {
            return try await LoginListener(port: 0, state: state)
        }
    }

    init(port: UInt16, state: String) async throws {
        let parameters = NWParameters.tcp
        // Only this Mac can connect.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .init(rawValue: port)!)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "Spotify login")
        let (redirects, found) = AsyncStream<[String: String]>.makeStream()

        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            // Browsers open spare connections and never use them.
            queue.asyncAfter(deadline: .now() + 10) { connection.cancel() }
            readRequest(from: connection) { request in
                let reply = redirectQuery(request, state: state)
                respond(to: connection, found: reply != nil)
                if let reply { found.yield(reply) }
            }
        }
        let ready = AsyncThrowingStream<Void, any Error> { result in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: result.yield()
                case .failed(let error), .waiting(let error): result.finish(throwing: error)
                case .cancelled: result.finish(throwing: CancellationError())
                default: break
                }
            }
        }
        listener.start(queue: queue)
        do {
            for try await _ in ready { break }
            try Task.checkCancellation()
        } catch {
            listener.cancel()
            throw error
        }
        self.listener = listener
        self.redirects = redirects
        self.port = listener.port?.rawValue ?? port
    }

    /// Waits for the redirect and returns what Spotify put in it.
    func redirect(timeout: Duration = .seconds(5 * 60)) async throws -> [String: String] {
        try await withThrowingTaskGroup(of: [String: String]?.self) { group in
            group.addTask { [redirects] in
                for await redirect in redirects { return redirect }
                return nil
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw LoginFailed(message: "The Spotify login timed out.")
            }
            defer { group.cancelAll() }
            guard let redirect = try await group.next() ?? nil else { throw CancellationError() }
            return redirect
        }
    }

    func stop() { listener.cancel() }
}

private func readRequest(
    from connection: NWConnection, soFar: Data = Data(), then: @escaping @Sendable (String) -> Void
) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, done, error in
        let request = soFar + (data ?? Data())
        if let end = request.firstRange(of: Data("\r\n".utf8)) {
            then(String(decoding: request[..<end.lowerBound], as: UTF8.self))
        } else if done || error != nil || request.count > 8192 { // no real redirect is that long
            connection.cancel()
        } else {
            readRequest(from: connection, soFar: request, then: then)
        }
    }
}

private func respond(to connection: NWConnection, found: Bool) {
    let message = found ? "All done. You can close this tab and go back to spot-thing." : "Nothing here."
    let response = """
        HTTP/1.1 \(found ? "200 OK" : "404 Not Found")\r
        Content-Type: text/plain; charset=utf-8\r
        Content-Length: \(message.utf8.count)\r
        Connection: close\r
        \r
        \(message)
        """
    connection.send(
        content: Data(response.utf8), contentContext: .finalMessage,
        completion: .contentProcessed { _ in connection.cancel() })
}

/// The values in `GET /callback?...`, if it carries the state we sent.
/// Checking it stops other pages from feeding us someone else's login.
func redirectQuery(_ requestLine: String, state: String) -> [String: String]? {
    let parts = requestLine.split(separator: " ")
    guard parts.count >= 2, parts[0] == "GET", !state.isEmpty,
          let address = URLComponents(string: String(parts[1])), address.path == "/callback"
    else { return nil }
    let values = Dictionary(
        (address.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    return values["state"] == state ? values : nil
}
