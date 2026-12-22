import CoreGraphics
import Foundation

/// `face_cgb.ttp` in the GB/GBC Virtual Console RomFS: the console front shown around the game when
/// the player holds SELECT or START. A 0x20-byte header (`TTPF`, version 3, 512x256), the picture as
/// RGBA8 in 3DS tiles, then a small block with the lit power LED that is kept as it is.
public struct Ttpf: Sendable {
    public static let width = 512, height = 256
    static let headerSize = 0x20
    static var imageSize: Int { width * height * 4 }
    /// The part of the picture on the 400x240 top screen.
    public static let visible = (x: 56, y: 8, width: 400, height: 240)
    /// The transparent hole the game shows through, in picture pixels.
    public static let window = (x: 176, y: 56, width: 160, height: 144)

    public private(set) var data: [UInt8]

    public init(_ data: [UInt8]) throws {
        guard data.count >= Self.headerSize + Self.imageSize, data.starts(withASCII: "TTPF") else {
            throw InjectorError("De rand van de donor (face_cgb.ttp) heeft een onbekend formaat.")
        }
        guard Int(data.u16(0x14)) == Self.width, Int(data.u16(0x16)) == Self.height else {
            throw InjectorError("De rand van de donor (face_cgb.ttp) is niet 512 × 256 pixels.")
        }
        self.data = data
    }

    /// The picture as straight RGBA, top row first.
    public func image() throws -> [UInt8] {
        try TextureCodec.decode(Array(data[Self.headerSize..<(Self.headerSize + Self.imageSize)]),
                                width: Self.width, height: Self.height, format: .rgba8)
    }

    /// Replaces the picture; header and LED block stay byte for byte.
    public mutating func setImage(_ rgba: [UInt8]) throws {
        guard rgba.count == Self.imageSize else { throw InjectorError("De rand heeft de verkeerde grootte.") }
        let encoded = try TextureCodec.encode(rgba, width: Self.width, height: Self.height, format: .rgba8)
        data.replaceSubrange(Self.headerSize..<(Self.headerSize + Self.imageSize), with: encoded)
    }
}

/// Which border a GB/GBC game shows with SELECT or START.
public enum BorderChoice: Codable, Hashable, Sendable {
    /// The donor's own border, unchanged.
    case original
    /// CartForge's own drawing of a console front without logos, in this shell colour.
    case drawn(ColorRGB)
    /// The user's own picture: 400x240 (the top screen) or 512x256 (the whole file).
    case custom(URL)
}

public enum Border {
    /// Where the border lives in the GB/GBC Virtual Console RomFS.
    public static let facePath = "/face_cgb.ttp"

    /// A border picture of the user, checked and placed in a 512x256 face. `coveredWindow` says
    /// that the game window was not transparent and has been cut out.
    public static func custom(_ url: URL) throws -> (rgba: [UInt8], coveredWindow: Bool) {
        let image = try Art.loadImage(url)
        let fitsScreen = image.width == Ttpf.visible.width && image.height == Ttpf.visible.height
        let fitsFile = image.width == Ttpf.width && image.height == Ttpf.height
        guard fitsScreen || fitsFile else {
            throw InjectorError("Een rand moet 400 × 240 of 512 × 256 pixels zijn; deze is \(image.width) × \(image.height).")
        }
        var rgba = try canvas { context in
            let x = fitsScreen ? Ttpf.visible.x : 0, y = fitsScreen ? Ttpf.visible.y : 0
            context.draw(image, in: rect(x, y, image.width, image.height))
        }
        var covered = false
        forWindow { o in
            if rgba[o + 3] != 0 { covered = true }
            rgba.replaceSubrange(o..<(o + 4), with: [0, 0, 0, 0])
        }
        return (rgba, covered)
    }

    /// CartForge's own console front: shell, dark lens, screen bezel and the spot where the
    /// emulator lights the power LED. No text or logos.
    public static func drawn(_ color: ColorRGB) throws -> [UInt8] {
        var rgba = try canvas { context in
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(rect(0, 0, Ttpf.width, Ttpf.height))
            // Shell, running past the top and bottom of the screen.
            let shell = rect(112, -16, 288, 288)
            let shellPath = CGPath(roundedRect: shell, cornerWidth: 22, cornerHeight: 22, transform: nil)
            context.saveGState()
            context.addPath(shellPath)
            context.clip()
            gradient(context, shell, top: shade(color, 0.10), bottom: shade(color, -0.16))
            // Rounded edges catch the light on the sides.
            context.setStrokeColor(srgb(shade(color, 0.22), alpha: 0.7))
            context.setLineWidth(3)
            context.addPath(CGPath(roundedRect: shell.insetBy(dx: 3, dy: 3), cornerWidth: 19, cornerHeight: 19, transform: nil))
            context.strokePath()
            context.restoreGState()
            context.setStrokeColor(CGColor(gray: 0, alpha: 0.45))
            context.setLineWidth(1)
            context.addPath(shellPath)
            context.strokePath()

            // The lens, with the larger rounded corner at the bottom right.
            let lens = topLeft(130, 22, 252, 222)
            let lensPath = roundedRect(lens, radius: 12, bottomRight: 30)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: CGColor(gray: 0, alpha: 0.6))
            context.addPath(lensPath)
            context.setFillColor(CGColor(srgbRed: 0.12, green: 0.11, blue: 0.12, alpha: 1))
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(lensPath)
            context.clip()
            gradient(context, lens, top: ColorRGB(r: 0x2A, g: 0x27, b: 0x2A), bottom: ColorRGB(r: 0x16, g: 0x14, b: 0x16))
            context.restoreGState()
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.10))
            context.setLineWidth(1)
            context.addPath(roundedRect(lens.insetBy(dx: 1, dy: 1), radius: 11, bottomRight: 29))
            context.strokePath()

            // A thin black bezel around the game.
            let w = Ttpf.window
            context.setFillColor(CGColor(gray: 0.02, alpha: 1))
            context.fill(topLeft(w.x - 4, w.y - 4, w.width + 8, w.height + 8))

            // The LED socket: the emulator draws the lit LED here (at 136,92 in the file).
            let led = topLeft(140, 96, 8, 8)
            context.setFillColor(CGColor(srgbRed: 0.22, green: 0.04, blue: 0.04, alpha: 1))
            context.fillEllipse(in: led)
            context.setStrokeColor(CGColor(gray: 0, alpha: 0.8))
            context.setLineWidth(1)
            context.strokeEllipse(in: led)
        }
        forWindow { o in rgba.replaceSubrange(o..<(o + 4), with: [0, 0, 0, 0]) }
        return rgba
    }

    /// The 512x256 picture of a choice, as straight RGBA.
    public static func picture(_ choice: BorderChoice, donor: [UInt8]) throws -> [UInt8] {
        switch choice {
        case .original: try Ttpf(donor).image()
        case .drawn(let color): try drawn(color)
        case .custom(let url): try custom(url).rgba
        }
    }

    /// The face file for a build, or nil to keep the donor's own.
    public static func face(_ choice: BorderChoice, donor: [UInt8]) throws -> [UInt8]? {
        if choice == .original { return nil }
        var face = try Ttpf(donor)
        try face.setImage(picture(choice, donor: donor))
        return face.data
    }

    /// The 400x240 top screen as the player sees it with SELECT held: the game in the window and
    /// the border around it, with the power LED lit.
    public static func screen(_ picture: [UInt8], game: CGImage?) throws -> CGImage {
        let v = Ttpf.visible, w = Ttpf.window
        let border = try BannerTemplate.image(picture, width: Ttpf.width, height: Ttpf.height)
        guard let context = CGContext(data: nil, width: v.width, height: v.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw InjectorError("Kan de rand niet tekenen.") }
        func flip(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> CGRect {
            CGRect(x: x, y: v.height - y - height, width: width, height: height)
        }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(flip(0, 0, v.width, v.height))
        let window = flip(w.x - v.x, w.y - v.y, w.width, w.height)
        if let game {
            context.interpolationQuality = .none
            context.draw(game, in: window)
        } else {
            context.setFillColor(CGColor(srgbRed: 0.6, green: 0.65, blue: 0.55, alpha: 1))
            context.fill(window)
        }
        context.interpolationQuality = .none
        context.draw(border, in: flip(-v.x, -v.y, Ttpf.width, Ttpf.height))
        // The emulator's lit LED.
        context.setShadow(offset: .zero, blur: 4, color: CGColor(srgbRed: 1, green: 0.2, blue: 0.2, alpha: 0.9))
        context.setFillColor(CGColor(srgbRed: 1, green: 0.25, blue: 0.2, alpha: 1))
        context.fillEllipse(in: flip(144 - v.x - 3, 100 - v.y - 3, 6, 6))
        guard let image = context.makeImage() else { throw InjectorError("Kan de rand niet tekenen.") }
        return image
    }

    // MARK: Drawing helpers (top-left coordinates in a 512x256 picture)

    private static func canvas(_ body: (CGContext) -> Void) throws -> [UInt8] {
        let width = Ttpf.width, height = Ttpf.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ok: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            body(context)
            return true
        }
        guard ok else { throw InjectorError("Kan de rand niet tekenen.") }
        // Back to straight alpha, as the texture stores it.
        for o in stride(from: 0, to: pixels.count, by: 4) where pixels[o + 3] > 0 && pixels[o + 3] < 255 {
            let a = Int(pixels[o + 3])
            for c in 0..<3 { pixels[o + c] = UInt8(min(255, Int(pixels[o + c]) * 255 / a)) }
        }
        return pixels
    }

    private static func forWindow(_ body: (Int) -> Void) {
        let w = Ttpf.window
        for y in w.y..<(w.y + w.height) {
            for x in w.x..<(w.x + w.width) { body((y * Ttpf.width + x) * 4) }
        }
    }

    /// A rectangle given from the top-left, in CoreGraphics' bottom-left space.
    private static func topLeft(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> CGRect {
        CGRect(x: x, y: Ttpf.height - y - height, width: width, height: height)
    }

    private static func rect(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> CGRect { topLeft(x, y, width, height) }

    private static func roundedRect(_ r: CGRect, radius: CGFloat, bottomRight: CGFloat) -> CGPath {
        // Bottom in picture terms is minY in CoreGraphics.
        let path = CGMutablePath()
        path.move(to: CGPoint(x: r.minX + radius, y: r.maxY))
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: bottomRight)
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: radius)
        path.closeSubpath()
        return path
    }

    private static func srgb(_ c: ColorRGB, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: alpha)
    }

    /// Lighter (positive) or darker (negative) by a fraction.
    static func shade(_ c: ColorRGB, _ amount: Double) -> ColorRGB {
        func f(_ v: UInt8) -> UInt8 {
            let d = Double(v)
            return UInt8(max(0, min(255, amount >= 0 ? d + (255 - d) * amount : d * (1 + amount))).rounded())
        }
        return ColorRGB(r: f(c.r), g: f(c.g), b: f(c.b))
    }

    private static func gradient(_ context: CGContext, _ rect: CGRect, top: ColorRGB, bottom: ColorRGB) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                        colors: [srgb(top), srgb(bottom)] as CFArray, locations: [0, 1]) else { return }
        context.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.maxY),
                                   end: CGPoint(x: rect.midX, y: rect.minY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}
