import Foundation
import Testing

@MainActor @Suite struct PlayerTests {
    let web = FakeWeb()
    let store = FakeStore()
    let app = FakeApp(.success(Playback(playing: true, position: 1, duration: 200, title: "Song")))
    let settings: UserDefaults

    init() {
        let name = "spot-thing.tests.\(UUID())"
        settings = UserDefaults(suiteName: name)!
        settings.removePersistentDomain(forName: name)
    }

    private func player() -> Player {
        Player(app: app, store: store, fetch: web.fetch, settings: settings) { _ in }
    }

    private func wait(_ what: Comment, for condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), what)
    }

    @Test func welcomesNewUsersOnce() async {
        let first = player()
        first.start()
        #expect(first.screen == .welcome)
        first.use(.app)
        await wait("shows the song") { first.screen == .player }
        let second = player()
        second.start()
        #expect(second.screen == .loading && second.source == .app)
    }

    @Test func controlsTheSpotifyApp() async {
        let player = player()
        player.use(.app)
        await wait("shows the song") { player.playback?.title == "Song" }
        player.playOrPause()
        #expect(player.playback?.playing == false) // straight away
        player.toggleShuffle()
        player.cycleRepeat()
        #expect(player.playback?.repeatMode == .context)
        player.next()
        await wait("shows the next song") { player.playback?.title == "Next song" }
        #expect(player.playback?.playing == false && player.playback?.shuffle == true)
        #expect(Set(app.sent.map { "\($0)" }).count == 4)
    }

    @Test func explainsWhyThereIsNothingToShow() async {
        let player = player()
        app.now(.success(nil))
        player.use(.app)
        await wait("nothing playing") { player.screen == .idle(.nothing) }
        for (problem, reason) in [(SpotifyAppProblem.closed, Idle.closed), (.denied, .denied), (.missing, .missing)] {
            app.now(.failure(problem))
            player.use(.app)
            await wait("\(reason)") { player.screen == .idle(reason) }
        }
        app.now(.failure(.failed("slow")))
        player.use(.app)
        await wait("says what happened") { player.notice == "Spotify didn't respond: slow" }
    }

    @Test func stopsCheckingWhileHidden() async {
        let player = player()
        player.use(.app)
        await wait("shows the song") { player.screen == .player }
        player.windowBecame(visible: false)
        try? await Task.sleep(for: .milliseconds(100))
        app.now(.success(Playback(title: "Later")))
        player.spotifyAppChanged()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(player.playback?.title == "Song")
        player.windowBecame(visible: true)
        await wait("catches up") { player.playback?.title == "Later" }
    }

    @Test func usesASavedAccount() async {
        settings.set("id", forKey: "clientID")
        store.save("r1")
        web.on(tokenRoute, 200, tokenReply("a1"))
        web.on("GET /v1/me/player", 200, trackReply)
        web.on("GET /v1/me/library/contains", 200, "[false]")
        web.on("PUT /v1/me/library", 500, "")
        let player = player()
        player.use(.account)
        await wait("shows the track") { player.playback?.title == "Fade Away" }
        await wait("knows it isn't saved") { player.saved == false }
        player.toggleSaved()
        #expect(player.saved == true)
        await wait("puts the heart back when saving fails") { player.saved == false && player.notice != nil }

        player.logOut()
        #expect(player.screen == .setup && player.playback == nil)
        await wait("forgets the login") { store.load() == nil }
    }

    @Test func asksForAClientID() async {
        let player = player()
        player.use(.account)
        await wait("asks to log in") { player.screen == .setup }
        player.clientID = "not a client id"
        player.logIn()
        #expect(player.screen == .setup && player.notice?.contains("32-character") == true)
        player.use(.app) // still able to go back
        await wait("shows the song") { player.screen == .player }
    }

    @Test func explainsFailedRequests() {
        #expect(Player.problem(SpotifyError(message: "", status: 429, retryAfter: 90)).retryIn == 90)
        #expect(Player.problem(SpotifyError(message: "", status: 429, reason: "QUOTA_EXCEEDED")).retryIn == 600)
        #expect(Player.problem(URLError(.notConnectedToInternet)).message.contains("Can't reach"))
        #expect(Player.commandProblem(SpotifyError(message: "", status: 403, reason: "PREMIUM_REQUIRED")).contains("Premium"))
        #expect(Player.commandProblem(SpotifyError(message: "", status: 404)).contains("device"))
    }
}
