import SwiftUI

/// The screens shown when there's no player to show.
struct MessageScreen: View {
    @Bindable var player: Player
    @Environment(\.openURL) private var openURL

    var body: some View {
        Card {
            switch player.screen {
            case .welcome: welcome
            case .setup: setup
            case .waiting:
                Text("Finish logging in to Spotify in your browser.")
                Button("Cancel", action: player.cancelLogin).buttonStyle(.secondary)
            case .loading, .player:
                Text("Looking for Spotify activity...")
                ProgressView().controlSize(.regular)
            case .idle(let reason): idle(reason)
            }
        }
    }

    @ViewBuilder private var welcome: some View {
        Text("Welcome to spot-thing").font(.montserratBlack(20))
        Text("A mini player that shows what's playing in Spotify and lets you control it.")
        Text("It works with the Spotify app on this Mac. When your Mac asks if spot-thing can control Spotify, choose **Allow** to connect.")
        Button("Get started") { player.use(.app) }.buttonStyle(.primary)
        Button { player.use(.account) } label: {
            Text("Connect a Spotify account instead").underline().foregroundStyle(Color.spotifyGreen)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var setup: some View {
        Text("Enter the Client ID from your [Spotify dashboard](https://developer.spotify.com/dashboard). The app there needs this redirect URI:")
            .tint(.spotifyGreen)
        Text(verbatim: "http://127.0.0.1:\(LoginListener.preferredPort)/callback")
            .font(.system(size: 13, design: .monospaced))
            .textSelection(.enabled)
        TextField("Client ID", text: $player.clientID)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .autocorrectionDisabled()
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.white.opacity(0.14), in: .rect(cornerRadius: 6))
            .frame(maxWidth: 340)
            .onSubmit(player.logIn)
        Button("Log in with Spotify", action: player.logIn).buttonStyle(.primary)
    }

    @ViewBuilder private func idle(_ reason: Idle) -> some View {
        switch reason {
        case .nothing:
            Text("Nothing is currently playing. Start playing music from your main Spotify player.")
            Button("Open Main Player", action: openPlayer).buttonStyle(.primary)
        case .closed:
            Text("Spotify isn't open. Open it and start playing music.")
            Button("Open Spotify", action: openPlayer).buttonStyle(.primary)
        case .denied:
            Text("Allow spot-thing to control Spotify: in System Settings, turn on Spotify under spot-thing.")
            Button("Open System Settings") {
                openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
            .buttonStyle(.primary)
        case .missing:
            Text("The Spotify app isn't installed on this Mac. Install it, or connect a Spotify account.")
            Button("Connect an account") { player.use(.account) }.buttonStyle(.primary)
        }
    }

    private func openPlayer() {
        if player.source == .app,
           let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SpotifyApp.bundleID) {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } else {
            openURL(URL(string: "https://open.spotify.com/")!)
        }
    }
}

struct AboutScreen: View {
    let close: () -> Void

    var body: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        Card {
            Text("spot-thing\nv \(version ?? "?")\ncreated by Devin Bergin")
            Button("Close", action: close).buttonStyle(.primary).keyboardShortcut(.cancelAction)
        }
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 11) { content }
            .multilineTextAlignment(.center)
            .lineSpacing(3)
            .frame(maxWidth: 460)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.spotifyBlack, in: .rect(cornerRadius: 10))
            .padding(EdgeInsets(top: 8, leading: 10, bottom: 10, trailing: 10))
    }
}
