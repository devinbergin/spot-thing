import SwiftUI

struct ContentView: View {
    let player: Player
    @Binding var showingAbout: Bool

    var body: some View {
        let shades = Shades(player.artwork?.colour ?? .standard)
        VStack(spacing: 0) {
            TitleBar(player: player, showingAbout: $showingAbout)
                .frame(height: 32)
            ZStack {
                if showingAbout {
                    AboutScreen { showingAbout = false }
                } else if player.screen == .player, let playback = player.playback {
                    PlayerView(player: player, playback: playback)
                } else {
                    MessageScreen(player: player)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .bottom) { notice }
        .frame(minWidth: 440, minHeight: 243) // macOS adds 32 for the title bar
        .background(shades.surface)
        .background(WindowSetup { player.windowBecame(visible: $0) })
        .ignoresSafeArea()
        .font(.montserrat(14))
        .foregroundStyle(.white)
        .environment(\.shades, shades)
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.25), value: player.artwork?.colour)
    }

    @ViewBuilder private var notice: some View {
        if let notice = player.notice {
            Text(notice)
                .font(.montserrat(13))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.black.opacity(0.85), in: .rect(cornerRadius: 8))
                .padding(14)
                .accessibilityAddTraits(.updatesFrequently)
                .allowsHitTesting(false)
        }
    }
}

private struct TitleBar: View {
    let player: Player
    @Binding var showingAbout: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                if player.source == .app {
                    Button("Connect a Spotify account") { player.use(.account) }
                } else {
                    Button("Use Spotify on this Mac") { player.use(.app) }
                    Button("Log out of Spotify") { player.logOut() }
                }
                Divider()
                Button("Report bug") {
                    openURL(URL(string: "https://github.com/devinbergin/spot-thing/issues/new")!)
                }
                Button("About") { showingAbout = true }
            } label: {
                HStack(spacing: 5) {
                    Image(.logo).resizable().frame(width: 20, height: 20)
                    Text("spot-thing")
                }
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: true, vertical: false)

            Spacer()
            WindowButton(name: "Minimize", icon: "minus") { $0.miniaturize(nil) }
            WindowButton(name: "Close", icon: "xmark") { $0.close() }
        }
    }
}

private struct WindowButton: View {
    let name: String
    let icon: String
    let action: (NSWindow) -> Void
    @State private var hovering = false
    @Environment(\.shades) private var shades

    var body: some View {
        Button {
            if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "player" }) ?? NSApp.keyWindow {
                action(window)
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 46)
                .frame(maxHeight: .infinity)
                .background(hovering ? shades.hover : .clear)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(name)
    }
}
