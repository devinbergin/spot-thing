import SwiftUI

struct PlayerView: View {
    let player: Player
    let playback: Playback
    @Environment(\.shades) private var shades

    var body: some View {
        // Sizes follow the window, within limits.
        GeometryReader { area in
            let width = area.size.width
            let height = area.size.height + 32 // with the title bar
            let controlsHeight = (height * 0.22).clamped(60, 100)
            let artSize = min(area.size.height - controlsHeight - 5 - 20, width * 0.45)
            VStack(spacing: 0) {
                info(width: width, height: height, artSize: max(artSize, 0))
                progress.frame(height: 5)
                controls(iconSize: (height * 0.075).clamped(20, 34))
                    .frame(height: controlsHeight)
                    .background(shades.controls)
            }
        }
    }

    private func info(width: CGFloat, height: CGFloat, artSize: CGFloat) -> some View {
        HStack(spacing: 20) {
            Link(to: playback.albumURL) { art }
                .accessibilityLabel("Open album in Spotify")
                .frame(width: artSize, height: artSize)
            VStack(alignment: .leading, spacing: 2) {
                line(playback.album, link: playback.albumURL)
                    .font(.montserrat((height * 0.042).clamped(12, 18)))
                    .textCase(.uppercase)
                    .opacity(0.8)
                line(playback.title, link: playback.titleURL, limit: 2)
                    .font(.montserratBlack(min(height * 0.11, width * 0.062).clamped(28, 60)))
                line(playback.artist, link: playback.artistURL)
                    .font(.montserrat(min(height * 0.058, width * 0.035).clamped(16, 30)))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16))
        .frame(maxHeight: .infinity)
    }

    private var art: some View {
        Color.clear
            .overlay {
                if let image = player.artwork?.image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Image(.logo).resizable().scaledToFit()
                }
            }
            .clipped()
            .contentShape(.rect)
            .shadow(color: .spotifyBlack.opacity(0.6), radius: 3, y: 1)
    }

    @ViewBuilder
    private func line(_ text: String, link: URL?, limit: Int = 1) -> some View {
        if !text.isEmpty {
            Link(to: link) {
                Text(text).lineLimit(limit).multilineTextAlignment(.leading)
            }
            .help(text)
        }
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
            let position = player.position(at: timeline.date)
            let fraction = playback.duration > 0 ? position / playback.duration : 0
            Rectangle()
                .fill(.white)
                .scaleEffect(x: fraction, anchor: .leading)
                .background(shades.track)
                .accessibilityElement()
                .accessibilityLabel("Track progress")
                .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
        }
    }

    private func controls(iconSize: CGFloat) -> some View {
        HStack(spacing: 0) {
            ControlButton(name: "Shuffle", icon: "shuffle", on: playback.shuffle, action: player.toggleShuffle)
            ControlButton(name: "Previous", icon: "backward.end.fill", action: player.previous)
            ControlButton(
                name: playback.playing ? "Pause" : "Play",
                icon: playback.playing ? "pause.fill" : "play.fill",
                bright: true, action: player.playOrPause)
            ControlButton(name: "Next", icon: "forward.end.fill", action: player.next)
            if player.source == .account {
                ControlButton(
                    name: "Save to library", icon: player.saved == true ? "heart.fill" : "heart",
                    on: player.saved == true, colour: .savedRed, action: player.toggleSaved)
                .disabled(player.saved == nil)
            }
            ControlButton(
                name: "Repeat", icon: playback.repeatMode == .track ? "repeat.1" : "repeat",
                on: playback.repeatMode != .off, action: player.cycleRepeat)
        }
        .font(.system(size: iconSize, weight: .medium))
    }
}

private struct ControlButton: View {
    let name: String
    let icon: String
    var on = false
    var bright = false
    var colour = Color.spotifyGreen
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? colour : .white)
        .opacity(!enabled ? 0.3 : on || bright || hovering ? 1 : 0.7)
        .onHover { hovering = $0 }
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A button that opens a page, or plain content if there's no page.
private struct Link<Label: View>: View {
    let destination: URL?
    @ViewBuilder let label: Label
    @Environment(\.openURL) private var openURL

    init(to destination: URL?, @ViewBuilder label: () -> Label) {
        self.destination = destination
        self.label = label()
    }

    var body: some View {
        if let destination {
            Button { openURL(destination) } label: { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
}

private extension CGFloat {
    func clamped(_ low: CGFloat, _ high: CGFloat) -> CGFloat { Swift.min(Swift.max(self, low), high) }
}
