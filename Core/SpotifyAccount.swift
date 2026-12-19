import Foundation

struct SpotifyError: Error, Equatable {
    var message: String
    var status: Int
    var reason: String?
    /// Seconds Spotify asked us to wait.
    var retryAfter: Double?
}

/// Reads and controls a Spotify account through the Web API, on any device.
struct SpotifyAccount: PlaybackSource {
    let session: Session
    var fetch: Fetch = fetchFromNetwork
    let repeatModes = [RepeatMode.off, .context, .track]

    func read() async throws -> Playback? {
        let body = try await call("GET", "player", ["additional_types": "track,episode"])
        // An empty reply means nothing is playing.
        return body.isEmpty ? nil : try PlayerReply(body).playback
    }

    func send(_ command: Command) async throws {
        switch command {
        case .play: _ = try await call("PUT", "player/play")
        case .pause: _ = try await call("PUT", "player/pause")
        case .next: _ = try await call("POST", "player/next")
        case .previous: _ = try await call("POST", "player/previous")
        case .shuffle(let on): _ = try await call("PUT", "player/shuffle", ["state": "\(on)"])
        case .repeatMode(let mode): _ = try await call("PUT", "player/repeat", ["state": mode.rawValue])
        }
    }

    /// Requests count against a quota, so the screen moves the progress bar
    /// itself and we only check in now and then.
    func pollDelay(_ playback: Playback?) -> TimeInterval {
        guard let playback else { return 10 }
        guard playback.playing else { return 8 }
        guard playback.duration > 0 else { return 5 }
        return min(max(playback.duration - playback.position + 0.5, 1), 5)
    }

    func isSaved(_ uri: String) async throws -> Bool {
        let body = try await call("GET", "library/contains", ["uris": uri])
        return try JSONDecoder().decode([Bool].self, from: body).first ?? false
    }

    func setSaved(_ uri: String, _ saved: Bool) async throws {
        _ = try await call(saved ? "PUT" : "DELETE", "library", ["uris": uri])
    }

    private func call(_ method: String, _ path: String, _ query: [String: String] = [:]) async throws -> Data {
        var url = URL(string: "https://api.spotify.com/v1/me/\(path)")!
        if !query.isEmpty {
            url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) })
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method

        let token = try await session.accessToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var (body, response) = try await fetch(request)
        if response.statusCode == 401 {
            let fresh = try await session.accessToken(rejected: token)
            request.setValue("Bearer \(fresh)", forHTTPHeaderField: "Authorization")
            (body, response) = try await fetch(request)
            if response.statusCode == 401 {
                throw LoginRequired(message: "Please log in to Spotify again.")
            }
        }
        if (200..<300).contains(response.statusCode) { return body }

        let problem = try? JSONDecoder().decode(ErrorReply.self, from: body).error
        throw SpotifyError(
            message: problem?.message ?? "Spotify error \(response.statusCode)",
            status: response.statusCode,
            reason: problem?.reason,
            retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
        )
    }
}

private struct ErrorReply: Decodable {
    struct Details: Decodable {
        var message: String?
        var reason: String?
    }
    var error: Details
}

/// Spotify's description of what's playing.
struct PlayerReply: Decodable {
    struct Links: Decodable { var spotify: URL? }
    struct Picture: Decodable { var url: URL? }
    struct Artist: Decodable {
        var name: String
        var externalUrls: Links?
    }
    /// An album, or a podcast.
    struct Collection: Decodable {
        var name: String?
        var images: [Picture]?
        var externalUrls: Links?
    }
    struct Item: Decodable {
        var type: String?
        var uri: String?
        var isLocal: Bool?
        var name: String
        var durationMs: Double?
        var externalUrls: Links?
        var artists: [Artist]?
        var album: Collection?
        var show: Collection?
        var images: [Picture]?
    }

    var isPlaying: Bool?
    var shuffleState: Bool?
    var repeatState: String?
    var progressMs: Double?
    var currentlyPlayingType: String?
    var item: Item?

    init(_ json: Data) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self = try decoder.decode(Self.self, from: json)
    }

    var playback: Playback? {
        var playback = Playback(
            playing: isPlaying ?? false,
            shuffle: shuffleState ?? false,
            repeatMode: repeatState.flatMap(RepeatMode.init) ?? .off,
            position: (progressMs ?? 0) / 1000
        )
        // Adverts, and the gap between tracks, arrive without an item.
        guard let item else {
            guard currentlyPlayingType == "ad" else { return nil }
            playback.title = "Advertisement"
            playback.artist = "Spotify"
            return playback
        }

        playback.title = item.name
        playback.titleURL = item.externalUrls?.spotify
        playback.duration = (item.durationMs ?? 0) / 1000
        // Files from the user's own computer can't be saved to the library.
        playback.uri = item.isLocal == true ? nil : item.uri
        if item.type == "episode" {
            let page = item.show?.externalUrls?.spotify
            playback.artist = item.show?.name ?? ""
            playback.artistURL = page
            playback.albumURL = page
            playback.artURL = (item.images?.first ?? item.show?.images?.first)?.url
        } else {
            playback.artist = (item.artists ?? []).map(\.name).joined(separator: ", ")
            playback.artistURL = item.artists?.first?.externalUrls?.spotify
            playback.album = item.album?.name ?? ""
            playback.albumURL = item.album?.externalUrls?.spotify
            playback.artURL = item.album?.images?.first?.url
        }
        return playback
    }
}
