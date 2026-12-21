import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Icon (48x48) and banner (256x128) PNGs in the sizes bannertool expects.
public enum Art {
    public static let iconSize = 48
    public static let bannerWidth = 256
    public static let bannerHeight = 128

    public static func loadImage(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw InjectorError("Kan afbeelding \(url.lastPathComponent) niet lezen.")
        }
        return image
    }

    /// 48x48 opaque icon: the image fitted whole on the background.
    public static func icon(from image: CGImage, background: CGColor = .white) throws -> CGImage {
        try draw(width: iconSize, height: iconSize, background: background) { context in
            context.interpolationQuality = .high
            context.draw(image, in: fit(image, in: CGRect(x: 0, y: 0, width: iconSize, height: iconSize)))
        }
    }

    /// 48x48 icon from a DS ROM's 32x32 RGBA icon, scaled without smoothing.
    public static func icon(fromNdsRgba pixels: [UInt8], background: CGColor = .white) throws -> CGImage {
        let rom = try rgbaImage(pixels, width: 32, height: 32)
        return try draw(width: iconSize, height: iconSize, background: background) { context in
            context.interpolationQuality = .none
            context.draw(rom, in: CGRect(x: 0, y: 0, width: iconSize, height: iconSize))
        }
    }

    /// 256x128 banner: the image fitted whole, transparent padding.
    public static func banner(from image: CGImage) throws -> CGImage {
        try draw(width: bannerWidth, height: bannerHeight, background: nil) { context in
            context.interpolationQuality = .high
            context.draw(image, in: fit(image, in: CGRect(x: 0, y: 0, width: bannerWidth, height: bannerHeight)))
        }
    }

    /// A plain banner when the user picks no image: a system-colored card with the icon and title.
    public static func generatedBanner(title: String, system: GameSystem, icon: CGImage?) throws -> CGImage {
        try draw(width: bannerWidth, height: bannerHeight, background: nil) { context in
            let card = CGRect(x: 8, y: 16, width: 240, height: 96)
            context.addPath(CGPath(roundedRect: card, cornerWidth: 12, cornerHeight: 12, transform: nil))
            context.setFillColor(system.accent)
            context.fillPath()
            var textRect = card.insetBy(dx: 12, dy: 10)
            if let icon {
                let iconRect = CGRect(x: card.minX + 12, y: card.midY - 30, width: 60, height: 60)
                context.interpolationQuality = .none
                context.draw(icon, in: iconRect)
                textRect = CGRect(x: iconRect.maxX + 10, y: card.minY + 10,
                                  width: card.maxX - iconRect.maxX - 22, height: card.height - 20)
            }
            drawText(title, in: textRect, size: 18, color: .white, context: context)
        }
    }

    /// A plain icon when the user picks no image: the system color with the title's initials.
    public static func generatedIcon(title: String, system: GameSystem) throws -> CGImage {
        try draw(width: iconSize, height: iconSize, background: system.accent) { context in
            let initials = title.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
            drawText(initials.uppercased(), in: CGRect(x: 2, y: 8, width: 44, height: 32), size: 20,
                     color: .white, context: context, centered: true)
        }
    }

    public static func pngData(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw InjectorError("Kan PNG niet maken.") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw InjectorError("Kan PNG niet maken.") }
        return data as Data
    }

    // MARK: - Helpers

    private static func fit(_ image: CGImage, in rect: CGRect) -> CGRect {
        let scale = min(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        return CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private static func draw(width: Int, height: Int, background: CGColor?,
                             _ body: (CGContext) -> Void) throws -> CGImage {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw InjectorError("Kan afbeelding niet tekenen.")
        }
        if let background {
            context.setFillColor(background)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        body(context)
        guard let image = context.makeImage() else { throw InjectorError("Kan afbeelding niet tekenen.") }
        return image
    }

    private static func rgbaImage(_ pixels: [UInt8], width: Int, height: Int) throws -> CGImage {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else {
            throw InjectorError("Kan het NDS-icoon niet omzetten.")
        }
        return image
    }

    private static func drawText(_ text: String, in rect: CGRect, size: CGFloat, color: CGColor,
                                 context: CGContext, centered: Bool = false) {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        var alignment = centered ? CTTextAlignment.center : CTTextAlignment.left
        let style = withUnsafeMutablePointer(to: &alignment) { pointer in
            CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .alignment,
                                                            valueSize: MemoryLayout<CTTextAlignment>.size,
                                                            value: pointer)], 1)
        }
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let fitted = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(), nil, rect.size, nil)
        // Center vertically.
        let box = CGRect(x: rect.minX, y: rect.midY - fitted.height / 2, width: rect.width,
                         height: min(fitted.height, rect.height))
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), CGPath(rect: box, transform: nil), nil)
        CTFrameDraw(frame, context)
    }
}

extension GameSystem {
    var accent: CGColor {
        switch self {
        case .gb: CGColor(srgbRed: 0.36, green: 0.29, blue: 0.62, alpha: 1)
        case .gba: CGColor(srgbRed: 0.27, green: 0.22, blue: 0.55, alpha: 1)
        case .nds: CGColor(srgbRed: 0.45, green: 0.47, blue: 0.50, alpha: 1)
        }
    }
}

/// A short silent 16-bit mono WAV, the banner sound for systems without a boot sound.
enum SilentWav {
    static func data(seconds: Double = 1, sampleRate: Int = 32000) -> [UInt8] {
        let samples = Int(Double(sampleRate) * seconds)
        let dataSize = samples * 2
        var wav = [UInt8](zeros: 44 + dataSize)
        wav.put(Array("RIFF".utf8), at: 0)
        wav.put32(UInt32(36 + dataSize), at: 4)
        wav.put(Array("WAVEfmt ".utf8), at: 8)
        wav.put32(16, at: 16)
        wav.put16(1, at: 20)  // PCM
        wav.put16(1, at: 22)  // mono
        wav.put32(UInt32(sampleRate), at: 24)
        wav.put32(UInt32(sampleRate * 2), at: 28)
        wav.put16(2, at: 32)
        wav.put16(16, at: 34)
        wav.put(Array("data".utf8), at: 36)
        wav.put32(UInt32(dataSize), at: 40)
        return wav
    }
}
