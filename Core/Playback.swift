import Foundation

enum RepeatMode: String, Sendable {
    case off, context, track

    func next(in modes: [RepeatMode]) -> RepeatMode {
        let index = modes.firstIndex(of: self) ?? -1
        return modes[(index + 1) % modes.count]
    }
}

/// What's on screen. Times are in seconds.
struct Playback: Equatable, Sendable {
    var playing = false
    var shuffle = false
    var repeatMode = RepeatMode.off
    var position = 0.0
    var duration = 0.0
    /// Set only if the track can be saved to the user's library.
    var uri: String?
    var title = ""
    var titleURL: URL?
    var artist = ""
    var artistURL: URL?
    var album = ""
    var albumURL: URL?
    var artURL: URL?

    /// Where playback is now, `elapsed` seconds after Spotify told us.
    func position(after elapsed: TimeInterval) -> Double {
        min(position + (playing ? elapsed : 0), duration)
    }
}

enum Command: Equatable, Sendable {
    case play, pause, next, previous
    case shuffle(Bool)
    case repeatMode(RepeatMode)
}

/// Somewhere playback comes from: the Spotify app on this Mac, or an account.
protocol PlaybackSource: Sendable {
    var repeatModes: [RepeatMode] { get }
    /// What's playing, or nil if nothing is.
    func read() async throws -> Playback?
    func send(_ command: Command) async throws
    /// Seconds to wait before reading again.
    func pollDelay(_ playback: Playback?) -> TimeInterval
}
