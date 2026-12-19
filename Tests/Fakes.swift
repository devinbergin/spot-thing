import Foundation

/// Stands in for Spotify's servers: answers each request and remembers it.
final class FakeWeb: @unchecked Sendable {
    typealias Answer = (status: Int, body: String, headers: [String: String])
    private let lock = NSLock()
    private var log: [URLRequest] = []
    private var answers: [String: [Answer]] = [:]

    /// Queues a reply to "METHOD /path". The last one queued repeats.
    func on(_ route: String, _ status: Int = 200, _ body: String = "", _ headers: [String: String] = [:]) {
        lock.withLock { answers[route, default: []].append((status, body, headers)) }
    }

    func requests(_ route: String) -> [URLRequest] {
        lock.withLock { log.filter { Self.route($0) == route } }
    }

    private static func route(_ request: URLRequest) -> String {
        "\(request.httpMethod ?? "GET") \(request.url?.path() ?? "")"
    }

    var fetch: Fetch {
        { request in
            let answer: Answer = self.lock.withLock {
                self.log.append(request)
                let route = Self.route(request)
                guard let queued = self.answers[route], let first = queued.first else { return (404, "{}", [:]) }
                if queued.count > 1 { self.answers[route]?.removeFirst() }
                return first
            }
            let response = HTTPURLResponse(
                url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!
            return (Data(answer.body.utf8), response)
        }
    }
}

final class FakeStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    init(_ value: String? = nil) { self.value = value }
    func load() -> String? { lock.withLock { value } }
    func save(_ token: String) { lock.withLock { value = token } }
    func delete() { lock.withLock { value = nil } }
}

/// Stands in for the Spotify app.
final class FakeApp: PlaybackSource, @unchecked Sendable {
    let repeatModes = [RepeatMode.off, .context]
    private let lock = NSLock()
    private var answer: Result<Playback?, SpotifyAppProblem>
    private var commands: [Command] = []

    init(_ answer: Result<Playback?, SpotifyAppProblem>) { self.answer = answer }
    var sent: [Command] { lock.withLock { commands } }
    func now(_ answer: Result<Playback?, SpotifyAppProblem>) { lock.withLock { self.answer = answer } }
    func read() async throws -> Playback? { try lock.withLock { answer }.get() }
    func pollDelay(_ playback: Playback?) -> TimeInterval { 0.05 }

    func send(_ command: Command) async throws {
        try lock.withLock {
            commands.append(command)
            guard case .success(var playback?) = answer else { return _ = try answer.get() }
            switch command {
            case .play: playback.playing = true
            case .pause: playback.playing = false
            case .shuffle(let on): playback.shuffle = on
            case .repeatMode(let mode): playback.repeatMode = mode
            case .next: playback.title = "Next song"
            case .previous: playback.title = "Previous song"
            }
            answer = .success(playback)
        }
    }
}

let tokenRoute = "POST /api/token"
func tokenReply(_ access: String, refresh: String? = nil) -> String {
    #"{"access_token":"\#(access)","expires_in":3600\#(refresh.map { #","refresh_token":"\#($0)""# } ?? "")}"#
}

let trackReply = """
    {"is_playing":true,"shuffle_state":true,"repeat_state":"track","progress_ms":1000,"currently_playing_type":"track",
    "item":{"type":"track","uri":"spotify:track:1","name":"Fade Away","duration_ms":200000,"external_urls":{"spotify":"https://s/t"},
    "artists":[{"name":"Logic","external_urls":{"spotify":"https://s/a"}},{"name":"Guest","external_urls":{"spotify":"https://s/g"}}],
    "album":{"name":"The Incredible True Story","images":[{"url":"https://i/big"},{"url":"https://i/small"}],"external_urls":{"spotify":"https://s/al"}}}}
    """
