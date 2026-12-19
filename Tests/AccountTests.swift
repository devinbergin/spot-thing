import Foundation
import Testing

@Suite struct AccountTests {
    let web = FakeWeb()
    let store = FakeStore("r1")

    private func account() async throws -> SpotifyAccount {
        let session = Session(store: store, fetch: web.fetch)
        #expect(try await session.restore(clientID: "id"))
        return SpotifyAccount(session: session, fetch: web.fetch)
    }

    @Test func sendsEachControl() async throws {
        web.on(tokenRoute, 200, tokenReply("a1"))
        for route in ["PUT play", "PUT pause", "POST next", "POST previous", "PUT shuffle", "PUT repeat"] {
            web.on(route.replacing(" ", with: " /v1/me/player/"), 204)
        }
        let account = try await account()
        for command in [Command.play, .pause, .next, .previous, .shuffle(true), .repeatMode(.track)] {
            try await account.send(command)
        }
        #expect(web.requests("PUT /v1/me/player/shuffle").first?.url?.query() == "state=true")
        #expect(web.requests("PUT /v1/me/player/repeat").first?.url?.query() == "state=track")
        let play = web.requests("PUT /v1/me/player/play").first
        #expect(play?.value(forHTTPHeaderField: "Authorization") == "Bearer a1")
    }

    @Test func readsNothingPlayingAndTheLibrary() async throws {
        web.on(tokenRoute, 200, tokenReply("a1"))
        web.on("GET /v1/me/player", 204)
        web.on("GET /v1/me/library/contains", 200, "[true]")
        let account = try await account()
        #expect(try await account.read() == nil)
        #expect(try await account.isSaved("spotify:track:1"))
        #expect(web.requests("GET /v1/me/library/contains").first?.url?.query() == "uris=spotify:track:1")
    }

    @Test func refreshesOnceWhenATokenIsRejected() async throws {
        web.on(tokenRoute, 200, tokenReply("a1"))
        web.on(tokenRoute, 200, tokenReply("a2", refresh: "r2"))
        web.on("GET /v1/me/player", 401)
        web.on("GET /v1/me/player", 200, trackReply)
        let playback = try await account().read()
        #expect(playback?.title == "Fade Away")
        let last = web.requests("GET /v1/me/player").last
        #expect(last?.value(forHTTPHeaderField: "Authorization") == "Bearer a2")
        #expect(store.load() == "r2") // the replaced refresh token is kept
    }

    @Test func neverRefreshesTwiceAtOnce() async throws {
        web.on(tokenRoute, 200, tokenReply("a1"))
        web.on("GET /v1/me/player", 204)
        let account = try await account()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<10 { group.addTask { _ = try await account.read() } }
            try await group.waitForAll()
        }
        #expect(web.requests(tokenRoute).count == 1)
    }

    @Test func asksForLoginWhenItHasExpired() async throws {
        web.on(tokenRoute, 400, #"{"error":"invalid_grant"}"#)
        let account = try await account()
        await #expect(throws: LoginRequired.self) { try await account.read() }
        #expect(store.load() == nil)
    }

    @Test func keepsTheLoginWhenSpotifyIsDown() async throws {
        web.on(tokenRoute, 503)
        let account = try await account()
        await #expect(throws: LoginFailed.self) { try await account.read() }
        #expect(store.load() == "r1")
    }

    @Test func explainsProblems() async throws {
        web.on(tokenRoute, 200, tokenReply("a1"))
        web.on("PUT /v1/me/player/play", 403, #"{"error":{"message":"No","reason":"PREMIUM_REQUIRED"}}"#)
        web.on("GET /v1/me/player", 429, "", ["Retry-After": "90"])
        let account = try await account()
        await #expect(throws: SpotifyError(message: "No", status: 403, reason: "PREMIUM_REQUIRED")) {
            try await account.send(.play)
        }
        await #expect(throws: SpotifyError(message: "Spotify error 429", status: 429, retryAfter: 90)) {
            try await account.read()
        }
    }
}

// These share port 8888 and the Keychain, so they take turns.
@Suite(.serialized) struct LoginTests {
    private func get(_ port: UInt16, _ path: String) async -> Int? {
        let url = URL(string: "http://127.0.0.1:\(port)\(path)")!
        return (try? await URLSession.shared.data(from: url).1 as? HTTPURLResponse)?.statusCode
    }

    /// Approves the login the way the browser would, after some noise.
    @Test func logsIn() async throws {
        let web = FakeWeb(), store = FakeStore()
        web.on(tokenRoute, 200, tokenReply("a1", refresh: "r1"))
        let session = Session(store: store, fetch: web.fetch)
        try await session.login(clientID: "my-id") { page in
            let sent = URLComponents(url: page, resolvingAgainstBaseURL: false)!.queryItems!
                .reduce(into: [:]) { $0[$1.name] = $1.value }
            #expect(page.host() == "accounts.spotify.com")
            #expect(sent["client_id"] == "my-id" && sent["code_challenge_method"] == "S256")
            let redirect = URL(string: sent["redirect_uri"]!)!
            #expect(redirect.path() == "/callback" && redirect.host() == "127.0.0.1")
            let port = UInt16(redirect.port!)
            Task {
                #expect(await get(port, "/favicon.ico") == 404)
                #expect(await get(port, "/callback?code=evil&state=wrong") == 404)
                #expect(await get(port, "/callback?code=good%2B1&state=\(sent["state"]!)") == 200)
            }
        }
        let body = String(decoding: web.requests(tokenRoute).first!.httpBody!, as: UTF8.self)
        #expect(body.contains("code=good%2B1") && body.contains("code_verifier=") && body.contains("client_id=my-id"))
        #expect(!body.contains("secret"))
        #expect(store.load() == "r1")
        #expect(try await session.accessToken() == "a1")
    }

    @Test func usesAnotherPortWhenItsOwnIsBusy() async throws {
        let first = try await LoginListener.start(state: "s")
        let second = try await LoginListener.start(state: "s")
        defer { first.stop(); second.stop() }
        #expect(second.port != first.port && second.port != 0)
        async let reply = second.redirect(timeout: .seconds(20))
        #expect(await get(second.port, "/callback?error=access_denied&state=s") == 200)
        let answer = try await reply
        #expect(answer["error"] == "access_denied")
    }

    @Test func stopsWhenCancelledOrOutOfTime() async throws {
        let listener = try await LoginListener.start(state: "s")
        defer { listener.stop() }
        await #expect(throws: LoginFailed.self) { try await listener.redirect(timeout: .milliseconds(20)) }
        let waiting = Task { try await listener.redirect() }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
    }

    @Test func onlyAcceptsOurRedirect() {
        #expect(redirectQuery("GET /callback?code=abc&state=s1 HTTP/1.1", state: "s1")?["code"] == "abc")
        #expect(redirectQuery("GET /callback?code=abc&state=s1 HTTP/1.1", state: "other") == nil)
        #expect(redirectQuery("GET /callback?code=abc HTTP/1.1", state: "s1") == nil)
        #expect(redirectQuery("GET /callback?code=a&state= HTTP/1.1", state: "") == nil)
        #expect(redirectQuery("POST /callback?state=s1 HTTP/1.1", state: "s1") == nil)
        #expect(redirectQuery("GET /favicon.ico HTTP/1.1", state: "s1") == nil)
    }

    /// The example from RFC 7636.
    @Test func makesTheRightChallenge() {
        #expect(challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
            == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func keepsTheLoginInTheKeychain() throws {
        let store = KeychainTokenStore(service: "com.devinbergin.spot-thing.tests")
        try store.delete()
        defer { try? store.delete() }
        #expect(try store.load() == nil)
        try store.save("one")
        try store.save("two")
        #expect(try store.load() == "two")
        try store.delete()
        #expect(try store.load() == nil)
    }
}
