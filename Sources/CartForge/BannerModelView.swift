import AppKit
import InjectorCore
import SceneKit
import SwiftUI

/// What the 3D preview shows: the model's geometry and its textures with the game's art.
struct BannerPreview: Equatable {
    let id = UUID()
    let model: CgfxModel
    let textures: [String: CGImage]
    /// Same key, same geometry: only the textures change, so the view keeps its camera and sway.
    var modelKey: String?
    /// Model-space box to frame instead of the whole model (the art on a flat model).
    var focus: (min: SIMD3<Float>, max: SIMD3<Float>)?

    static func == (a: BannerPreview, b: BannerPreview) -> Bool { a.id == b.id }
}

/// The banner model rotating gently, as the HOME Menu shows it.
struct BannerModelView: NSViewRepresentable {
    let preview: BannerPreview

    final class Coordinator {
        var shown: UUID?
        var modelKey: String?
        /// Materials by texture name, to swap textures in place.
        var materials: [String: [SCNMaterial]] = [:]
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.rendersContinuously = true
        view.scene = scene(context.coordinator)
        context.coordinator.shown = preview.id
        context.coordinator.modelKey = preview.modelKey
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        // Rebuild only for a new preview, not for every layout pass.
        guard context.coordinator.shown != preview.id else { return }
        if let key = preview.modelKey, key == context.coordinator.modelKey {
            // A new colour or picture on the same model: swap the textures only.
            for (name, materials) in context.coordinator.materials {
                guard let image = preview.textures[name] else { continue }
                for material in materials { apply(image, to: material) }
            }
        } else {
            view.scene = scene(context.coordinator)
        }
        context.coordinator.shown = preview.id
        context.coordinator.modelKey = preview.modelKey
    }

    private func scene(_ coordinator: Coordinator) -> SCNScene {
        coordinator.materials = [:]
        let scene = SCNScene()
        let root = SCNNode()
        for mesh in preview.model.meshes where mesh.visible && !mesh.indices.isEmpty {
            root.addChildNode(node(for: mesh, coordinator))
        }
        // Center the model (or the art on it) and frame it with the camera.
        var (minimum, maximum) = root.boundingBox
        if let focus = preview.focus {
            minimum = SCNVector3(focus.min.x, focus.min.y, focus.min.z)
            maximum = SCNVector3(focus.max.x, focus.max.y, focus.max.z)
        }
        let center = SCNVector3((minimum.x + maximum.x) / 2, (minimum.y + maximum.y) / 2, (minimum.z + maximum.z) / 2)
        let pivot = SCNNode()
        root.position = SCNVector3(-center.x, -center.y, -center.z)
        pivot.addChildNode(root)
        scene.rootNode.addChildNode(pivot)
        let width = maximum.x - minimum.x, height = maximum.y - minimum.y
        // The view is about 2:1; fill roughly three quarters of its height.
        let size = max(width / 2, height) * 1.25

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = Double(size) * 0.01
        camera.zFar = Double(size) * 20
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0, size * 2.0)
        scene.rootNode.addChildNode(cameraNode)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 700
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 500
        key.eulerAngles = SCNVector3(-0.4, 0.5, 0)
        scene.rootNode.addChildNode(key)

        // A slow sway like the HOME Menu.
        let sway = SCNAction.sequence([
            .rotateTo(x: 0.05, y: 0.35, z: 0, duration: 2.5, usesShortestUnitArc: true),
            .rotateTo(x: -0.05, y: -0.35, z: 0, duration: 2.5, usesShortestUnitArc: true),
        ])
        sway.timingMode = .easeInEaseOut
        pivot.runAction(.repeatForever(sway))
        return scene
    }

    /// Nintendo's VC models add a sphere-mapped glow (`COMMON_Env`) to the shell; the plate
    /// (`COMMON2`) has none. The 3DS does no lighting on these models.
    private static let environment = "COMMON_Env", plate = "COMMON2"

    private func apply(_ image: CGImage, to material: SCNMaterial) {
        if material.lightingModel == .constant {
            // Unlit like the 3DS: the texture as emission, its alpha for transparency.
            material.emission.contents = image
            material.transparent.contents = image
        } else {
            material.diffuse.contents = image
        }
    }

    private func node(for mesh: CgfxMesh, _ coordinator: Coordinator) -> SCNNode {
        var sources = [SCNGeometrySource(vertices: mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) })]
        if let normals = mesh.normals, normals.count == mesh.positions.count {
            sources.append(SCNGeometrySource(normals: normals.map { SCNVector3($0.x, $0.y, $0.z) }))
        }
        if let uvs = mesh.uvs, uvs.count == mesh.positions.count {
            sources.append(SCNGeometrySource(textureCoordinates: uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }))
        }
        if let colors = mesh.colors, colors.count == mesh.positions.count {
            let data = colors.withUnsafeBufferPointer { Data(buffer: $0) }
            sources.append(SCNGeometrySource(data: data, semantic: .color, vectorCount: colors.count,
                                             usesFloatComponents: true, componentsPerVector: 4,
                                             bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                             dataStride: MemoryLayout<SIMD4<Float>>.stride))
        }
        let element = SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: sources, elements: [element])
        let material = SCNMaterial()
        material.isDoubleSided = true
        material.lightingModel = .lambert
        if let name = mesh.textureName, let image = preview.textures[name], let environment = preview.textures[Self.environment] {
            // A VC model: unlit texture plus the additive glow, as the 3DS draws it.
            material.lightingModel = .constant
            material.diffuse.contents = NSColor.black
            for property in [material.emission, material.transparent] {
                property.wrapS = .repeat
                property.wrapT = .repeat
            }
            apply(image, to: material)
            material.transparencyMode = .aOne
            if name != Self.plate { material.reflective.contents = environment }
            coordinator.materials[name, default: []].append(material)
        } else if let name = mesh.textureName, let image = preview.textures[name] {
            material.diffuse.contents = image
            material.diffuse.wrapS = .repeat
            material.diffuse.wrapT = .repeat
            material.transparencyMode = .aOne
            coordinator.materials[name, default: []].append(material)
        } else {
            material.diffuse.contents = NSColor(white: 0.85, alpha: 1)
        }
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.name = mesh.name
        return node
    }
}
