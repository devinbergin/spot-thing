import SwiftUI

extension Color {
    static let spotifyBlack = Color(red: 0x19 / 255, green: 0x14 / 255, blue: 0x14 / 255)
    static let spotifyGreen = Color(red: 0x1D / 255, green: 0xB9 / 255, blue: 0x54 / 255)
    static let savedRed = Color(red: 0xF1 / 255, green: 0x50 / 255, blue: 0x60 / 255)

    init(_ colour: RGB) {
        self.init(red: colour.red, green: colour.green, blue: colour.blue)
    }
}

/// Shades of the album art's colour.
struct Shades {
    var surface, hover, controls, track: Color

    init(_ art: RGB) {
        surface = Color(art.darkened(to: 0.9))
        hover = Color(art.darkened(to: 0.8))
        controls = Color(art.darkened(to: 0.6))
        track = Color(art.darkened(to: 0.4))
    }
}

extension EnvironmentValues {
    @Entry var shades = Shades(.standard)
}

extension Font {
    static func montserrat(_ size: CGFloat) -> Font { .custom("Montserrat-Regular", fixedSize: size) }
    static func montserratBlack(_ size: CGFloat) -> Font { .custom("Montserrat-Black", fixedSize: size) }
}

/// The green and white rounded buttons.
struct PillStyle: ButtonStyle {
    var background = Color.spotifyGreen
    var text = Color.white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 25)
            .padding(.vertical, 8)
            .background(background, in: .capsule)
            .foregroundStyle(text)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == PillStyle {
    static var primary: PillStyle { PillStyle() }
    static var secondary: PillStyle {
        PillStyle(background: Color(white: 0.95), text: Color(white: 0.2))
    }
}
