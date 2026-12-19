import Foundation
import Observation

/// Why there's nothing to show.
enum Idle: Equatable {
    case nothing, closed, denied, missing
}

enum Screen: Equatable {
    case welcome, setup, waiting, loading, player
    case idle(Idle)
}

enum SourceName: String {
    case app, account
}

/// Everything the window shows, and what its buttons do.
@MainActor @Observable
final class Player {
    private(set) var screen = Screen.loading
    private(set) var source = SourceName.app
    private(set) var playback: Playback?
    /// When Spotify told us about `playback`.
    private(set) var receivedAt = Date.now
    /// Whether the current track is in the user's library. Nil until we know.
    private(set) var saved: Bool?
    private(set) var artwork: Artwork?
    private(set) var notice: String?
    var clientID: String

    @ObservationIgnored private let app: any PlaybackSource
    @ObservationIgnored private let session: Session
    @ObservationIgnored private let account: SpotifyAccount
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let settings: UserDefaults
    @ObservationIgnored private let open: @Sendable (URL) async -> Void

    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private var loggingIn: Task<Void, Never>?
    @ObservationIgnored private var hidingNotice: Task<Void, Never>?
    @ObservationIgnored private var loadingArt: Task<Void, Never>?
    @ObservationIgnored private var artURL: URL?
    @ObservationIgnored private var savedURI: String?
    @ObservationIgnored private var commandsSent = 0
    @ObservationIgnored private var windowVisible = true

    private static let sourceKey = "connection" // unset until the user gets past the welcome screen
    private static let clientIDKey = "clientID"

    init(
        app: any PlaybackSource = SpotifyApp(),
        store: any TokenStore = KeychainTokenStore(),
        fetch: @escaping Fetch = fetchFromNetwork,
        settings: UserDefaults = .standard,
        open: @escaping @Sendable (URL) async -> Void
    ) {
        self.app = app
        self.fetch = fetch
        self.settings = settings
        self.open = open
        session = Session(store: store, fetch: fetch)
        account = SpotifyAccount(session: session, fetch: fetch)
        clientID = settings.string(forKey: Self.clientIDKey) ?? ""
    }

    private var current: any PlaybackSource { source == .app ? app : account }

    func start() {
        if let name = settings.string(forKey: Self.sourceKey).flatMap(SourceName.init) {
            use(name)
        } else {
            screen = .welcome
        }
    }

    func position(at date: Date) -> Double {
        playback?.position(after: max(0, date.timeIntervalSince(receivedAt))) ?? 0
    }

    func say(_ message: String) {
        notice = message
        hidingNotice?.cancel()
        hidingNotice = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { notice = nil }
        }
    }

    // MARK: Choosing where playback comes from

    /// Choosing `.app` makes macOS ask for permission, so never do it unprompted.
    func use(_ name: SourceName) {
        stopChecking()
        loggingIn?.cancel()
        source = name
        notice = nil
        clear()
        settings.set(name.rawValue, forKey: Self.sourceKey)
        screen = .loading
        if name == .app { return check() }
        loggingIn = Task {
            do {
                let found = try await session.restore(clientID: clientID)
                if Task.isCancelled { return }
                if found { check() } else { askForLogin() }
            } catch {
                if !Task.isCancelled { askForLogin(error.localizedDescription) }
            }
        }
    }

    // MARK: Keeping up with Spotify

    func windowBecame(visible: Bool) {
        guard visible != windowVisible else { return }
        windowVisible = visible
        visible ? checkIfWatching() : stopChecking()
    }

    /// The Spotify app says something changed.
    func spotifyAppChanged() {
        // While a command is on its way Spotify may still describe the old state.
        if source == .app, commandsSent == 0 { checkIfWatching() }
    }

    private func checkIfWatching() {
        switch screen {
        case .player, .idle, .loading: check()
        case .welcome, .setup, .waiting: break
        }
    }

    private func stopChecking() { checking?.cancel() }

    /// Checks now or after `delay` seconds, then keeps checking.
    private func check(after delay: TimeInterval = 0) {
        stopChecking()
        guard windowVisible else { return } // picked up again when it's visible
        checking = Task {
            var delay: TimeInterval? = delay
            while let wait = delay {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                if Task.isCancelled { return }
                delay = await checkOnce()
            }
        }
    }

    /// Returns when to check again, or nil to stop.
    private func checkOnce() async -> TimeInterval? {
        let source = current
        do {
            let playback = try await source.read()
            // Something newer has replaced this check.
            if Task.isCancelled { return nil }
            show(playback)
            return source.pollDelay(playback)
        } catch {
            if Task.isCancelled { return nil }
            return explain(error)
        }
    }

    private func show(_ new: Playback?) {
        playback = new
        receivedAt = .now
        screen = new == nil ? .idle(.nothing) : .player
        loadArt()
        updateSaved()
    }

    private func clear() {
        playback = nil
        loadArt()
        updateSaved()
    }

    /// Says why a check failed. Returns when to try again, or nil to stop.
    private func explain(_ error: any Error) -> TimeInterval? {
        switch error {
        case let error as LoginRequired:
            askForLogin(error.message)
            return nil
        case let problem as SpotifyAppProblem:
            explain(problem)
            return 3
        default:
            let (message, retryIn) = Self.problem(error)
            say(message)
            return retryIn
        }
    }

    private func explain(_ problem: SpotifyAppProblem) {
        let reason: Idle
        switch problem {
        case .missing: reason = .missing
        case .closed: reason = .closed
        case .denied: reason = .denied
        case .failed(let message): return say("Spotify didn't respond: \(message)")
        }
        clear()
        screen = .idle(reason)
    }

    private func loadArt() {
        guard artURL != playback?.artURL else { return }
        artURL = playback?.artURL
        loadingArt?.cancel()
        guard let url = artURL else { return artwork = nil }
        // The old picture stays until the new one is ready, so nothing flashes.
        loadingArt = Task {
            let data = try? await fetch(URLRequest(url: url)).0
            if !Task.isCancelled { artwork = data.flatMap(Artwork.init) }
        }
    }

    /// Only asks when the track changes: it's a request we don't need to repeat.
    private func updateSaved() {
        let uri = playback?.uri
        guard uri != savedURI else { return }
        savedURI = uri
        saved = nil
        guard let uri else { return }
        Task {
            do {
                let answer = try await account.isSaved(uri)
                if savedURI == uri { saved = answer }
            } catch {
                // The button stays disabled. Let a later check try again.
                try? await Task.sleep(for: .seconds(60))
                if savedURI == uri, saved == nil { savedURI = nil }
            }
        }
    }

    // MARK: Controls

    func playOrPause() {
        let playing = !(playback?.playing ?? false)
        send(playing ? .play : .pause) { $0.playing = playing }
    }

    func next() { send(.next) { _ in } }
    func previous() { send(.previous) { _ in } }

    func toggleShuffle() {
        let shuffle = !(playback?.shuffle ?? false)
        send(.shuffle(shuffle)) { $0.shuffle = shuffle }
    }

    func cycleRepeat() {
        let mode = (playback?.repeatMode ?? .off).next(in: current.repeatModes)
        send(.repeatMode(mode)) { $0.repeatMode = mode }
    }

    /// Shows the change straight away, then lets Spotify confirm or correct it.
    private func send(_ command: Command, change: (inout Playback) -> Void) {
        guard var changed = playback else { return }
        stopChecking()
        changed.position = position(at: .now)
        change(&changed)
        playback = changed
        receivedAt = .now

        let (name, source) = (source, current)
        commandsSent += 1
        Task {
            defer { commandsSent -= 1 }
            do {
                try await source.send(command)
            } catch {
                guard self.source == name else { return }
                switch error {
                case let error as LoginRequired: return askForLogin(error.message)
                case let problem as SpotifyAppProblem: explain(problem)
                default: say(Self.commandProblem(error))
                }
            }
            // Spotify takes a moment to report the new state.
            if self.source == name, commandsSent == 1 { check(after: 0.7) }
        }
    }

    func toggleSaved() {
        guard let uri = savedURI, let before = saved else { return }
        saved = !before
        Task {
            do {
                try await account.setSaved(uri, !before)
            } catch {
                guard source == .account else { return }
                if let error = error as? LoginRequired { return askForLogin(error.message) }
                if savedURI == uri { saved = before }
                say(Self.commandProblem(error))
            }
        }
    }

    // MARK: Login

    var clientIDLooksRight: Bool { trimmedClientID.wholeMatch(of: /[0-9a-fA-F]{32}/) != nil }
    private var trimmedClientID: String { clientID.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func askForLogin(_ message: String? = nil) {
        stopChecking()
        clear()
        screen = .setup
        if let message { say(message) }
    }

    func logIn() {
        guard clientIDLooksRight else {
            return say("Enter the 32-character Client ID, not the Client Secret.")
        }
        let id = trimmedClientID
        screen = .waiting
        notice = nil
        loggingIn?.cancel()
        loggingIn = Task {
            do {
                try await session.login(clientID: id, open: open)
                settings.set(id, forKey: Self.clientIDKey)
                if Task.isCancelled { return }
                screen = .loading
                check()
            } catch {
                if !Task.isCancelled { askForLogin(error.localizedDescription) }
            }
        }
    }

    func cancelLogin() {
        loggingIn?.cancel()
        askForLogin()
    }

    func logOut() {
        loggingIn?.cancel()
        askForLogin()
        Task {
            do { try await session.logout() } catch { say(error.localizedDescription) }
        }
    }

    // MARK: Messages

    /// What to tell the user about a failed check, and how long to back off.
    static func problem(_ error: any Error) -> (message: String, retryIn: TimeInterval) {
        switch error {
        case let error as SpotifyError where error.status == 429:
            let quota = error.reason == "QUOTA_EXCEEDED"
            return (
                quota ? "Spotify request limit reached. Trying again later." : "Spotify is busy. Retrying soon.",
                error.retryAfter ?? (quota ? 600 : 30))
        // Spotify answers 403 when, say, the app owner's Premium has lapsed.
        case let error as SpotifyError: return (error.message, error.status == 403 ? 60 : 10)
        case let error as LoginFailed: return (error.message, 10)
        case is DecodingError: return ("Spotify sent something unexpected. Retrying.", 10)
        default: return ("Can't reach Spotify. Retrying.", 10)
        }
    }

    /// Why a button press didn't work.
    static func commandProblem(_ error: any Error) -> String {
        guard let error = error as? SpotifyError else { return problem(error).message }
        if error.reason == "PREMIUM_REQUIRED" { return "Spotify Premium is needed for that." }
        if error.reason == "NO_ACTIVE_DEVICE" || error.status == 404 {
            return "No active Spotify device. Press play in Spotify first."
        }
        if error.status == 403 { return "Spotify won't allow that right now." }
        return problem(error).message
    }
}
