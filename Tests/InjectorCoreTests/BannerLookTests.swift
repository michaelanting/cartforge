import CoreGraphics
import Foundation
import Testing
@testable import InjectorCore

/// Shell colours, recolouring the 3D model's shell, and the SELECT/START border.
struct BannerLookTests {
    // MARK: Colours

    @Test func presetsAreUniqueAndRoundTrip() {
        let ids = ShellColors.gbc.map(\.id)
        #expect(Set(ids).count == ids.count)
        for shell in ShellColors.gbc {
            #expect(ColorRGB(hex: shell.color.hex) == shell.color)
            #expect(!shell.name.isEmpty)
        }
    }

    @Test func hexParsing() {
        #expect(ColorRGB(hex: "#510C7D") == ColorRGB(r: 0x51, g: 0x0C, b: 0x7D))
        #expect(ColorRGB(hex: "c3283c") == ColorRGB(r: 0xC3, g: 0x28, b: 0x3C))
        #expect(ColorRGB(hex: "#12345") == nil)
        #expect(ColorRGB(hex: "#GGGGGG") == nil)
    }

    // MARK: Shell band

    /// A 128x128 texture laid out like Nintendo's GB/GBC VC `COMMON1`: a shell band (rows 0-12,
    /// alpha 255 then 0), one blended row, then the dark lens.
    private func vcTexture(base: ColorRGB = ColorRGB(r: 0x51, g: 0x0C, b: 0x7D)) -> [UInt8] {
        let width = 128
        var rgba = [UInt8](repeating: 0, count: width * width * 4)
        let lens: [UInt8] = [0x15, 0x16, 0x0F]
        for y in 0..<width {
            for x in 0..<width {
                let o = (y * width + x) * 4
                switch y {
                case 0...12:
                    let shade = y == 0 && x % 3 == 0 ? 4 : 0
                    rgba[o] = base.r &+ UInt8(shade); rgba[o + 1] = base.g; rgba[o + 2] = base.b
                    rgba[o + 3] = y < 8 ? 255 : 0
                case 13:
                    for c in 0..<3 { rgba[o + c] = UInt8((Int([base.r, base.g, base.b][c]) + Int(lens[c])) / 2) }
                    rgba[o + 3] = 0x80
                default:
                    rgba[o] = lens[0] &+ UInt8(x % 2); rgba[o + 1] = lens[1]; rgba[o + 2] = lens[2]; rgba[o + 3] = 255
                }
            }
        }
        return rgba
    }

    @Test func findsTheShellBand() throws {
        let strip = try #require(BannerTemplate.findBodyStrip(vcTexture(), width: 128, height: 128))
        #expect(strip.rows == 0..<13)
        #expect(strip.blend == 13)
        #expect(strip.base == ColorRGB(r: 0x51, g: 0x0C, b: 0x7D))
    }

    @Test func flatOrSmallTexturesHaveNoBand() {
        let flat = [UInt8](repeating: 200, count: 128 * 128 * 4)
        #expect(BannerTemplate.findBodyStrip(flat, width: 128, height: 128) == nil)
        #expect(BannerTemplate.findBodyStrip([1, 2, 3], width: 128, height: 128) == nil)
        #expect(BannerTemplate.findBodyStrip(vcTexture(), width: 4, height: 4) == nil)
    }

    @Test func recolourChangesOnlyTheShellAndKeepsAlpha() throws {
        let original = vcTexture()
        let strip = try #require(BannerTemplate.findBodyStrip(original, width: 128, height: 128))
        var painted = original
        let berry = ColorRGB(r: 0xC3, g: 0x28, b: 0x3C)
        BannerTemplate.recolorBody(&painted, width: 128, strip: strip, to: berry)
        for y in 0..<128 {
            for x in 0..<128 {
                let o = (y * 128 + x) * 4
                #expect(painted[o + 3] == original[o + 3])
                if y > 13 { #expect(Array(painted[o..<(o + 3)]) == Array(original[o..<(o + 3)])) }
            }
        }
        // A flat shell pixel becomes the chosen colour exactly.
        let o = (4 * 128 + 10) * 4
        #expect(Array(painted[o..<(o + 3)]) == [berry.r, berry.g, berry.b])
        // The blended row moves about half way.
        let blend = (13 * 128 + 10) * 4
        #expect(painted[blend] > original[blend] && painted[blend] < berry.r)
    }

    // MARK: Border

    /// A face_cgb.ttp like the donor's: header, picture, LED block.
    private func donorFace() throws -> [UInt8] {
        var header = Array("TTPF".utf8) + [3, 0, 0, 0] + [UInt8](repeating: 0, count: 24)
        header[0x14] = 0x00; header[0x15] = 0x02; header[0x16] = 0x00; header[0x17] = 0x01
        var picture = [UInt8](repeating: 0, count: Ttpf.width * Ttpf.height * 4)
        for i in stride(from: 0, to: picture.count, by: 4) {
            picture[i] = UInt8(i / 4 % 251); picture[i + 1] = 0x0C; picture[i + 2] = 0x7D; picture[i + 3] = 255
        }
        let tail = (0..<4128).map { UInt8($0 % 256) }
        return header + (try TextureCodec.encode(picture, width: Ttpf.width, height: Ttpf.height, format: .rgba8)) + tail
    }

    @Test func ttpfRoundTripsByteForByte() throws {
        let data = try donorFace()
        var face = try Ttpf(data)
        try face.setImage(face.image())
        #expect(face.data == data)
    }

    @Test func drawnBorderKeepsHeaderAndLedAndOpensTheWindow() throws {
        let donor = try donorFace()
        let face = try #require(try Border.face(.drawn(ColorRGB(r: 0xC3, g: 0x28, b: 0x3C)), donor: donor))
        #expect(face.count == donor.count)
        let pictureEnd = 0x20 + Ttpf.width * Ttpf.height * 4
        #expect(Array(face[0..<0x20]) == Array(donor[0..<0x20]))
        #expect(Array(face[pictureEnd...]) == Array(donor[pictureEnd...]))
        let picture = try Ttpf(face).image()
        let w = Ttpf.window, v = Ttpf.visible
        for y in v.y..<(v.y + v.height) {
            for x in v.x..<(v.x + v.width) {
                let inWindow = (w.x..<(w.x + w.width)).contains(x) && (w.y..<(w.y + w.height)).contains(y)
                let alpha = picture[(y * Ttpf.width + x) * 4 + 3]
                #expect(inWindow ? alpha == 0 : alpha == 255)
            }
        }
    }

    @Test func originalBorderKeepsTheDonorFile() throws {
        #expect(try Border.face(.original, donor: donorFace()) == nil)
    }

    private func png(width: Int, height: Int, alpha: CGFloat) throws -> URL {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.3, alpha: alpha))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("border-\(UUID().uuidString).png")
        try Art.pngData(try #require(context.makeImage())).write(to: url)
        return url
    }

    @Test func customBorderIsPlacedAndItsWindowCutOut() throws {
        let url = try png(width: 400, height: 240, alpha: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        let (rgba, covered) = try Border.custom(url)
        #expect(covered)
        let w = Ttpf.window, v = Ttpf.visible
        #expect(rgba[(w.y * Ttpf.width + w.x) * 4 + 3] == 0)
        #expect(rgba[(v.y * Ttpf.width + v.x) * 4 + 3] == 255)
        // Outside the top screen nothing is drawn.
        #expect(rgba[3] == 0)
    }

    @Test func customBorderOfTheWrongSizeIsRefused() throws {
        let url = try png(width: 401, height: 240, alpha: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: InjectorError.self) { try Border.custom(url) }
    }

    @Test func topScreenPreviewIsTheScreenSize() throws {
        let screen = try Border.screen(Border.drawn(ColorRGB(r: 0x04, g: 0x7E, b: 0x8D)), game: nil)
        #expect(screen.width == 400 && screen.height == 240)
    }
}
