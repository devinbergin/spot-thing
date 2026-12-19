import CoreGraphics
import ImageIO
import Foundation

struct RGB: Equatable, Sendable {
    var red, green, blue: Double

    /// The colour while there's no album art.
    static let standard = RGB(red: 0x87 / 255.0, green: 0x53 / 255.0, blue: 0xDE / 255.0)

    func darkened(to amount: Double) -> RGB {
        RGB(red: red * amount, green: green * amount, blue: blue * amount)
    }

    /// Brightness as the eye sees it, from 0 to 1.
    /// https://www.w3.org/TR/WCAG22/#dfn-relative-luminance
    var luminance: Double {
        0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
    }

    /// The same hue, darkened if white text would be hard to read on it.
    /// Most covers are dark enough already and come back unchanged.
    var behindWhiteText: RGB {
        let contrast = 4.5 // the WCAG minimum for normal text
        let brightest = 1.05 / contrast - 0.05
        guard luminance > brightest else { return self }
        let amount = brightest / luminance
        func darken(_ value: Double) -> Double { Self.encoded(Self.linear(value) * amount) }
        return RGB(red: darken(red), green: darken(green), blue: darken(blue))
    }

    private static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func encoded(_ value: Double) -> Double {
        value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }
}

/// Average colour of an image, weighted so bright areas aren't lost.
func averageColour(of image: CGImage) -> RGB? {
    let size = 32
    var pixels = [UInt8](repeating: 0, count: size * size * 4)
    let drawn = pixels.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(
            data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return false }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        return true
    }
    guard drawn else { return nil }
    func average(_ channel: Int) -> Double {
        let squares = stride(from: channel, to: pixels.count, by: 4).map { pow(Double(pixels[$0]) / 255, 2) }
        return (squares.reduce(0, +) / Double(squares.count)).squareRoot()
    }
    return RGB(red: average(0), green: average(1), blue: average(2))
}

struct Artwork: Sendable {
    var image: CGImage
    /// The player's background, always dark enough for white text.
    var colour: RGB

    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let colour = averageColour(of: image)
        else { return nil }
        self.image = image
        self.colour = colour.behindWhiteText
    }
}
