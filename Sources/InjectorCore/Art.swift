import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Icon (48x48) and banner (256x128) PNGs in the sizes bannertool expects.
/// How the banner looks on the HOME Menu.
public enum BannerStyle: String, CaseIterable, Identifiable, Sendable {
    case model3D, dsTile, cartridge, card, image
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .model3D: "3D"
        case .dsTile: "DS"
        case .cartridge: "Cartridge"
        case .card: String(localized: "Kaart")
        case .image: String(localized: "Afbeelding")
        }
    }
}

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

    /// A banner when the user picks no image: a glossy system-colored card with icon, title and
    /// system name.
    public static func generatedBanner(title: String, system: GameSystem, icon: CGImage?) throws -> CGImage {
        try draw(width: bannerWidth, height: bannerHeight, background: nil) { context in
            let card = CGRect(x: 6, y: 14, width: 244, height: 100)
            let shape = CGPath(roundedRect: card, cornerWidth: 16, cornerHeight: 16, transform: nil)
            context.saveGState()
            context.addPath(shape)
            context.clip()
            fillGradient(context, card, top: system.accentLight, bottom: system.accent)
            // Glass highlight over the top half.
            let gloss = CGRect(x: card.minX, y: card.midY, width: card.width, height: card.height / 2)
            fillGradient(context, gloss, top: CGColor(gray: 1, alpha: 0.28), bottom: CGColor(gray: 1, alpha: 0.04))
            context.restoreGState()
            context.addPath(shape)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
            context.setLineWidth(1.5)
            context.strokePath()

            var textRect = card.insetBy(dx: 14, dy: 12)
            if let icon {
                let iconRect = CGRect(x: card.minX + 14, y: card.midY - 30, width: 60, height: 60)
                context.saveGState()
                context.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: CGColor(gray: 0, alpha: 0.35))
                context.addPath(CGPath(roundedRect: iconRect, cornerWidth: 10, cornerHeight: 10, transform: nil))
                context.clip()
                context.interpolationQuality = .none
                context.draw(icon, in: iconRect)
                context.restoreGState()
                textRect = CGRect(x: iconRect.maxX + 12, y: card.minY + 22,
                                  width: card.maxX - iconRect.maxX - 24, height: card.height - 34)
            }
            drawText(title, in: textRect, size: 17, color: .white, context: context)
            let label = CGRect(x: textRect.minX, y: card.minY + 8, width: textRect.width, height: 16)
            drawText(system.bannerLabel.uppercased(), in: label, size: 8.5,
                     color: CGColor(gray: 1, alpha: 0.75), context: context)
        }
    }

    /// An icon when the user picks no image: a system-colored gradient with the title's initials.
    public static func generatedIcon(title: String, system: GameSystem) throws -> CGImage {
        try draw(width: iconSize, height: iconSize, background: nil) { context in
            let full = CGRect(x: 0, y: 0, width: iconSize, height: iconSize)
            fillGradient(context, full, top: system.accentLight, bottom: system.accent)
            fillGradient(context, CGRect(x: 0, y: 24, width: 48, height: 24),
                         top: CGColor(gray: 1, alpha: 0.25), bottom: CGColor(gray: 1, alpha: 0.03))
            let initials = title.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
            drawText(initials.uppercased(), in: CGRect(x: 2, y: 8, width: 44, height: 32), size: 20,
                     color: .white, context: context, centered: true)
        }
    }

    /// Renders the banner the HOME Menu shows for the given style. `art` is box art, a title
    /// screen or the user's image; `icon` is the title's icon.
    public static func renderBanner(style: BannerStyle, system: GameSystem, isColor: Bool, title: String,
                                    art: URL?, icon: CGImage?, textLines: [String] = []) throws -> CGImage {
        let image = try art.map(loadImage)
        switch style {
        case .dsTile:
            return try dsTileBanner(icon: icon, lines: textLines.isEmpty ? [title] : textLines)
        case .model3D:
            return try cartridgeBanner(system: system, isColor: isColor, label: image, title: title)
        case .image:
            if let image { return try banner(from: image) }
            return try generatedBanner(title: title, system: system, icon: icon)
        case .card:
            return try generatedBanner(title: title, system: system, icon: icon)
        case .cartridge:
            return try cartridgeBanner(system: system, isColor: isColor, label: image, title: title)
        }
    }

    /// The look the HOME Menu gives DS(iWare) titles: the icon large on a white tile, and below it a
    /// light box with the banner's lines. The rest stays transparent, so the theme shows through.
    public static func dsTileBanner(icon: CGImage?, lines: [String]) throws -> CGImage {
        try draw(width: bannerWidth, height: bannerHeight, background: nil) { context in
            // Icon tile, top center (CoreGraphics' origin is bottom-left).
            let tile = CGRect(x: 128 - 29, y: 128 - 6 - 58, width: 58, height: 58)
            let tilePath = CGPath(roundedRect: tile, cornerWidth: 9, cornerHeight: 9, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 4, color: CGColor(gray: 0, alpha: 0.45))
            context.addPath(tilePath)
            context.setFillColor(CGColor(gray: 0.97, alpha: 1))
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(tilePath)
            context.clip()
            fillGradient(context, tile, top: CGColor(gray: 1, alpha: 1), bottom: CGColor(gray: 0.86, alpha: 1))
            context.restoreGState()
            if let icon {
                let iconRect = tile.insetBy(dx: 5, dy: 5)
                context.interpolationQuality = .none
                context.draw(icon, in: iconRect)
            }

            // Text box with up to three centered lines.
            let shown = Array(lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(3))
            let lineHeight: CGFloat = 11.5
            let boxHeight = CGFloat(max(1, shown.count)) * lineHeight + 9
            let longest = shown.map { textWidth($0, size: 9) }.max() ?? 60
            let boxWidth = min(236, max(112, longest + 26))
            let box = CGRect(x: 128 - boxWidth / 2, y: 128 - 70 - boxHeight, width: boxWidth, height: boxHeight)
            let boxPath = CGPath(roundedRect: box, cornerWidth: 7, cornerHeight: 7, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: CGColor(gray: 0, alpha: 0.3))
            context.addPath(boxPath)
            context.setFillColor(CGColor(gray: 0.93, alpha: 0.96))
            context.fillPath()
            context.restoreGState()
            context.addPath(boxPath)
            context.setStrokeColor(CGColor(gray: 0.7, alpha: 0.8))
            context.setLineWidth(0.75)
            context.strokePath()
            for (index, line) in shown.enumerated() {
                let y = box.maxY - 4.5 - CGFloat(index + 1) * lineHeight
                drawText(line, in: CGRect(x: box.minX + 4, y: y, width: box.width - 8, height: lineHeight + 2), size: 9,
                         color: CGColor(gray: 0.22, alpha: 1), context: context, centered: true, regular: true)
            }
        }
    }

    private static func textWidth(_ text: String, size: CGFloat) -> CGFloat {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// A drawn cartridge of the system with `label` as its sticker, like the boxes NSUI shows.
    public static func cartridgeBanner(system: GameSystem, isColor: Bool, label: CGImage?, title: String) throws -> CGImage {
        try draw(width: bannerWidth, height: bannerHeight, background: nil) { context in
            let body: CGRect
            let labelRect: CGRect
            let path: CGPath
            let top: CGColor, bottom: CGColor
            switch system {
            case .gba:
                body = CGRect(x: 36, y: 10, width: 184, height: 108)
                // Wider grip band on top, body slightly narrower below it, as one outline.
                let lower = CGPath(roundedRect: CGRect(x: body.minX + 6, y: body.minY, width: body.width - 12,
                                                       height: body.height - 18), cornerWidth: 8, cornerHeight: 8, transform: nil)
                let band = CGPath(roundedRect: CGRect(x: body.minX, y: body.maxY - 30, width: body.width, height: 30),
                                  cornerWidth: 9, cornerHeight: 9, transform: nil)
                path = lower.union(band)
                labelRect = CGRect(x: body.minX + 20, y: body.minY + 10, width: body.width - 40, height: body.height - 46)
                top = CGColor(srgbRed: 0.36, green: 0.36, blue: 0.40, alpha: 1)
                bottom = CGColor(srgbRed: 0.20, green: 0.20, blue: 0.23, alpha: 1)
            case .gb:
                body = CGRect(x: 72, y: 6, width: 112, height: 116)
                let shape = CGMutablePath()
                let cut: CGFloat = 16
                shape.move(to: CGPoint(x: body.minX + 6, y: body.minY))
                shape.addLine(to: CGPoint(x: body.maxX - 6, y: body.minY))
                shape.addQuadCurve(to: CGPoint(x: body.maxX, y: body.minY + 6), control: CGPoint(x: body.maxX, y: body.minY))
                shape.addLine(to: CGPoint(x: body.maxX, y: body.maxY - cut))
                shape.addLine(to: CGPoint(x: body.maxX - cut, y: body.maxY))
                shape.addLine(to: CGPoint(x: body.minX + 6, y: body.maxY))
                shape.addQuadCurve(to: CGPoint(x: body.minX, y: body.maxY - 6), control: CGPoint(x: body.minX, y: body.maxY))
                shape.addLine(to: CGPoint(x: body.minX, y: body.minY + 6))
                shape.addQuadCurve(to: CGPoint(x: body.minX + 6, y: body.minY), control: CGPoint(x: body.minX, y: body.minY))
                shape.closeSubpath()
                path = shape
                labelRect = CGRect(x: body.minX + 12, y: body.minY + 30, width: body.width - 24, height: body.height - 56)
                if isColor {
                    top = CGColor(srgbRed: 0.30, green: 0.30, blue: 0.34, alpha: 1)
                    bottom = CGColor(srgbRed: 0.14, green: 0.14, blue: 0.17, alpha: 1)
                } else {
                    top = CGColor(srgbRed: 0.74, green: 0.74, blue: 0.76, alpha: 1)
                    bottom = CGColor(srgbRed: 0.56, green: 0.56, blue: 0.59, alpha: 1)
                }
            case .nds:
                body = CGRect(x: 76, y: 8, width: 104, height: 112)
                let shape = CGMutablePath()
                let notch: CGFloat = 12
                shape.move(to: CGPoint(x: body.minX + 6, y: body.minY))
                shape.addLine(to: CGPoint(x: body.maxX - 6, y: body.minY))
                shape.addQuadCurve(to: CGPoint(x: body.maxX, y: body.minY + 6), control: CGPoint(x: body.maxX, y: body.minY))
                shape.addLine(to: CGPoint(x: body.maxX, y: body.maxY - 6))
                shape.addQuadCurve(to: CGPoint(x: body.maxX - 6, y: body.maxY), control: CGPoint(x: body.maxX, y: body.maxY))
                shape.addLine(to: CGPoint(x: body.minX + notch, y: body.maxY))
                shape.addLine(to: CGPoint(x: body.minX, y: body.maxY - notch))
                shape.addLine(to: CGPoint(x: body.minX, y: body.minY + 6))
                shape.addQuadCurve(to: CGPoint(x: body.minX + 6, y: body.minY), control: CGPoint(x: body.minX, y: body.minY))
                shape.closeSubpath()
                path = shape
                labelRect = CGRect(x: body.minX + 8, y: body.minY + 16, width: body.width - 16, height: body.height - 34)
                top = CGColor(srgbRed: 0.34, green: 0.34, blue: 0.37, alpha: 1)
                bottom = CGColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1)
            }

            // Body with a soft drop shadow.
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -3), blur: 6, color: CGColor(gray: 0, alpha: 0.45))
            context.addPath(path)
            context.setFillColor(bottom)
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(path)
            context.clip()
            fillGradient(context, body, top: top, bottom: bottom)
            // Grip ridges along the top edge.
            context.setFillColor(CGColor(gray: 0, alpha: 0.22))
            let ridgeTop = body.maxY - 7
            for i in 0..<5 {
                let y = ridgeTop - CGFloat(i) * 4
                if system == .gba {
                    context.fill(CGRect(x: body.midX - 50, y: y, width: 100, height: 1.6))
                } else if system == .gb {
                    context.fill(CGRect(x: body.minX + 14, y: y, width: body.width - 40, height: 1.6))
                }
            }
            context.restoreGState()
            context.addPath(path)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.18))
            context.setLineWidth(1)
            context.strokePath()

            // Label.
            let labelPath = CGPath(roundedRect: labelRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
            context.saveGState()
            context.addPath(labelPath)
            context.clip()
            if let label {
                context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                context.fill(labelRect)
                context.interpolationQuality = .high
                context.draw(label, in: fill(label, in: labelRect, anchorTop: true))
            } else {
                fillGradient(context, labelRect, top: system.accentLight, bottom: system.accent)
                drawText(title, in: labelRect.insetBy(dx: 6, dy: 6), size: 13, color: .white, context: context,
                         centered: true)
            }
            // Gloss over the sticker.
            fillGradient(context, CGRect(x: labelRect.minX, y: labelRect.midY, width: labelRect.width,
                                         height: labelRect.height / 2),
                         top: CGColor(gray: 1, alpha: 0.18), bottom: CGColor(gray: 1, alpha: 0))
            context.restoreGState()
            context.addPath(labelPath)
            context.setStrokeColor(CGColor(gray: 0, alpha: 0.35))
            context.setLineWidth(1)
            context.strokePath()

            // Embossed system name.
            let textColor = system == .gb && !isColor ? CGColor(gray: 0.25, alpha: 0.8) : CGColor(gray: 1, alpha: 0.55)
            let nameRect: CGRect
            switch system {
            case .gba: nameRect = CGRect(x: body.minX + 10, y: body.maxY - 26, width: 120, height: 12)
            case .gb: nameRect = CGRect(x: body.minX + 10, y: body.minY + 8, width: body.width - 20, height: 16)
            case .nds: nameRect = CGRect(x: body.minX + 8, y: body.minY + 3, width: body.width - 16, height: 12)
            }
            let name = system == .gba ? "GAME BOY ADVANCE" : system == .gb ? (isColor ? "GAME BOY COLOR" : "GAME BOY") : "NINTENDO DS"
            drawText(name, in: nameRect, size: 7.5, color: textColor, context: context, centered: system != .gba)
        }
    }

    /// The icon for the title: the user's image, the DS ROM icon, a piece of art, or generated.
    public static func renderIcon(system: GameSystem, title: String, custom: URL?, romIcon: [UInt8]?, art: URL?) throws -> CGImage {
        if let custom { return try icon(from: loadImage(custom)) }
        if let romIcon { return try icon(fromNdsRgba: romIcon) }
        if let art, let image = try? loadImage(art) { return try iconFill(image) }
        return try generatedIcon(title: title, system: system)
    }

    /// 48x48 icon filled with the image (cropped to a square), for title screens and box art.
    public static func iconFill(_ image: CGImage) throws -> CGImage {
        try draw(width: iconSize, height: iconSize, background: .black) { context in
            context.interpolationQuality = .high
            context.draw(image, in: fill(image, in: CGRect(x: 0, y: 0, width: iconSize, height: iconSize)))
        }
    }

    /// The image scaled to cover `rect`, centered.
    /// With `anchorTop` the top edge stays visible (box art keeps its logo).
    private static func fill(_ image: CGImage, in rect: CGRect, anchorTop: Bool = false) -> CGRect {
        let scale = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let y = anchorTop ? rect.maxY - size.height : rect.midY - size.height / 2
        return CGRect(x: rect.midX - size.width / 2, y: y, width: size.width, height: size.height)
    }

    private static func fillGradient(_ context: CGContext, _ rect: CGRect, top: CGColor, bottom: CGColor) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                        colors: [top, bottom] as CFArray, locations: [0, 1]) else { return }
        context.saveGState()
        context.clip(to: rect)
        context.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.maxY),
                                   end: CGPoint(x: rect.midX, y: rect.minY), options: [])
        context.restoreGState()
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

    static func drawText(_ text: String, in rect: CGRect, size: CGFloat, color: CGColor,
                         context: CGContext, centered: Bool = false, regular: Bool = false) {
        let font = CTFontCreateWithName((regular ? "Helvetica" : "Helvetica-Bold") as CFString, size, nil)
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

    var accentLight: CGColor {
        switch self {
        case .gb: CGColor(srgbRed: 0.55, green: 0.47, blue: 0.86, alpha: 1)
        case .gba: CGColor(srgbRed: 0.45, green: 0.38, blue: 0.82, alpha: 1)
        case .nds: CGColor(srgbRed: 0.66, green: 0.69, blue: 0.73, alpha: 1)
        }
    }

    var bannerLabel: String {
        switch self {
        case .gb: "Game Boy"
        case .gba: "Game Boy Advance"
        case .nds: "Nintendo DS"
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
