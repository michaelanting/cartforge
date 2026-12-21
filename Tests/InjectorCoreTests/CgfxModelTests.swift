import Foundation
import Testing
@testable import InjectorCore

/// Banner model geometry, checked on real CGFX files when they are on this machine.
struct CgfxModelTests {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static let samples: [String] = [
        repository.appendingPathComponent("Vendor/tools/nds/template.bcmdl").path,
        "/private/tmp/claude-501/s/075538745353/scratchpad/crystal.cgfx",
    ]

    @Test(arguments: samples)
    func parsesSampleModel(path: String) throws {
        guard let contents = FileManager.default.contents(atPath: path) else {
            #expect(Bool(true), "Sample model not found, skipped: \(path)")
            return
        }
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

    @Test func crystalUsesItsTextures() throws {
        guard let contents = FileManager.default.contents(atPath: Self.samples[1]) else {
            #expect(Bool(true), "Sample model not found, skipped")
            return
        }
        let model = try CgfxModel.parse([UInt8](contents))
        let used = Set(model.meshes.compactMap(\.textureName))
        #expect(used.contains("COMMON1"))
        #expect(used.contains("COMMON2"))
    }

    @Test func templateUsesItsTexture() throws {
        guard let contents = FileManager.default.contents(atPath: Self.samples[0]) else {
            #expect(Bool(true), "Sample model not found, skipped")
            return
        }
        let model = try CgfxModel.parse([UInt8](contents))
        #expect(model.meshes.contains { $0.textureName == "COMMON" })
    }

    @Test func rejectsNonCgfx() {
        #expect(throws: InjectorError.self) { try CgfxModel.parse([UInt8](repeating: 0, count: 64)) }
    }
}
