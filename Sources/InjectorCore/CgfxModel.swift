import Foundation
import simd

// Geometry of a CGFX model (3DS banner models), for showing it in SceneKit.
//
// Layout follows SPICA's CtrGfx classes: every object field is read in declaration order
// (base classes first), lists and dictionaries are a count followed by a self-relative
// pointer, a list of classes is a list of self-relative pointers, and typed objects
// (`TypeChoice`) start with a u32 type id.

public struct CgfxMesh: Sendable {
    /// Mesh name, or the mesh node or shape name when the mesh has none.
    public var name: String
    /// Model space, bind pose: attribute scale, shape position offset and bone transform applied.
    public var positions: [SIMD3<Float>]
    public var normals: [SIMD3<Float>]?
    /// 0...1.
    public var colors: [SIMD4<Float>]?
    /// Texture coordinate of the material's first texture, with its coordinator transform applied;
    /// (0,0) is the top-left of the decoded texture image, (1,1) the bottom-right.
    public var uvs: [SIMD2<Float>]?
    /// Triangle list.
    public var indices: [UInt32]
    /// Texture of the material's first texture mapper.
    public var textureName: String?
    public var visible: Bool
}

public struct CgfxModel: Sendable {
    public var meshes: [CgfxMesh]

    /// Parses the first model of a whole CGFX file.
    public static func parse(_ data: [UInt8]) throws -> CgfxModel {
        try CgfxModelParser(data: data).parse()
    }

    /// Wavefront OBJ (positions, texture coordinates with V up, faces), one group per mesh.
    public func objText() -> String {
        var out = "# CGFX model\n"
        var base = 1
        for mesh in meshes {
            out += "g \(mesh.name.isEmpty ? "mesh" : mesh.name.replacingOccurrences(of: " ", with: "_"))\n"
            if let texture = mesh.textureName { out += "# texture \(texture)\n" }
            if !mesh.visible { out += "# hidden\n" }
            for p in mesh.positions { out += "v \(p.x) \(p.y) \(p.z)\n" }
            if let uvs = mesh.uvs {
                // OBJ has V = 0 at the bottom of the image.
                for uv in uvs { out += "vt \(uv.x) \(1 - uv.y)\n" }
            }
            let hasUV = mesh.uvs != nil
            for t in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
                let a = Int(mesh.indices[t]) + base, b = Int(mesh.indices[t + 1]) + base, c = Int(mesh.indices[t + 2]) + base
                out += hasUV ? "f \(a)/\(a) \(b)/\(b) \(c)/\(c)\n" : "f \(a) \(b) \(c)\n"
            }
            base += mesh.positions.count
        }
        return out
    }
}

// MARK: - Parser

private enum AttributeName: Int {
    case position = 0, normal, tangent, color, texCoord0, texCoord1, texCoord2, boneIndex, boneWeight
}

/// One vertex attribute of a shape: a stream (stride/offset into a raw buffer) or a fixed value.
private struct VertexAttribute {
    var name: Int
    var format: UInt32 // GL data type
    var elements: Int
    var scale: Float
    var buffer: Range<Int>? // nil for fixed attributes
    var stride: Int
    var offset: Int
    var fixed: SIMD4<Float>

    var vertexCount: Int {
        guard let buffer else { return Int.max }
        guard stride > 0 else { return 0 }
        let size = elements * CgfxModelParser.formatSize(format)
        return buffer.count >= offset + size ? (buffer.count - offset - size) / stride + 1 : 0
    }
}

private struct TextureCoordinator {
    var source: Int
    var mappingType: UInt32
    var transformType: UInt32
    var scale: SIMD2<Float>
    var rotation: Float
    var translation: SIMD2<Float>

    /// SPICA's TextureTransform.GetTransform, written out for one coordinate.
    func apply(_ uv: SIMD2<Float>) -> SIMD2<Float> {
        let sx = scale.x, sy = scale.y, tx = translation.x, ty = translation.y
        let ca = cos(rotation), sa = sin(rotation)
        var ox: Float = 0, oy: Float = 0
        switch transformType {
        case 0: // Maya
            ox = sx * ((0.5 * sa - 0.5 * ca) + 0.5 - tx)
            oy = sy * ((0.5 * -sa - 0.5 * ca) + 0.5 - ty)
        case 1: // SoftImage
            ox = sx * (-ca * tx - sa * ty)
            oy = sy * (sa * tx - ca * ty)
        case 2: // 3ds Max
            ox = sx * ca * (-tx - 0.5) - sx * sa * (ty - 0.5) + 0.5
            oy = sy * sa * (-tx - 0.5) + sy * ca * (ty - 0.5) + 0.5
        default:
            break
        }
        return SIMD2(sx * ca * uv.x - sx * sa * uv.y + ox,
                     sy * sa * uv.x + sy * ca * uv.y + oy)
    }
}

private struct Material {
    var textureName: String?
    var coordinator: TextureCoordinator?
}

struct CgfxModelParser {
    let data: [UInt8]
    /// Far more than a banner has. Lists may point at the same faces over and over, so a small
    /// crafted file could otherwise keep the parser busy forever.
    private static let maxIndices = 3_000_000

    static func formatSize(_ format: UInt32) -> Int {
        switch format {
        case 0x1400, 0x1401: 1
        case 0x1402, 0x1403: 2
        default: 4
        }
    }

    // MARK: Primitive reads

    private func check(_ offset: Int, _ size: Int) throws {
        guard offset >= 0, offset + size <= data.count else {
            throw InjectorError("CGFX-model: verwijzing buiten het bestand (0x\(String(offset, radix: 16))).")
        }
    }

    func u32(_ offset: Int) throws -> UInt32 {
        try check(offset, 4)
        return data.u32(offset)
    }

    func int(_ offset: Int) throws -> Int { Int(Int32(bitPattern: try u32(offset))) }

    func f32(_ offset: Int) throws -> Float { Float(bitPattern: try u32(offset)) }

    func vec2(_ offset: Int) throws -> SIMD2<Float> { SIMD2(try f32(offset), try f32(offset + 4)) }

    func vec3(_ offset: Int) throws -> SIMD3<Float> { SIMD3(try f32(offset), try f32(offset + 4), try f32(offset + 8)) }

    /// Self-relative pointer stored at `offset`; nil when zero.
    func pointer(_ offset: Int) throws -> Int? {
        let value = try int(offset)
        guard value != 0 else { return nil }
        let target = offset + value
        try check(target, 1)
        return target
    }

    func string(_ offset: Int) throws -> String {
        guard let at = try pointer(offset) else { return "" }
        let end = data[at...].firstIndex(of: 0) ?? data.count
        return String(decoding: data[at..<end], as: UTF8.self)
    }

    /// Count and pointer: the offsets of a list's elements (`elementSize` apart).
    func list(_ offset: Int, elementSize: Int) throws -> [Int] {
        let count = try int(offset)
        guard count > 0, let at = try pointer(offset + 4) else { return [] }
        guard count < 1_000_000 else { throw InjectorError("CGFX-model: ongeldige lijstlengte.") }
        try check(at, count * elementSize)
        return (0..<count).map { at + $0 * elementSize }
    }

    /// Count and pointer to a list of pointers: the objects' offsets (nil entries skipped).
    func objects(_ offset: Int) throws -> [Int] {
        try list(offset, elementSize: 4).compactMap { try pointer($0) }
    }

    /// Count and pointer to a raw byte buffer.
    func bytes(_ offset: Int) throws -> Range<Int>? {
        let count = try int(offset)
        guard count > 0, let at = try pointer(offset + 4) else { return nil }
        try check(at, count)
        return at..<(at + count)
    }

    /// Count and pointer to a DICT: its entries' names and value offsets, in order.
    func dict(_ offset: Int) throws -> [(name: String, value: Int?)] {
        guard try int(offset) > 0, let at = try pointer(offset + 4) else { return [] }
        guard data.matches(ascii: "DICT", at: at) else { throw InjectorError("CGFX-model: DICT verwacht.") }
        let count = try int(at + 8)
        guard count >= 0, count < 100_000 else { throw InjectorError("CGFX-model: ongeldige DICT.") }
        return try (0..<count).map { index in
            let node = at + 0x1C + index * 0x10
            return (try string(node + 8), try pointer(node + 12))
        }
    }

    // MARK: Model

    func parse() throws -> CgfxModel {
        guard data.starts(withASCII: "CGFX"), data.count >= 0x14 else { throw InjectorError("Geen CGFX-bestand.") }
        let dataSection = Int(data.u16(6))
        guard data.matches(ascii: "DATA", at: dataSection) else { throw InjectorError("CGFX zonder DATA-sectie.") }
        let contents = dataSection + 8
        guard let model = try dict(contents).first?.value else { throw InjectorError("Het CGFX-bestand bevat geen model.") }

        let typeId = try u32(model)
        let modelTransform = try Self.transform(scale: vec3(model + 0x30), rotation: vec3(model + 0x3C),
                                                translation: vec3(model + 0x48))
        let meshes = try objects(model + 0xB4)
        let materials = try dict(model + 0xBC).map { try $0.value.map(material) ?? Material() }
        let shapes = try objects(model + 0xC4)
        let nodeVisibility = try dict(model + 0xCC).map { try $0.value.map { try u32($0 + 4) != 0 } ?? true }
        let bones = typeId & 0x80 != 0 ? try skeleton(pointer(model + 0xE0)) : []

        var result: [CgfxMesh] = []
        var indexBudget = Self.maxIndices
        for mesh in meshes {
            let shapeIndex = try int(mesh + 0x18), materialIndex = try int(mesh + 0x1C)
            guard shapes.indices.contains(shapeIndex) else { continue }
            try check(mesh + 0x24, 4)
            let meshNode = Int(Int16(bitPattern: data.u16(mesh + 0x26)))
            var visible = data[mesh + 0x24] != 0
            if nodeVisibility.indices.contains(meshNode) { visible = visible && nodeVisibility[meshNode] }
            let material = materials.indices.contains(materialIndex) ? materials[materialIndex] : Material()
            let shape = shapes[shapeIndex]
            var name = try string(mesh + 0x0C)
            if name.isEmpty { name = try string(mesh + 0x70) }
            if name.isEmpty { name = try string(shape + 0x0C) }
            var built = try self.shape(shape, material: material, bones: bones, model: modelTransform,
                                       indexBudget: &indexBudget)
            built.name = name
            built.visible = visible
            result.append(built)
        }
        return CgfxModel(meshes: result)
    }

    // MARK: Skeleton

    /// Bind-pose world transforms, by bone index.
    private func skeleton(_ at: Int?) throws -> [simd_float4x4] {
        guard let at else { return [] }
        var locals: [Int: (parent: Int, local: simd_float4x4)] = [:]
        for entry in try dict(at + 0x18) {
            guard let bone = entry.value else { continue }
            let index = try int(bone + 0x08), parent = try int(bone + 0x0C)
            let local = try Self.transform(scale: vec3(bone + 0x20), rotation: vec3(bone + 0x2C),
                                           translation: vec3(bone + 0x38))
            locals[index] = (parent, local)
        }
        guard let last = locals.keys.max(), last >= 0 else { return [] }
        guard last < 4096 else { throw InjectorError("CGFX-model: ongeldig aantal botten.") }
        var world = [simd_float4x4?](repeating: nil, count: last + 1)
        func resolve(_ index: Int, depth: Int) -> simd_float4x4 {
            if let done = world[index] { return done }
            guard let bone = locals[index] else { return matrix_identity_float4x4 }
            var matrix = bone.local
            if bone.parent >= 0, bone.parent <= last, bone.parent != index, depth < 64 {
                matrix = resolve(bone.parent, depth: depth + 1) * matrix
            }
            world[index] = matrix
            return matrix
        }
        return (0...last).map { resolve($0, depth: 0) }
    }

    /// Scale, then rotation X, Y, Z (radians), then translation.
    static func transform(scale: SIMD3<Float>, rotation: SIMD3<Float>, translation: SIMD3<Float>) -> simd_float4x4 {
        func rotate(_ angle: Float, _ axis: SIMD3<Float>) -> simd_float4x4 {
            simd_float4x4(simd_quatf(angle: angle, axis: axis))
        }
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4(translation, 1)
        let s = simd_float4x4(diagonal: SIMD4(scale, 1))
        return t * rotate(rotation.z, [0, 0, 1]) * rotate(rotation.y, [0, 1, 0]) * rotate(rotation.x, [1, 0, 0]) * s
    }

    // MARK: Material

    private func material(_ at: Int) throws -> Material {
        var material = Material()
        // TextureCoords[3] (0x58 bytes each) at 0x16C, then the TextureMappers' 3 pointers.
        let coord = at + 0x16C
        material.coordinator = TextureCoordinator(
            source: try int(coord), mappingType: try u32(coord + 4), transformType: try u32(coord + 0x0C),
            scale: try vec2(coord + 0x10), rotation: try f32(coord + 0x18), translation: try vec2(coord + 0x1C))
        if let mapper = try pointer(at + 0x16C + 3 * 0x58), let reference = try pointer(mapper + 8) {
            let path = try string(reference + 0x18)
            material.textureName = path.isEmpty ? try string(reference + 0x0C) : path
        }
        return material
    }

    // MARK: Shape

    /// Values per vertex of a stream (1 to 4).
    private func elements(_ offset: Int) throws -> Int {
        let count = try int(offset)
        guard (1...4).contains(count) else { throw InjectorError("CGFX-model: ongeldige vertexgegevens.") }
        return count
    }

    private func vertexAttributes(_ shape: Int) throws -> [VertexAttribute] {
        var attributes: [VertexAttribute] = []
        for buffer in try objects(shape + 0x38) {
            switch try u32(buffer) {
            case 0x4000_0001: // separate stream
                let format = try u32(buffer + 0x24), elements = try self.elements(buffer + 0x28)
                attributes.append(VertexAttribute(
                    name: try int(buffer + 4), format: format, elements: elements, scale: try f32(buffer + 0x2C),
                    buffer: try bytes(buffer + 0x14) ?? 0..<0, stride: elements * Self.formatSize(format),
                    offset: 0, fixed: .zero))
            case 0x4000_0002: // interleaved
                let raw = try bytes(buffer + 0x14) ?? 0..<0
                let stride = try int(buffer + 0x24)
                guard stride >= 0 else { throw InjectorError("CGFX-model: ongeldige vertexgegevens.") }
                for attribute in try objects(buffer + 0x28) {
                    let offset = try int(attribute + 0x30)
                    guard offset >= 0 else { throw InjectorError("CGFX-model: ongeldige vertexgegevens.") }
                    attributes.append(VertexAttribute(
                        name: try int(attribute + 4), format: try u32(attribute + 0x24), elements: try elements(attribute + 0x28),
                        scale: try f32(attribute + 0x2C), buffer: raw, stride: stride, offset: offset,
                        fixed: .zero))
                }
            case 0x8000_0000: // fixed value
                var value = SIMD4<Float>(0, 0, 0, 1)
                for (i, element) in try list(buffer + 0x18, elementSize: 4).prefix(4).enumerated() {
                    value[i] = try f32(element)
                }
                attributes.append(VertexAttribute(
                    name: try int(buffer + 4), format: try u32(buffer + 0x0C), elements: try int(buffer + 0x10),
                    scale: try f32(buffer + 0x14), buffer: nil, stride: 0, offset: 0, fixed: value))
            default:
                continue
            }
        }
        return attributes
    }

    private func read(_ attribute: VertexAttribute, vertex: Int) -> SIMD4<Float> {
        guard let buffer = attribute.buffer else { return attribute.fixed }
        var value = SIMD4<Float>(0, 0, 0, 1)
        let size = Self.formatSize(attribute.format)
        let start = buffer.lowerBound + vertex * attribute.stride + attribute.offset
        for i in 0..<min(attribute.elements, 4) {
            let at = start + i * size
            guard at + size <= buffer.upperBound else { break }
            let raw: Float
            switch attribute.format {
            case 0x1400: raw = Float(Int8(bitPattern: data[at]))
            case 0x1401: raw = Float(data[at])
            case 0x1402: raw = Float(Int16(bitPattern: data.u16(at)))
            case 0x1403: raw = Float(data.u16(at))
            default: raw = Float(bitPattern: data.u32(at))
            }
            value[i] = raw * attribute.scale
        }
        return value
    }

    /// Triangle list of one face descriptor.
    private func faceIndices(_ descriptor: Int) throws -> [Int] {
        let format = try u32(descriptor)
        try check(descriptor + 4, 1)
        let mode = data[descriptor + 4]
        guard let raw = try bytes(descriptor + 8) else { return [] }
        var indices: [Int] = []
        if format == 0x1403 {
            indices = stride(from: raw.lowerBound, to: raw.upperBound - 1, by: 2).map { Int(data.u16($0)) }
        } else {
            indices = raw.map { Int(data[$0]) }
        }
        switch mode {
        case 1, 5: // strip
            var out: [Int] = []
            for i in 0..<max(0, indices.count - 2) {
                let a = indices[i], b = indices[i + 1], c = indices[i + 2]
                guard a != b, b != c, a != c else { continue }
                out += i % 2 == 0 ? [a, b, c] : [b, a, c]
            }
            return out
        case 2, 6: // fan
            var out: [Int] = []
            for i in 1..<max(1, indices.count - 1) { out += [indices[0], indices[i], indices[i + 1]] }
            return out
        default:
            return Array(indices.prefix(indices.count / 3 * 3))
        }
    }

    private func shape(_ shape: Int, material: Material, bones: [simd_float4x4], model: simd_float4x4,
                       indexBudget: inout Int) throws -> CgfxMesh {
        let positionOffset = try vec3(shape + 0x20)
        let attributes = try vertexAttributes(shape)
        func attribute(_ name: AttributeName) -> VertexAttribute? { attributes.first { $0.name == name.rawValue } }

        let coordinator = material.coordinator
        let uvName: AttributeName = switch coordinator?.source ?? 0 {
        case 1: .texCoord1
        case 2: .texCoord2
        default: .texCoord0
        }
        let position = attribute(.position), normal = attribute(.normal), color = attribute(.color)
        let uv = attribute(uvName) ?? attribute(.texCoord0), boneIndex = attribute(.boneIndex)
        let vertexCount = attributes.filter { $0.buffer != nil }.map(\.vertexCount).min() ?? 0

        var mesh = CgfxMesh(name: "", positions: [], normals: normal != nil ? [] : nil, colors: color != nil ? [] : nil,
                            uvs: uv != nil ? [] : nil, indices: [], textureName: material.textureName, visible: true)
        guard let position else { return mesh }

        for subMesh in try objects(shape + 0x2C) {
            let boneTable = try list(subMesh, elementSize: 4).map { try int($0) }
            let skinning = try u32(subMesh + 8)
            var remap: [Int: UInt32] = [:]
            for face in try objects(subMesh + 0x0C) {
                for descriptor in try objects(face) {
                    let indices = try faceIndices(descriptor)
                    indexBudget -= indices.count
                    guard indexBudget >= 0 else { throw InjectorError("CGFX-model: te veel driehoeken.") }
                    for index in indices {
                        guard index < vertexCount else { continue }
                        if let existing = remap[index] {
                            mesh.indices.append(existing)
                            continue
                        }
                        // Smooth skinning stores model-space positions (bind pose); rigid and unskinned
                        // vertices are relative to the bone their bone index picks.
                        var transform = model
                        if skinning != 2, !boneTable.isEmpty {
                            let slot = boneIndex.flatMap { Int(exactly: read($0, vertex: index).x.rounded()) } ?? 0
                            let bone = boneTable.indices.contains(slot) ? boneTable[slot] : boneTable[0]
                            if bones.indices.contains(bone) { transform = model * bones[bone] }
                        }
                        let p = read(position, vertex: index)
                        let placed = transform * SIMD4(SIMD3(p.x, p.y, p.z) + positionOffset, 1)
                        mesh.positions.append(SIMD3(placed.x, placed.y, placed.z))
                        if let normal {
                            let n = read(normal, vertex: index)
                            let turned = transform * SIMD4(n.x, n.y, n.z, 0)
                            let v = SIMD3(turned.x, turned.y, turned.z)
                            mesh.normals?.append(simd_length(v) > 0 ? simd_normalize(v) : v)
                        }
                        if let color {
                            mesh.colors?.append(simd_clamp(read(color, vertex: index), .zero, .one))
                        }
                        if let uv {
                            let t = read(uv, vertex: index)
                            var coordinate = SIMD2(t.x, t.y)
                            if let coordinator, coordinator.mappingType == 0 { coordinate = coordinator.apply(coordinate) }
                            mesh.uvs?.append(SIMD2(coordinate.x, 1 - coordinate.y))
                        }
                        let new = UInt32(mesh.positions.count - 1)
                        remap[index] = new
                        mesh.indices.append(new)
                    }
                }
            }
        }
        return mesh
    }
}
