import AppKit
import InjectorCore
import SceneKit
import SwiftUI

/// What the 3D preview shows: the model's geometry and its textures with the game's art.
struct BannerPreview: Equatable {
    let id = UUID()
    let model: CgfxModel
    let textures: [String: CGImage]
    /// Model-space box to frame instead of the whole model (the art on a flat model).
    var focus: (min: SIMD3<Float>, max: SIMD3<Float>)?

    static func == (a: BannerPreview, b: BannerPreview) -> Bool { a.id == b.id }
}

/// The banner model rotating gently, as the HOME Menu shows it.
struct BannerModelView: NSViewRepresentable {
    let preview: BannerPreview

    final class Coordinator {
        var shown: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.rendersContinuously = true
        view.scene = scene()
        context.coordinator.shown = preview.id
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        // Rebuild only for a new preview, not for every layout pass.
        guard context.coordinator.shown != preview.id else { return }
        view.scene = scene()
        context.coordinator.shown = preview.id
    }

    private func scene() -> SCNScene {
        let scene = SCNScene()
        let root = SCNNode()
        for mesh in preview.model.meshes where mesh.visible && !mesh.indices.isEmpty {
            root.addChildNode(node(for: mesh))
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

    private func node(for mesh: CgfxMesh) -> SCNNode {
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
        if let name = mesh.textureName, let image = preview.textures[name] {
            material.diffuse.contents = image
            material.diffuse.wrapS = .repeat
            material.diffuse.wrapT = .repeat
            material.transparencyMode = .aOne
        } else {
            material.diffuse.contents = NSColor(white: 0.85, alpha: 1)
        }
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.name = mesh.name
        return node
    }
}
