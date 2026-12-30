import SwiftUI
import SceneKit
import AppKit
import PrismCore

/// Native Metal-backed SceneKit 3D Minecraft Skin & Cape Renderer (replaces deprecated OpenGL SkinOpenGLWindow).
public struct MinecraftSkin3DView: NSViewRepresentable {
    public let skinData: Data?
    public let capeData: Data?
    public let isSlim: Bool
    public let animateWalk: Bool

    public init(skinData: Data?, capeData: Data? = nil, isSlim: Bool = false, animateWalk: Bool = true) {
        self.skinData = skinData
        self.capeData = capeData
        self.isSlim = isSlim
        self.animateWalk = animateWalk
    }

    public func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        view.scene = Self.buildScene(skinData: skinData, capeData: capeData, isSlim: isSlim, animateWalk: animateWalk)
        return view
    }

    public func updateNSView(_ nsView: SCNView, context: Context) {
        nsView.scene = Self.buildScene(skinData: skinData, capeData: capeData, isSlim: isSlim, animateWalk: animateWalk)
    }

    public static func buildScene(skinData: Data?, capeData: Data?, isSlim: Bool, animateWalk: Bool) -> SCNScene {
        let scene = SCNScene()
        let root = SCNNode()
        scene.rootNode.addChildNode(root)

        let skinImage = skinData.flatMap(NSImage.init(data:)) ?? makeDefaultSteveSkin()
        let isLegacy64x32 = skinImage.size.height < skinImage.size.width

        func faceMaterial(x: Int, y: Int, w: Int, h: Int, in img: NSImage) -> SCNMaterial {
            let mat = SCNMaterial()
            if let cropped = cropPixels(from: img, x: x, y: y, w: w, h: h) {
                mat.diffuse.contents = cropped
            } else {
                mat.diffuse.contents = NSColor.systemGray
            }
            mat.diffuse.magnificationFilter = .nearest
            mat.diffuse.minificationFilter = .nearest
            mat.diffuse.mipFilter = .none
            mat.lightingModel = .lambert
            mat.isDoubleSided = false
            return mat
        }

        // SCNBox material order: front(+Z), right(+X), back(-Z), left(-X), top(+Y), bottom(-Y)
        func boxMaterials(baseX: Int, baseY: Int, w: Int, h: Int, d: Int, img: NSImage) -> [SCNMaterial] {
            [
                faceMaterial(x: baseX + d, y: baseY + d, w: w, h: h, in: img),             // Front
                faceMaterial(x: baseX + d + w, y: baseY + d, w: d, h: h, in: img),         // Right
                faceMaterial(x: baseX + d + w + d, y: baseY + d, w: w, h: h, in: img),     // Back
                faceMaterial(x: baseX, y: baseY + d, w: d, h: h, in: img),                 // Left
                faceMaterial(x: baseX + d, y: baseY, w: w, h: d, in: img),                 // Top
                faceMaterial(x: baseX + d + w, y: baseY, w: w, h: d, in: img)              // Bottom
            ]
        }

        let scale: CGFloat = 0.1
        let armW: Int = isSlim ? 3 : 4

        // Head (8x8x8)
        let headGeo = SCNBox(width: 8 * scale, height: 8 * scale, length: 8 * scale, chamferRadius: 0)
        headGeo.materials = boxMaterials(baseX: 0, baseY: 0, w: 8, h: 8, d: 8, img: skinImage)
        let headNode = SCNNode(geometry: headGeo)
        headNode.position = SCNVector3(0, 1.0, 0)
        root.addChildNode(headNode)

        // Hat 2nd layer (8.6x8.6x8.6)
        let hatGeo = SCNBox(width: 8.6 * scale, height: 8.6 * scale, length: 8.6 * scale, chamferRadius: 0)
        hatGeo.materials = boxMaterials(baseX: 32, baseY: 0, w: 8, h: 8, d: 8, img: skinImage)
        let hatNode = SCNNode(geometry: hatGeo)
        headNode.addChildNode(hatNode)

        // Torso (8x12x4)
        let bodyGeo = SCNBox(width: 8 * scale, height: 12 * scale, length: 4 * scale, chamferRadius: 0)
        bodyGeo.materials = boxMaterials(baseX: 16, baseY: 16, w: 8, h: 12, d: 4, img: skinImage)
        let bodyNode = SCNNode(geometry: bodyGeo)
        bodyNode.position = SCNVector3(0, 0.0, 0)
        root.addChildNode(bodyNode)

        // Right Arm
        let rightArmGeo = SCNBox(width: CGFloat(armW) * scale, height: 12 * scale, length: 4 * scale, chamferRadius: 0)
        rightArmGeo.materials = boxMaterials(baseX: 40, baseY: 16, w: armW, h: 12, d: 4, img: skinImage)
        let rightArmPivot = SCNNode()
        rightArmPivot.position = SCNVector3(-(4 + CGFloat(armW) / 2.0) * scale, 0.55, 0)
        let rightArmNode = SCNNode(geometry: rightArmGeo)
        rightArmNode.position = SCNVector3(0, -0.55, 0)
        rightArmPivot.addChildNode(rightArmNode)
        root.addChildNode(rightArmPivot)

        // Left Arm
        let leftArmGeo = SCNBox(width: CGFloat(armW) * scale, height: 12 * scale, length: 4 * scale, chamferRadius: 0)
        leftArmGeo.materials = boxMaterials(baseX: isLegacy64x32 ? 40 : 32, baseY: isLegacy64x32 ? 16 : 48, w: armW, h: 12, d: 4, img: skinImage)
        let leftArmPivot = SCNNode()
        leftArmPivot.position = SCNVector3((4 + CGFloat(armW) / 2.0) * scale, 0.55, 0)
        let leftArmNode = SCNNode(geometry: leftArmGeo)
        leftArmNode.position = SCNVector3(0, -0.55, 0)
        leftArmPivot.addChildNode(leftArmNode)
        root.addChildNode(leftArmPivot)

        // Right Leg (4x12x4)
        let rightLegGeo = SCNBox(width: 4 * scale, height: 12 * scale, length: 4 * scale, chamferRadius: 0)
        rightLegGeo.materials = boxMaterials(baseX: 0, baseY: 16, w: 4, h: 12, d: 4, img: skinImage)
        let rightLegPivot = SCNNode()
        rightLegPivot.position = SCNVector3(-2 * scale, -0.6, 0)
        let rightLegNode = SCNNode(geometry: rightLegGeo)
        rightLegNode.position = SCNVector3(0, -0.6, 0)
        rightLegPivot.addChildNode(rightLegNode)
        root.addChildNode(rightLegPivot)

        // Left Leg (4x12x4)
        let leftLegGeo = SCNBox(width: 4 * scale, height: 12 * scale, length: 4 * scale, chamferRadius: 0)
        leftLegGeo.materials = boxMaterials(baseX: isLegacy64x32 ? 0 : 16, baseY: isLegacy64x32 ? 16 : 48, w: 4, h: 12, d: 4, img: skinImage)
        let leftLegPivot = SCNNode()
        leftLegPivot.position = SCNVector3(2 * scale, -0.6, 0)
        let leftLegNode = SCNNode(geometry: leftLegGeo)
        leftLegNode.position = SCNVector3(0, -0.6, 0)
        leftLegPivot.addChildNode(leftLegNode)
        root.addChildNode(leftLegPivot)

        // Optional Cape (10x16x1):
        // Outer emblem is at (1, 1, 10x16) and must face -Z (away from player's back);
        // Inner lining is at (12, 1, 10x16) and faces +Z (toward torso).
        if let capeData, let capeImage = NSImage(data: capeData) {
            let capeGeo = SCNBox(width: 10 * scale, height: 16 * scale, length: 1 * scale, chamferRadius: 0)
            capeGeo.materials = [
                faceMaterial(x: 12, y: 1, w: 10, h: 16, in: capeImage), // +Z inner lining (faces torso)
                faceMaterial(x: 0, y: 1, w: 1, h: 16, in: capeImage),   // +X edge
                faceMaterial(x: 1, y: 1, w: 10, h: 16, in: capeImage),  // -Z outer visible cape front
                faceMaterial(x: 11, y: 1, w: 1, h: 16, in: capeImage),  // -X edge
                faceMaterial(x: 1, y: 0, w: 10, h: 1, in: capeImage),   // +Y top
                faceMaterial(x: 11, y: 0, w: 10, h: 1, in: capeImage)   // -Y bottom
            ]
            let capePivot = SCNNode()
            capePivot.position = SCNVector3(0, 0.58, -0.24)
            // Positive X rotation tilts the hanging cape (-Y) backward toward -Z, away from the body
            capePivot.eulerAngles = SCNVector3(0.16, 0, 0)
            let capeNode = SCNNode(geometry: capeGeo)
            capeNode.position = SCNVector3(0, -0.8, 0)
            capePivot.addChildNode(capeNode)
            root.addChildNode(capePivot)
        }

        // Camera framed cleanly so the entire character stands well above the bottom Liquid Glass pill
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 35
        cameraNode.position = SCNVector3(1.15, 0.25, 5.2)
        cameraNode.look(at: SCNVector3(0, -0.25, 0))
        scene.rootNode.addChildNode(cameraNode)

        if animateWalk {
            let swingA = SCNAction.rotateTo(x: 0.35, y: 0, z: 0, duration: 0.65)
            swingA.timingMode = .easeInEaseOut
            let swingB = SCNAction.rotateTo(x: -0.35, y: 0, z: 0, duration: 0.65)
            swingB.timingMode = .easeInEaseOut
            let cycleForward = SCNAction.repeatForever(.sequence([swingA, swingB]))
            let cycleReverse = SCNAction.repeatForever(.sequence([swingB, swingA]))

            rightArmPivot.runAction(cycleForward)
            leftLegPivot.runAction(cycleForward)
            leftArmPivot.runAction(cycleReverse)
            rightLegPivot.runAction(cycleReverse)
            root.runAction(.repeatForever(.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 16)))
        }

        return scene
    }

    private static func cropPixels(from image: NSImage, x: Int, y: Int, w: Int, h: Int) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scaleX = max(1, cg.width / 64)
        let scaleY = max(1, cg.height / (cg.height >= cg.width ? 64 : 32))
        let rect = CGRect(x: x * scaleX, y: y * scaleY, width: w * scaleX, height: h * scaleY)
        guard rect.maxX <= CGFloat(cg.width), rect.maxY <= CGFloat(cg.height),
              let cropped = cg.cropping(to: rect) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: w * scaleX, height: h * scaleY))
    }

    private static func makeDefaultSteveSkin() -> NSImage {
        let size = NSSize(width: 64, height: 64)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor(red: 0.2, green: 0.65, blue: 0.68, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        // Head skin tone (top-left in flipped coord -> y = 64 - 16)
        NSColor(red: 0.78, green: 0.58, blue: 0.45, alpha: 1).setFill()
        NSRect(x: 0, y: 48, width: 32, height: 16).fill()
        // Hair
        NSColor(red: 0.24, green: 0.16, blue: 0.1, alpha: 1).setFill()
        NSRect(x: 0, y: 56, width: 32, height: 8).fill()
        // Pants
        NSColor(red: 0.25, green: 0.26, blue: 0.58, alpha: 1).setFill()
        NSRect(x: 0, y: 32, width: 16, height: 16).fill()
        NSRect(x: 16, y: 0, width: 16, height: 16).fill()
        img.unlockFocus()
        return img
    }
}
