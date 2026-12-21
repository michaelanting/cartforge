import simd

extension CgfxModel {
    /// The model-space box of a texture rectangle (UVs 0...1, top-left origin) on the meshes that
    /// use `texture`: each corner is found in a triangle by its UVs. nil when a corner is not on
    /// any triangle. Used to point the preview camera at the art on flat models.
    public func bounds(ofUV rect: (minU: Float, minV: Float, maxU: Float, maxV: Float),
                       texture: String) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        let corners: [SIMD2<Float>] = [[rect.minU, rect.minV], [rect.maxU, rect.minV], [rect.minU, rect.maxV], [rect.maxU, rect.maxV]]
        var points: [SIMD3<Float>] = []
        for corner in corners {
            guard let point = position(atUV: corner, texture: texture) else { return nil }
            points.append(point)
        }
        return (points.reduce(points[0], simd_min), points.reduce(points[0], simd_max))
    }

    private func position(atUV uv: SIMD2<Float>, texture: String) -> SIMD3<Float>? {
        for mesh in meshes where mesh.textureName == texture {
            guard let uvs = mesh.uvs else { continue }
            for t in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
                let i = (Int(mesh.indices[t]), Int(mesh.indices[t + 1]), Int(mesh.indices[t + 2]))
                let a = uvs[i.0], b = uvs[i.1], c = uvs[i.2]
                let v0 = b - a, v1 = c - a, v2 = uv - a
                let d = v0.x * v1.y - v1.x * v0.y
                guard abs(d) > 1e-9 else { continue }
                let w1 = (v2.x * v1.y - v1.x * v2.y) / d
                let w2 = (v0.x * v2.y - v2.x * v0.y) / d
                let w0 = 1 - w1 - w2
                if w0 >= -1e-4 && w1 >= -1e-4 && w2 >= -1e-4 {
                    return mesh.positions[i.0] * w0 + mesh.positions[i.1] * w1 + mesh.positions[i.2] * w2
                }
            }
        }
        return nil
    }
}
