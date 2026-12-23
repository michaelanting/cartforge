import Foundation
import Testing
@testable import InjectorCore

/// Banner model geometry, checked on the GB/GBC banner donor installed on this Mac (only read), and on
/// a small model made here.
struct CgfxModelTests {
    static let donor = AppPaths.userSupport.appendingPathComponent("templates/banner-gb/banner.cgfx")
    static var donorPresent: Bool { FileManager.default.fileExists(atPath: donor.path) }

    @Test(.enabled(if: donorPresent, "needs an imported GB/GBC banner donor"))
    func parsesDonorModel() throws {
        let contents = try Data(contentsOf: Self.donor)
        let data = [UInt8](contents)
        let model = try CgfxModel.parse(data)
        let textures = Set(try Cgfx(data).textures.map(\.name))

        #expect(!model.meshes.isEmpty)
        for mesh in model.meshes {
            #expect(!mesh.positions.isEmpty, "\(mesh.name) has no vertices")
            #expect(mesh.indices.count % 3 == 0)
            #expect(mesh.indices.allSatisfy { Int($0) < mesh.positions.count }, "\(mesh.name) has an index out of range")
            if let uvs = mesh.uvs { #expect(uvs.count == mesh.positions.count) }
            if let normals = mesh.normals { #expect(normals.count == mesh.positions.count) }
            if let colors = mesh.colors { #expect(colors.count == mesh.positions.count) }
            #expect(mesh.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            if let texture = mesh.textureName {
                #expect(textures.contains(texture), "\(mesh.name) uses unknown texture \(texture)")
            }
        }
        // The main (textured) meshes carry UVs and name a texture of the file.
        let textured = model.meshes.filter { $0.textureName != nil }
        #expect(!textured.isEmpty)
        #expect(textured.allSatisfy { $0.uvs != nil })

        let obj = model.objText()
        #expect(obj.contains("\nv "))
        #expect(obj.contains("\nf "))
    }

    @Test(.enabled(if: donorPresent, "needs an imported GB/GBC banner donor"))
    func donorUsesItsTextures() throws {
        let data = [UInt8](try Data(contentsOf: Self.donor))
        let used = Set(try CgfxModel.parse(data).meshes.compactMap(\.textureName))
        #expect(used.contains("COMMON1"))
        #expect(used.contains("COMMON2"))
        // Every texture can be decoded, and the banner can be painted.
        let cgfx = try Cgfx(data)
        for texture in cgfx.textures { _ = try cgfx.decode(texture) }
        let config = try #require(BannerTemplate.defaultConfig(cgfx))
        #expect(try BannerTemplate(cgfx: cgfx, cwav: nil, config: config).build(art: nil, title: "Test").count == data.count)
    }

    /// One triangle: an interleaved position and bone index per vertex, and one bone.
    private static func triangle() -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 0x1000)
        func u32(_ at: Int, _ value: Int) { data.put32(UInt32(truncatingIfNeeded: value), at: at) }
        func float(_ at: Int, _ value: Float) { data.put32(value.bitPattern, at: at) }
        func pointer(_ at: Int, _ target: Int) { u32(at, target - at) }
        func list(_ at: Int, _ count: Int, _ target: Int) { u32(at, count); pointer(at + 4, target) }
        func dict(_ at: Int, value: Int) { data.put(Array("DICT".utf8), at: at); u32(at + 8, 1); pointer(at + 0x1C + 12, value) }
        data.put(Array("CGFX".utf8), at: 0); data.put16(0x14, at: 6); data.put(Array("DATA".utf8), at: 0x14)
        list(0x1C, 1, 0x100); dict(0x100, value: 0x200)
        let model = 0x200, mesh = 0x340, shape = 0x400, part = 0x520, buffer = 0x580, bone = 0xA00
        u32(model, 0x80)
        for i in 0..<3 { float(model + 0x30 + i * 4, 1); float(bone + 0x20 + i * 4, 1) }
        list(model + 0xB4, 1, 0x300); pointer(0x300, mesh)
        list(model + 0xC4, 1, 0x304); pointer(0x304, shape)
        pointer(model + 0xE0, 0x900); list(0x918, 1, 0x940); dict(0x940, value: bone); u32(bone + 0x0C, -1)
        data[mesh + 0x24] = 1; data.put16(0xFFFF, at: mesh + 0x26)
        list(shape + 0x2C, 1, 0x500); pointer(0x500, part)
        list(shape + 0x38, 1, 0x504); pointer(0x504, buffer)
        list(part, 1, 0x5E0)
        list(part + 0x0C, 1, 0x5F0); pointer(0x5F0, 0x5F8); list(0x5F8, 1, 0x608); pointer(0x608, 0x610)
        u32(0x610, 0x1401); list(0x618, 3, 0x630); data.put([0, 1, 2], at: 0x630)
        u32(buffer, 0x4000_0002); list(buffer + 0x14, 48, 0x700); u32(buffer + 0x24, 16); list(buffer + 0x28, 2, 0x640)
        for (i, (at, name, elements, offset)) in [(0x680, 0, 3, 0), (0x6C0, 7, 1, 12)].enumerated() {
            pointer(0x640 + i * 4, at)
            u32(at + 4, name); u32(at + 0x24, 0x1406); u32(at + 0x28, elements); float(at + 0x2C, 1); u32(at + 0x30, offset)
        }
        float(0x710, 1); float(0x724, 1)
        return data
    }

    @Test func parsesATriangle() throws {
        let mesh = try #require(try CgfxModel.parse(Self.triangle()).meshes.first)
        #expect(mesh.positions == [[0, 0, 0], [1, 0, 0], [0, 1, 0]])
        #expect(mesh.indices == [0, 1, 2])
    }

    /// Field, value: each made the parser read outside its data or ask for an absurd amount of memory.
    @Test(arguments: [(0x6A8, -1), (0x6A8, 9), (0x6B0, -4096), (0x5A4, -16), (0xA08, 0x7FFF_FFFF)])
    func damagedModelIsRefused(_ field: Int, _ value: Int) {
        var data = Self.triangle()
        data.put32(UInt32(truncatingIfNeeded: value), at: field)
        #expect(throws: InjectorError.self) { try CgfxModel.parse(data) }
    }

    @Test(arguments: [Float.nan, .infinity, -.infinity, 1e30])
    func strangeBoneIndexDoesNotCrash(_ value: Float) throws {
        var data = Self.triangle()
        for vertex in 0..<3 { data.put32(value.bitPattern, at: 0x70C + vertex * 16) }
        #expect(try CgfxModel.parse(data).meshes.first?.positions.count == 3)
    }

    @Test func rejectsNonCgfx() {
        #expect(throws: InjectorError.self) { try CgfxModel.parse([UInt8](repeating: 0, count: 64)) }
    }
}
