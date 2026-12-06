import SwiftUI
import SceneKit
import GLTFKit2

@MainActor public struct Preview3DCanvasView: View {
    public let preview: Preview3DMetadata
    public let editState: PreviewEditState
    public let isFixtureMode: Bool
    public let onResolvedFileURL: ((URL) -> Void)?

    @State private var cachedFileURL: URL?
    @State private var loadedFromCache = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var preferFullMesh = false

    public init(
        preview: Preview3DMetadata,
        editState: PreviewEditState,
        isFixtureMode: Bool = false,
        onResolvedFileURL: ((URL) -> Void)? = nil
    ) {
        self.preview = preview
        self.editState = editState
        self.isFixtureMode = isFixtureMode
        self.onResolvedFileURL = onResolvedFileURL
    }

    private var effectivePreview: Preview3DMetadata {
        if preferFullMesh, let fb = preview.fallbackGlb {
            return Preview3DMetadata(
                id: preview.id,
                revision: preview.revision,
                sha256: fb.sha256,
                size: fb.size,
                triangles: fb.triangles,
                format: "glb",
                editState: preview.editState
            )
        }
        return preview
    }

    private var useOctaImpostor: Bool {
        !isFixtureMode && effectivePreview.format == "octa_atlas_v1"
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if useOctaImpostor, let fileURL = cachedFileURL {
                    OctahedralImpostorView(
                        fileURL: fileURL,
                        previewKey: effectivePreview.sha256,
                        editState: editState
                    )
                } else {
                    Preview3DSceneKitView(
                        fileURL: useOctaImpostor ? nil : cachedFileURL,
                        previewKey: isFixtureMode ? "fixture:\(effectivePreview.sha256)" : effectivePreview.sha256,
                        editState: editState,
                        isFixtureMode: isFixtureMode
                    )
                }
            }
            .studioBackdrop()
            .clipShape(RoundedRectangle(cornerRadius: GenieTokens.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: GenieTokens.Radius.lg, style: .continuous)
                    .stroke(GenieTokens.Colors.borderSubtle, lineWidth: 1)
            )
            .accessibilityIdentifier("preview-3d-canvas")

            HStack(spacing: 8) {
                Label(
                    useOctaImpostor
                        ? "Light-Field · \(preview.gridSize ?? 8)×\(preview.gridSize ?? 8)"
                        : "\(effectivePreview.triangles.formatted()) tris",
                    systemImage: useOctaImpostor ? "sparkles.rectangle.stack" : "cube.transparent"
                )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .smokedGlass(cornerRadius: GenieTokens.Radius.pill)

                if preview.fallbackGlb != nil && !isFixtureMode {
                    Button {
                        preferFullMesh.toggle()
                    } label: {
                        Text(preferFullMesh ? "Light-Field" : "Full 3D")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(GenieTokens.Colors.blueLight)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .smokedGlass(cornerRadius: GenieTokens.Radius.pill)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("preview-mode-toggle")
                }

                if loadedFromCache || isFixtureMode {
                    Text(isFixtureMode ? "Studio Preview" : "Cached")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(GenieTokens.Colors.statusOnline)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .smokedGlass(cornerRadius: GenieTokens.Radius.pill)
                }

                Spacer()

                Text(ByteCountFormatter.string(fromByteCount: Int64(effectivePreview.size), countStyle: .file))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(GenieTokens.Colors.textMuted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .smokedGlass(cornerRadius: GenieTokens.Radius.pill)
            }
            .padding(10)

            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(GenieTokens.Colors.blueLight)
                    Text("Loading compressed 3D preview…")
                        .font(.caption)
                        .foregroundStyle(GenieTokens.Colors.textSecondary)
                }
                .padding(16)
                .popupGlassSurface()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title3)
                        .foregroundStyle(GenieTokens.Colors.statusConnecting)
                    Text(errorMessage)
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(GenieTokens.Colors.textSecondary)
                    Button("Retry") {
                        Task { await loadPreview() }
                    }
                    .buttonStyle(.borderedProminent)
                    .minTouchTarget()
                }
                .padding(16)
                .popupGlassSurface()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minHeight: 280, idealHeight: 340, maxHeight: 420)
        .task(id: "\(effectivePreview.sha256)-\(isFixtureMode)") {
            await loadPreview()
        }
        .onChange(of: editState.wireframe) { _, wireframe in
            if wireframe && preview.fallbackGlb != nil && !preferFullMesh {
                preferFullMesh = true
            }
        }
    }

    private func loadPreview() async {
        if isFixtureMode {
            cachedFileURL = nil
            loadedFromCache = true
            errorMessage = nil
            isLoading = false
            return
        }
        let target = effectivePreview
        isLoading = true
        errorMessage = nil
        do {
            let resolved = try await Preview3DCache.shared.resolvePreview(metadata: target) { meta in
                try await RemotePairingClient.fetchPreview3D(meta)
            }
            cachedFileURL = resolved.url
            loadedFromCache = resolved.fromCache
            isLoading = false
            onResolvedFileURL?(resolved.url)
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }
}

private struct Preview3DSceneKitView: UIViewRepresentable {
    let fileURL: URL?
    let previewKey: String
    let editState: PreviewEditState
    let isFixtureMode: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        view.antialiasingMode = .none
        view.autoenablesDefaultLighting = false

        let scene = SCNScene()
        view.scene = scene
        context.coordinator.setupBaseRig(in: scene)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        guard let scene = uiView.scene else { return }
        if context.coordinator.loadedKey != previewKey || (fileURL != nil && context.coordinator.loadedURL != fileURL) {
            if isFixtureMode {
                context.coordinator.loadFixtureModel(key: previewKey, in: scene)
            } else if let fileURL {
                context.coordinator.loadGLB(from: fileURL, key: previewKey, in: scene)
            }
        }
        if context.coordinator.lastAppliedEditState != editState {
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            context.coordinator.apply(editState: editState)
            SCNTransaction.commit()
        }
    }

    static func dismantleUIView(_ uiView: SCNView, coordinator: Coordinator) {
        coordinator.teardown()
        uiView.scene = nil
    }

    final class Coordinator {
        var loadedKey: String?
        var loadedURL: URL?
        var lastAppliedEditState: PreviewEditState?

        private let spinNode = SCNNode()
        private let modelContainerNode = SCNNode()
        private let modelContentNode = SCNNode()
        private let gridNode = SCNNode()

        private let ambientLight = SCNLight()
        private let keyLight = SCNLight()
        private let rimVioletLight = SCNLight()
        private let floorBlueLight = SCNLight()

        private var materialSnapshots: [ObjectIdentifier: OriginalMaterialState] = [:]
        private var currentSpin = false
        private var latestEditState: PreviewEditState = .defaultState

        private struct OriginalMaterialState {
            let diffuseContents: Any?
            let roughnessContents: Any?
            let metalnessContents: Any?
            let normalContents: Any?
            let emissionContents: Any?
            let ambientOcclusionContents: Any?
            let lightingModel: SCNMaterial.LightingModel
            let shaderModifiers: [SCNShaderModifierEntryPoint: String]?
            let fillMode: SCNFillMode
            let isDoubleSided: Bool
        }

        func setupBaseRig(in scene: SCNScene) {
            spinNode.addChildNode(modelContainerNode)
            modelContainerNode.addChildNode(modelContentNode)
            scene.rootNode.addChildNode(spinNode)
            scene.rootNode.addChildNode(gridNode)

            let cameraNode = SCNNode()
            let camera = SCNCamera()
            camera.fieldOfView = 45
            camera.automaticallyAdjustsZRange = true
            cameraNode.camera = camera
            cameraNode.position = SCNVector3(0, 0.75, 3.1)
            cameraNode.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(cameraNode)

            ambientLight.type = .ambient
            ambientLight.color = UIColor.white
            ambientLight.intensity = 280
            let ambientNode = SCNNode()
            ambientNode.light = ambientLight
            scene.rootNode.addChildNode(ambientNode)

            keyLight.type = .directional
            keyLight.color = UIColor(hex: 0xF8FAFC)
            keyLight.intensity = 950
            keyLight.castsShadow = false
            let keyNode = SCNNode()
            keyNode.light = keyLight
            keyNode.position = SCNVector3(3, 5, 4)
            keyNode.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(keyNode)

            rimVioletLight.type = .directional
            rimVioletLight.color = UIColor(hex: GenieTokens.Colors.bgBaseHex == 0 ? 0xA78BFA : 0xA78BFA)
            rimVioletLight.intensity = 520
            let rimNode = SCNNode()
            rimNode.light = rimVioletLight
            rimNode.position = SCNVector3(-4, 2.5, -3.5)
            rimNode.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(rimNode)

            floorBlueLight.type = .omni
            floorBlueLight.color = UIColor(hex: 0x3B82F6)
            floorBlueLight.intensity = 320
            let floorLightNode = SCNNode()
            floorLightNode.light = floorBlueLight
            floorLightNode.position = SCNVector3(0, -1.6, 1.8)
            scene.rootNode.addChildNode(floorLightNode)

            rebuildFloorGrid(atY: -1.0)
        }

        func loadFixtureModel(key: String, in scene: SCNScene) {
            loadedKey = key
            loadedURL = nil
            clearLoadedContent()

            let torus = SCNTorus(ringRadius: 0.62, pipeRadius: 0.22)
            let material = SCNMaterial()
            material.lightingModel = .physicallyBased
            material.diffuse.contents = UIColor(hex: 0x60A5FA)
            material.roughness.contents = NSNumber(value: 0.35)
            material.metalness.contents = NSNumber(value: 0.45)
            torus.materials = [material]

            let node = SCNNode(geometry: torus)
            modelContentNode.addChildNode(node)
            finalizeLoadedGeometry()
        }

        func loadGLB(from fileURL: URL, key: String, in scene: SCNScene) {
            loadedKey = key
            loadedURL = fileURL

            GLTFAsset.load(with: fileURL, options: [:]) { [weak self] _, status, maybeAsset, _, _ in
                guard status == .complete, let asset = maybeAsset else { return }
                let source = GLTFSCNSceneSource(asset: asset)
                DispatchQueue.main.async {
                    guard let self, self.loadedURL == fileURL else { return }
                    self.clearLoadedContent()
                    if let loadedScene = source.defaultScene {
                        for child in loadedScene.rootNode.childNodes {
                            self.modelContentNode.addChildNode(child)
                        }
                    }
                    self.finalizeLoadedGeometry()
                }
            }
        }

        func teardown() {
            spinNode.removeAllActions()
            clearLoadedContent()
            loadedKey = nil
            loadedURL = nil
            lastAppliedEditState = nil
        }

        private func clearLoadedContent() {
            materialSnapshots.removeAll()
            for child in modelContentNode.childNodes {
                child.removeFromParentNode()
            }
            modelContentNode.position = SCNVector3Zero
            modelContentNode.scale = SCNVector3(1, 1, 1)
        }

        private func finalizeLoadedGeometry() {
            let (minBound, maxBound) = modelContentNode.boundingBox
            let dx = max(maxBound.x - minBound.x, 1e-4)
            let dy = max(maxBound.y - minBound.y, 1e-4)
            let dz = max(maxBound.z - minBound.z, 1e-4)
            let maxDim = max(dx, max(dy, dz))
            let scale = 2.0 / maxDim

            let cx = (minBound.x + maxBound.x) * 0.5
            let cy = (minBound.y + maxBound.y) * 0.5
            let cz = (minBound.z + maxBound.z) * 0.5

            modelContentNode.scale = SCNVector3(scale, scale, scale)
            modelContentNode.position = SCNVector3(-cx * scale, -cy * scale, -cz * scale)

            let floorY = -(dy * scale) * 0.5
            rebuildFloorGrid(atY: floorY - 0.002)
            snapshotMaterials(in: modelContentNode)
            apply(editState: latestEditState)
        }

        private func snapshotMaterials(in node: SCNNode) {
            if let materials = node.geometry?.materials {
                for material in materials {
                    let key = ObjectIdentifier(material)
                    if materialSnapshots[key] == nil {
                        materialSnapshots[key] = OriginalMaterialState(
                            diffuseContents: material.diffuse.contents,
                            roughnessContents: material.roughness.contents,
                            metalnessContents: material.metalness.contents,
                            normalContents: material.normal.contents,
                            emissionContents: material.emission.contents,
                            ambientOcclusionContents: material.ambientOcclusion.contents,
                            lightingModel: material.lightingModel,
                            shaderModifiers: material.shaderModifiers,
                            fillMode: material.fillMode,
                            isDoubleSided: material.isDoubleSided
                        )
                    }
                }
            }
            for child in node.childNodes {
                snapshotMaterials(in: child)
            }
        }

        func apply(editState: PreviewEditState) {
            latestEditState = editState
            lastAppliedEditState = editState
            let toRad: (Double) -> Float = { Float($0 * .pi / 180.0) }
            modelContainerNode.eulerAngles = SCNVector3(
                toRad(editState.pitchDeg),
                toRad(editState.yawDeg),
                toRad(editState.rollDeg)
            )

            if editState.spin != currentSpin {
                currentSpin = editState.spin
                spinNode.removeAction(forKey: "turntable_spin")
                if editState.spin {
                    let action = SCNAction.repeatForever(
                        SCNAction.rotateBy(x: 0, y: .pi * 2.0, z: 0, duration: 10.0)
                    )
                    spinNode.runAction(action, forKey: "turntable_spin")
                }
            }

            switch editState.lighting {
            case .studio:
                ambientLight.intensity = 280
                keyLight.intensity = 950
                rimVioletLight.intensity = 520
                floorBlueLight.intensity = 320
            case .soft:
                ambientLight.intensity = 560
                keyLight.intensity = 680
                rimVioletLight.intensity = 320
                floorBlueLight.intensity = 240
            case .dramatic:
                ambientLight.intensity = 120
                keyLight.intensity = 1250
                rimVioletLight.intensity = 820
                floorBlueLight.intensity = 420
            }

            applyMaterials(in: modelContentNode, editState: editState)
        }

        private func applyMaterials(in node: SCNNode, editState: PreviewEditState) {
            if let materials = node.geometry?.materials {
                let customTint = editState.tintHex.flatMap { UIColor(hexString: $0) }
                for material in materials {
                    let snapshot = materialSnapshots[ObjectIdentifier(material)]
                    material.fillMode = editState.wireframe ? .lines : .fill

                    switch editState.materialPreset {
                    case .original:
                        if editState.textures, let snapshot {
                            material.lightingModel = snapshot.lightingModel
                            material.diffuse.contents = customTint ?? snapshot.diffuseContents
                            material.roughness.contents = snapshot.roughnessContents
                            material.metalness.contents = snapshot.metalnessContents
                            material.normal.contents = snapshot.normalContents
                            material.emission.contents = snapshot.emissionContents
                            material.ambientOcclusion.contents = snapshot.ambientOcclusionContents
                            material.shaderModifiers = snapshot.shaderModifiers
                            material.isDoubleSided = snapshot.isDoubleSided
                        } else {
                            material.lightingModel = .physicallyBased
                            material.diffuse.contents = customTint ?? UIColor(hex: 0x9CA3AF)
                            material.roughness.contents = NSNumber(value: 0.65)
                            material.metalness.contents = NSNumber(value: 0.05)
                            material.normal.contents = nil
                            material.emission.contents = UIColor.black
                            material.ambientOcclusion.contents = nil
                            material.shaderModifiers = nil
                            if let snapshot {
                                material.isDoubleSided = snapshot.isDoubleSided
                            }
                        }
                    case .clay:
                        material.lightingModel = .physicallyBased
                        material.diffuse.contents = customTint ?? UIColor(hex: 0x9CA3AF)
                        material.roughness.contents = NSNumber(value: 0.72)
                        material.metalness.contents = NSNumber(value: 0.04)
                        material.normal.contents = nil
                        material.emission.contents = UIColor.black
                        material.ambientOcclusion.contents = nil
                        material.shaderModifiers = nil
                    case .matte:
                        material.lightingModel = .physicallyBased
                        material.diffuse.contents = (editState.textures ? snapshot?.diffuseContents : nil) ?? customTint ?? UIColor(hex: 0xCBD5E1)
                        material.roughness.contents = NSNumber(value: 0.88)
                        material.metalness.contents = NSNumber(value: 0.02)
                        material.normal.contents = editState.textures ? snapshot?.normalContents : nil
                        material.emission.contents = editState.textures ? snapshot?.emissionContents : UIColor.black
                        material.ambientOcclusion.contents = editState.textures ? snapshot?.ambientOcclusionContents : nil
                        material.shaderModifiers = editState.textures ? snapshot?.shaderModifiers : nil
                        if let snapshot {
                            material.isDoubleSided = snapshot.isDoubleSided
                        }
                    case .gloss:
                        material.lightingModel = .physicallyBased
                        material.diffuse.contents = (editState.textures ? snapshot?.diffuseContents : nil) ?? customTint ?? UIColor(hex: 0xE2E8F0)
                        material.roughness.contents = NSNumber(value: 0.14)
                        material.metalness.contents = NSNumber(value: 0.25)
                        material.normal.contents = editState.textures ? snapshot?.normalContents : nil
                        material.emission.contents = editState.textures ? snapshot?.emissionContents : UIColor.black
                        material.ambientOcclusion.contents = editState.textures ? snapshot?.ambientOcclusionContents : nil
                        material.shaderModifiers = editState.textures ? snapshot?.shaderModifiers : nil
                        if let snapshot {
                            material.isDoubleSided = snapshot.isDoubleSided
                        }
                    }
                }
            }
            for child in node.childNodes {
                applyMaterials(in: child, editState: editState)
            }
        }

        private func rebuildFloorGrid(atY y: Float) {
            for child in gridNode.childNodes {
                child.removeFromParentNode()
            }

            let extent: Float = 6.0
            let cellStep: Float = 0.3
            let sectionStep: Float = 1.5

            var minorVertices: [SCNVector3] = []
            var minorIndices: [Int32] = []
            var majorVertices: [SCNVector3] = []
            var majorIndices: [Int32] = []

            let steps = Int(round((extent * 2.0) / cellStep))
            for idx in 0...steps {
                let offset = -extent + Float(idx) * cellStep
                let isMajor = abs(offset.truncatingRemainder(dividingBy: sectionStep)) < 0.02
                    || abs(abs(offset.truncatingRemainder(dividingBy: sectionStep)) - sectionStep) < 0.02

                if isMajor {
                    let base = Int32(majorVertices.count)
                    majorVertices.append(SCNVector3(-extent, y, offset))
                    majorVertices.append(SCNVector3(extent, y, offset))
                    majorVertices.append(SCNVector3(offset, y, -extent))
                    majorVertices.append(SCNVector3(offset, y, extent))
                    majorIndices.append(contentsOf: [base, base + 1, base + 2, base + 3])
                } else {
                    let base = Int32(minorVertices.count)
                    minorVertices.append(SCNVector3(-extent, y, offset))
                    minorVertices.append(SCNVector3(extent, y, offset))
                    minorVertices.append(SCNVector3(offset, y, -extent))
                    minorVertices.append(SCNVector3(offset, y, extent))
                    minorIndices.append(contentsOf: [base, base + 1, base + 2, base + 3])
                }
            }

            if !minorVertices.isEmpty {
                gridNode.addChildNode(makeLineNode(vertices: minorVertices, indices: minorIndices, color: UIColor(hex: GenieTokens.Viewport.gridCellHex, alpha: 0.72)))
            }
            if !majorVertices.isEmpty {
                gridNode.addChildNode(makeLineNode(vertices: majorVertices, indices: majorIndices, color: UIColor(hex: GenieTokens.Viewport.gridSectionHex, alpha: 0.50)))
            }
        }

        private func makeLineNode(vertices: [SCNVector3], indices: [Int32], color: UIColor) -> SCNNode {
            let source = SCNGeometrySource(vertices: vertices)
            let element = SCNGeometryElement(indices: indices, primitiveType: .line)
            let geometry = SCNGeometry(sources: [source], elements: [element])
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = color
            geometry.materials = [mat]
            return SCNNode(geometry: geometry)
        }
    }
}
