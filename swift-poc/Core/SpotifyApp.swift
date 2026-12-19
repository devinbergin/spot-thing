import AppKit
import ScriptingBridge

/// Why the Spotify app on this Mac can't be used.
enum SpotifyAppProblem: Error, Equatable {
    case missing, closed, denied
    case failed(String)
}

/// Reads and controls the Spotify app on this Mac. No login needed.
///
/// Apple events wait for an answer, and the first one waits for the user to
/// allow access, so everything happens on a queue of its own.
final class SpotifyApp: PlaybackSource, @unchecked Sendable {
    static let bundleID = "com.spotify.client"
    /// Spotify announces this to other apps whenever playback changes.
    static let playbackChanged = Notification.Name("com.spotify.client.PlaybackStateChanged")

    let repeatModes = [RepeatMode.off, .context]
    // Both are only used on `queue`.
    private let queue = DispatchQueue(label: "Spotify app")
    private let errors = ErrorCatcher()

    func read() async throws -> Playback? {
        try await ask { spotify in
            let state = spotify.playerState ?? .stopped
            guard state != .stopped, let track = spotify.currentTrack else { return nil }
            return AppTrack(
                playing: state == .playing,
                position: spotify.playerPosition ?? 0,
                shuffle: spotify.shuffling ?? false,
                repeats: spotify.repeating ?? false,
                uri: track.spotifyUrl,
                title: track.name,
                artist: track.artist,
                album: track.album,
                milliseconds: track.duration,
                art: track.artworkUrl
            ).playback
        }
    }

    func send(_ command: Command) async throws {
        _ = try await ask { spotify in
            switch command {
            case .play: spotify.play?()
            case .pause: spotify.pause?()
            case .next: spotify.nextTrack?()
            case .previous: spotify.previousTrack?()
            case .shuffle(let on): spotify.setShuffling?(on)
            case .repeatMode(let mode): spotify.setRepeating?(mode != .off)
            }
            return nil
        }
    }

    /// Covers what Spotify doesn't announce, such as shuffle and seeking.
    func pollDelay(_ playback: Playback?) -> TimeInterval {
        guard let playback, playback.playing else { return 3 }
        return min(max(playback.duration - playback.position + 0.3, 0.5), 2)
    }

    private func ask(
        _ action: @escaping @Sendable (any SpotifyScripting) -> Playback?
    ) async throws -> Playback? {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try self.perform(action) })
            }
        }
    }

    private func perform(_ action: (any SpotifyScripting) -> Playback?) throws -> Playback? {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) != nil else {
            throw SpotifyAppProblem.missing
        }
        // Checked first because talking to a closed app would open it.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty else {
            throw SpotifyAppProblem.closed
        }
        try askPermission()
        guard let spotify = SBApplication(bundleIdentifier: Self.bundleID) else {
            throw SpotifyAppProblem.missing
        }
        spotify.timeout = 5 * 60 // in sixtieths of a second
        spotify.delegate = errors
        errors.last = nil
        let result = action(spotify)
        if let error = errors.last {
            if error.code == errAENoSuchObject { return nil } // no current track
            throw Self.problem(OSStatus(error.code), error.localizedDescription)
        }
        return result
    }

    /// Waits here while macOS shows its question, the first time only.
    private func askPermission() throws {
        let target = NSAppleEventDescriptor(bundleIdentifier: Self.bundleID)
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
        if status != noErr { throw Self.problem(status, "error \(status)") }
    }

    static func problem(_ status: OSStatus, _ message: String) -> SpotifyAppProblem {
        switch Int(status) {
        case errAEEventNotPermitted: .denied
        case procNotFound, connectionInvalid: .closed
        default: .failed(message)
        }
    }
}

/// The Spotify app's answer, before it's tidied up.
struct AppTrack {
    var playing = false
    var position = 0.0
    var shuffle = false
    var repeats = false
    var uri: String?
    var title: String?
    var artist: String?
    var album: String?
    var milliseconds: Int?
    var art: String?

    var playback: Playback {
        // Adverts and the user's own files have no page in Spotify.
        let hasPage = uri?.wholeMatch(of: /spotify:(track|episode):\w+/) != nil
        let page = hasPage ? uri.flatMap(URL.init(string:)) : nil
        return Playback(
            playing: playing,
            shuffle: shuffle,
            repeatMode: repeats ? .context : .off,
            position: position,
            duration: Double(milliseconds ?? 0) / 1000,
            uri: nil, // saving to the library needs a Spotify login
            title: title ?? "",
            titleURL: page,
            artist: artist ?? "",
            album: album ?? "",
            albumURL: page,
            artURL: art.flatMap { $0.isEmpty ? nil : $0 }
                .map { $0.replacing(/^http:/, with: "https:") }
                .flatMap(URL.init(string:))
        )
    }
}

private let connectionInvalid = -609

private final class ErrorCatcher: NSObject, SBApplicationDelegate {
    var last: NSError?

    func eventDidFail(_ event: UnsafePointer<AppleEvent>, withError error: any Error) -> Any? {
        last = error as NSError
        return nil
    }
}

// The parts of Spotify's scripting dictionary used above. For the rest, run:
// sdef /Applications/Spotify.app | sdp -fh --basename Spotify

@objc enum SpotifyPlayerState: AEKeyword {
    case stopped = 0x6B505353 // 'kPSS'
    case playing = 0x6B505350 // 'kPSP'
    case paused = 0x6B505370 // 'kPSp'
}

@objc protocol SpotifyScripting {
    @objc optional var currentTrack: SpotifyScriptingTrack { get }
    @objc optional var playerState: SpotifyPlayerState { get }
    @objc optional var playerPosition: Double { get }
    @objc optional var shuffling: Bool { get }
    @objc optional var repeating: Bool { get }
    @objc optional func setShuffling(_ on: Bool)
    @objc optional func setRepeating(_ on: Bool)
    @objc optional func play()
    @objc optional func pause()
    @objc optional func nextTrack()
    @objc optional func previousTrack()
}

@objc protocol SpotifyScriptingTrack {
    @objc optional var name: String { get }
    @objc optional var artist: String { get }
    @objc optional var album: String { get }
    @objc optional var duration: Int { get }
    @objc optional var spotifyUrl: String { get }
    @objc optional var artworkUrl: String { get }
}

extension SBApplication: SpotifyScripting {}
extension SBObject: SpotifyScriptingTrack {}
