import CryptoKit
import Foundation

typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

let fetchFromNetwork: Fetch = { request in
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, response)
}

/// The user has to log in (again).
struct LoginRequired: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}
struct LoginFailed: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}

/// Logs in to Spotify and keeps a valid access token.
///
/// Uses PKCE, the login flow for desktop apps: there is no client secret.
/// https://developer.spotify.com/documentation/web-api/concepts/authorization-code-pkce-flow
actor Session {
    private static let scopes = [
        "user-read-playback-state", "user-modify-playback-state",
        "user-library-read", "user-library-modify",
    ]

    private let store: any TokenStore
    private let fetch: Fetch
    private var clientID = ""
    private var refreshToken: String?
    private var access: (token: String, expires: Date)?
    private var refreshing: Task<String, any Error>?

    init(store: any TokenStore = KeychainTokenStore(), fetch: @escaping Fetch = fetchFromNetwork) {
        self.store = store
        self.fetch = fetch
    }

    /// Picks up the saved login. Returns false if there isn't one.
    func restore(clientID: String) throws -> Bool {
        guard !clientID.isEmpty else { return false }
        self.clientID = clientID
        refreshToken = try store.load()
        return refreshToken != nil
    }

    /// Opens the browser and returns once the user has approved the app.
    func login(clientID: String, open: @Sendable (URL) async -> Void) async throws {
        let verifier = randomString(bytes: 64)
        let state = randomString(bytes: 16)
        let listener = try await LoginListener.start(state: state)
        defer { listener.stop() }
        let redirect = "http://127.0.0.1:\(listener.port)/callback"

        var page = URLComponents(string: "https://accounts.spotify.com/authorize")!
        page.percentEncodedQuery = formEncode([
            "client_id": clientID,
            "response_type": "code",
            "redirect_uri": redirect,
            "scope": Self.scopes.joined(separator: " "),
            "state": state,
            "code_challenge_method": "S256",
            "code_challenge": challenge(for: verifier),
        ])
        await open(page.url!)

        let reply = try await listener.redirect()
        guard let code = reply["code"] else {
            throw LoginFailed(message: reply["error"] == "access_denied"
                ? "Spotify access was declined."
                : "Spotify login failed: \(reply["error"] ?? "no code returned")")
        }
        self.clientID = clientID
        refreshToken = nil
        try await requestToken([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirect,
            "code_verifier": verifier,
        ])
    }

    func logout() throws {
        refreshToken = nil
        access = nil
        try store.delete()
    }

    /// A token that works now. Pass `rejected` if Spotify just refused that one.
    func accessToken(rejected: String? = nil) async throws -> String {
        // A minute early, so a request never goes out with a stale token.
        if let access, access.token != rejected, access.expires > Date.now + 60 { return access.token }

        // Spotify can replace the refresh token on use, so never refresh twice at once.
        if let refreshing { return try await refreshing.value }
        let task = Task { try await refresh() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func refresh() async throws -> String {
        guard let refreshToken else { throw LoginRequired(message: "Log in to Spotify to continue.") }
        return try await requestToken(["grant_type": "refresh_token", "refresh_token": refreshToken])
    }

    @discardableResult
    private func requestToken(_ parameters: [String: String]) async throws -> String {
        let startedWith = refreshToken
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(formEncode(parameters.merging(["client_id": clientID]) { $1 }).utf8)
        let (data, response) = try await fetch(request)
        // The user logged out, or logged in again, while we were waiting.
        guard refreshToken == startedWith else { throw LoginRequired(message: "Logged out.") }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        switch response.statusCode {
        case 200..<300:
            break
        case 400, 401:
            // invalid_grant: the login expired (180 days) or was revoked.
            if startedWith != nil {
                try? logout()
                throw LoginRequired(message: "Your Spotify login has expired. Please log in again.")
            }
            let problem = try? decoder.decode(TokenProblem.self, from: data)
            throw LoginFailed(message: problem?.error == "invalid_client"
                ? "Spotify does not recognise that Client ID."
                : "Spotify login failed: \(problem?.errorDescription ?? problem?.error ?? "\(response.statusCode)")")
        default:
            throw LoginFailed(message: "Spotify login is unavailable (\(response.statusCode)).")
        }

        let reply = try decoder.decode(TokenReply.self, from: data)
        access = (reply.accessToken, Date.now + reply.expiresIn)
        if let token = reply.refreshToken, token != refreshToken {
            refreshToken = token
            // If this fails the login still works until the app is closed.
            do { try store.save(token) } catch { NSLog("Couldn't save the Spotify login: \(error)") }
        }
        return reply.accessToken
    }
}

private struct TokenReply: Decodable {
    var accessToken: String
    var expiresIn: Double
    var refreshToken: String?
}

private struct TokenProblem: Decodable {
    var error: String?
    var errorDescription: String?
}

func challenge(for verifier: String) -> String {
    base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
}

private func randomString(bytes: Int) -> String {
    var generator = SystemRandomNumberGenerator() // cryptographically secure
    return base64URL(Data((0..<bytes).map { _ in UInt8.random(in: 0...255, using: &generator) }))
}

private func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
        .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
}

func formEncode(_ values: [String: String]) -> String {
    let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return values
        .map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: safe)!)" }
        .sorted().joined(separator: "&")
}
