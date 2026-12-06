import Foundation
import Metal
import MetalKit
import simd
import SwiftUI
import UIKit

public struct GOCTContainer {
    public struct Header: Codable {
        public let gridSize: Int
        public let cellPx: Int
        public let normalCellPx: Int?
        public let mapping: String
        public let albedoOffset: Int
        public let albedoBytes: Int
        public let hasNormals: Bool
        public let normalOffset: Int
        public let normalBytes: Int
        public let origTriangles: Int
    }

    public let header: Header
    public let albedoData: Data
    public let normalData: Data?

    public static func parse(_ data: Data) throws -> GOCTContainer {
        guard data.count >= 10,
              data.prefix(4) == Data("GOCT".utf8) else {
            throw NSError(domain: "GenieGOCT", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid GOCT header."])
        }
        let version = UInt16(data[4]) | (UInt16(data[5]) << 8)
        guard version == 1 else {
            throw NSError(domain: "GenieGOCT", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unsupported GOCT version \(version)."])
        }
        let headerLen = Int(UInt32(data[6]) | (UInt32(data[7]) << 8) | (UInt32(data[8]) << 16) | (UInt32(data[9]) << 24))
        guard headerLen > 0, 10 + headerLen <= data.count else {
            throw NSError(domain: "GenieGOCT", code: 3, userInfo: [NSLocalizedDescriptionKey: "Corrupt GOCT header length."])
        }
        let headerJSON = data.subdata(in: 10..<(10 + headerLen))
        let header = try JSONDecoder().decode(Header.self, from: headerJSON)
        let payloadStart = 10 + headerLen
        let aStart = payloadStart + header.albedoOffset
        let aEnd = aStart + header.albedoBytes
        guard aStart >= payloadStart, aEnd <= data.count else {
            throw NSError(domain: "GenieGOCT", code: 4, userInfo: [NSLocalizedDescriptionKey: "GOCT albedo slice out of bounds."])
        }
        let albedoData = data.subdata(in: aStart..<aEnd)
        var normalData: Data? = nil
        if header.hasNormals && header.normalBytes > 0 {
            let nStart = payloadStart + header.normalOffset
            let nEnd = nStart + header.normalBytes
            if nStart >= payloadStart && nEnd <= data.count {
                normalData = data.subdata(in: nStart..<nEnd)
            }
        }
        return GOCTContainer(header: header, albedoData: albedoData, normalData: normalData)
    }

    public static func octDecode(u: Double, v: Double) -> SIMD3<Float> {
        var uu = u
        var vv = v
        let y = 1.0 - abs(uu) - abs(vv)
        if y < 0.0 {
            let uWrap = (1.0 - abs(vv)) * (uu >= 0 ? 1.0 : -1.0)
            let vWrap = (1.0 - abs(uu)) * (vv >= 0 ? 1.0 : -1.0)
            uu = uWrap
            vv = vWrap
        }
        let vec = SIMD3<Float>(Float(uu), Float(y), Float(vv))
        return simd_normalize(vec)
    }

    public static func octEncode(_ dir: SIMD3<Float>) -> SIMD2<Float> {
        let d = simd_normalize(dir)
        let denom = abs(d.x) + abs(d.y) + abs(d.z)
        guard denom > 1e-6 else { return SIMD2<Float>(0, 0) }
        var u = d.x / denom
        var v = d.z / denom
        if d.y < 0 {
            let uWrap = (1.0 - abs(v)) * (u >= 0 ? 1.0 : -1.0)
            let vWrap = (1.0 - abs(u)) * (v >= 0 ? 1.0 : -1.0)
            u = uWrap
            v = vWrap
        }
        return SIMD2<Float>(min(1, max(-1, u)), min(1, max(-1, v)))
    }
}

private struct ImpostorUniforms {
    var viewDirZoom: SIMD4<Float>
    var gridFlags: SIMD4<Float>
    var lightingAspect: SIMD4<Float>
    var tintColor: SIMD4<Float>
}

@MainActor
public struct OctahedralImpostorView: View {
    public let fileURL: URL
    public let previewKey: String
    public let editState: PreviewEditState

    @State private var yaw: Double = 0.45
    @State private var pitch: Double = 0.28
    @State private var zoom: Double = 1.0
    @State private var container: GOCTContainer?
    @State private var albedoUIImage: UIImage?
    @State private var loadError: String?

    public init(fileURL: URL, previewKey: String, editState: PreviewEditState) {
        self.fileURL = fileURL
        self.previewKey = previewKey
        self.editState = editState
    }

    public var body: some View {
        ZStack {
            if let container {
                if MTLCreateSystemDefaultDevice() != nil {
                    MetalImpostorRepresentable(
                        container: container,
                        previewKey: previewKey,
                        yaw: $yaw,
                        pitch: $pitch,
                        zoom: $zoom,
                        editState: editState
                    )
                } else if let albedoUIImage {
                    SoftwareImpostorFallbackView(
                        image: albedoUIImage,
                        gridSize: container.header.gridSize,
                        yaw: yaw,
                        pitch: pitch,
                        zoom: zoom,
                        editState: editState
                    )
                }
            } else if let loadError {
                Text(loadError)
                    .font(.caption)
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
            } else {
                ProgressView()
                    .tint(GenieTokens.Colors.blueLight)
            }
        }
        .task(id: "\(previewKey)-\(fileURL.path)") {
            await loadContainer()
        }
    }

    private func loadContainer() async {
        do {
            let data = try Data(contentsOf: fileURL)
            let parsed = try GOCTContainer.parse(data)
            self.albedoUIImage = UIImage(data: parsed.albedoData)
            self.container = parsed
            self.loadError = nil
        } catch {
            self.loadError = error.localizedDescription
        }
    }
}

private struct SoftwareImpostorFallbackView: View {
    let image: UIImage
    let gridSize: Int
    let yaw: Double
    let pitch: Double
    let zoom: Double
    let editState: PreviewEditState

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                guard let cg = image.cgImage else { return }
                let totalYaw = yaw + editState.yawDeg * .pi / 180.0
                let totalPitch = min(1.45, max(-1.45, pitch + editState.pitchDeg * .pi / 180.0))
                let dir = SIMD3<Float>(
                    Float(cos(totalPitch) * sin(totalYaw)),
                    Float(sin(totalPitch)),
                    Float(cos(totalPitch) * cos(totalYaw))
                )
                let oct = GOCTContainer.octEncode(dir)
                let maxIdx = Double(max(1, gridSize - 1))
                let col = Int(round((Double(oct.x) * 0.5 + 0.5) * maxIdx))
                let row = Int(round((Double(oct.y) * 0.5 + 0.5) * maxIdx))
                let cellW = CGFloat(cg.width) / CGFloat(gridSize)
                let cellH = CGFloat(cg.height) / CGFloat(gridSize)
                let cropRect = CGRect(
                    x: CGFloat(col) * cellW,
                    y: CGFloat(gridSize - 1 - row) * cellH,
                    width: cellW,
                    height: cellH
                )
                guard let cropped = cg.cropping(to: cropRect) else { return }
                let side = min(size.width, size.height) * CGFloat(zoom)
                let dest = CGRect(
                    x: (size.width - side) * 0.5,
                    y: (size.height - side) * 0.5,
                    width: side,
                    height: side
                )
                context.draw(Image(decorative: cropped, scale: 1.0), in: dest)
            }
        }
    }
}

private struct MetalImpostorRepresentable: UIViewRepresentable {
    let container: GOCTContainer
    let previewKey: String
    @Binding var yaw: Double
    @Binding var pitch: Double
    @Binding var zoom: Double
    let editState: PreviewEditState

    func makeCoordinator() -> Coordinator {
        Coordinator(yaw: $yaw, pitch: $pitch, zoom: $zoom)
    }

    func makeUIView(context: Context) -> MTKView {
        let mtk = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        mtk.isOpaque = false
        mtk.backgroundColor = .clear
        mtk.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtk.colorPixelFormat = .bgra8Unorm
        mtk.isPaused = true
        mtk.enableSetNeedsDisplay = true
        mtk.preferredFramesPerSecond = 120
        mtk.delegate = context.coordinator
        context.coordinator.setupMetal(view: mtk)

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        mtk.addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        mtk.addGestureRecognizer(pinch)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        mtk.addGestureRecognizer(doubleTap)

        return mtk
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.mtkView = uiView
        context.coordinator.update(container: container, key: previewKey, editState: editState)
        uiView.setNeedsDisplay()
    }

    static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        coordinator.teardown()
        uiView.delegate = nil
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        @Binding var yaw: Double
        @Binding var pitch: Double
        @Binding var zoom: Double

        weak var mtkView: MTKView?
        private var device: MTLDevice?
        private var commandQueue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var albedoTex: MTLTexture?
        private var normalTex: MTLTexture?
        private var loadedKey: String = ""
        private var gridSize: Float = 8.0
        private var editState: PreviewEditState = .defaultState

        private var velocityYaw: Double = 0
        private var velocityPitch: Double = 0
        private var displayLink: CADisplayLink?
        private var lastFrameTime: CFTimeInterval = 0

        init(yaw: Binding<Double>, pitch: Binding<Double>, zoom: Binding<Double>) {
            _yaw = yaw
            _pitch = pitch
            _zoom = zoom
        }

        func setupMetal(view: MTKView) {
            guard let dev = view.device else { return }
            self.device = dev
            self.commandQueue = dev.makeCommandQueue()
            if let library = dev.makeDefaultLibrary(),
               let vfn = library.makeFunction(name: "impostorVertex"),
               let ffn = library.makeFunction(name: "impostorFragment") {
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = vfn
                desc.fragmentFunction = ffn
                desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
                desc.colorAttachments[0].isBlendingEnabled = true
                desc.colorAttachments[0].sourceRGBBlendFactor = .one
                desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                desc.colorAttachments[0].sourceAlphaBlendFactor = .one
                desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                self.pipeline = try? dev.makeRenderPipelineState(descriptor: desc)
            }
        }

        func update(container: GOCTContainer, key: String, editState: PreviewEditState) {
            self.editState = editState
            self.gridSize = Float(container.header.gridSize)
            if loadedKey != key {
                loadedKey = key
                loadTextures(from: container)
            }
            if editState.spin || abs(velocityYaw) > 0.002 || abs(velocityPitch) > 0.002 {
                startDisplayLink()
            } else {
                stopDisplayLink()
            }
        }

        private func loadTextures(from container: GOCTContainer) {
            guard let dev = device else { return }
            let loader = MTKTextureLoader(device: dev)
            let opts: [MTKTextureLoader.Option: Any] = [
                .SRGB: false,
                .textureUsage: MTLTextureUsage.shaderRead.rawValue,
                .textureStorageMode: MTLStorageMode.shared.rawValue
            ]
            if let aImg = UIImage(data: container.albedoData)?.cgImage {
                albedoTex = try? loader.newTexture(cgImage: aImg, options: opts)
            }
            if let nData = container.normalData, let nImg = UIImage(data: nData)?.cgImage {
                normalTex = try? loader.newTexture(cgImage: nImg, options: opts)
            } else {
                normalTex = nil
            }
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let trans = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            let scale = 4.0 / max(Double(min(view.bounds.width, view.bounds.height)), 120.0)
            yaw -= Double(trans.x) * scale
            pitch = min(1.48, max(-1.48, pitch + Double(trans.y) * scale))

            if gesture.state == .ended {
                let vel = gesture.velocity(in: view)
                velocityYaw = -Double(vel.x) * scale * 0.014
                velocityPitch = Double(vel.y) * scale * 0.014
                startDisplayLink()
            } else {
                velocityYaw = 0
                velocityPitch = 0
            }
            mtkView?.setNeedsDisplay()
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            zoom = min(3.0, max(0.65, zoom * Double(gesture.scale)))
            gesture.scale = 1.0
            mtkView?.setNeedsDisplay()
        }

        @objc func handleDoubleTap() {
            velocityYaw = 0
            velocityPitch = 0
            yaw = 0.45
            pitch = 0.28
            zoom = 1.0
            mtkView?.setNeedsDisplay()
        }

        private func startDisplayLink() {
            guard displayLink == nil else { return }
            lastFrameTime = CACurrentMediaTime()
            let link = CADisplayLink(target: self, selector: #selector(onTick(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func stopDisplayLink() {
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func onTick(_ link: CADisplayLink) {
            let dt = min(0.05, max(0.001, link.timestamp - lastFrameTime))
            lastFrameTime = link.timestamp
            var needsDraw = false
            if editState.spin {
                yaw += dt * 0.65
                needsDraw = true
            }
            if abs(velocityYaw) > 0.001 || abs(velocityPitch) > 0.001 {
                yaw += velocityYaw
                pitch = min(1.48, max(-1.48, pitch + velocityPitch))
                velocityYaw *= 0.91
                velocityPitch *= 0.91
                needsDraw = true
            } else if !editState.spin {
                stopDisplayLink()
            }
            if needsDraw {
                mtkView?.setNeedsDisplay()
            }
        }

        func teardown() {
            stopDisplayLink()
            albedoTex = nil
            normalTex = nil
            pipeline = nil
            commandQueue = nil
            device = nil
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.setNeedsDisplay()
        }

        func draw(in view: MTKView) {
            guard let pipeline,
                  let albedoTex,
                  let commandQueue,
                  let drawable = view.currentDrawable,
                  let pass = view.currentRenderPassDescriptor,
                  let cmd = commandQueue.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }

            let totalYaw = yaw + editState.yawDeg * .pi / 180.0
            let totalPitch = min(1.48, max(-1.48, pitch + editState.pitchDeg * .pi / 180.0))
            let dir = SIMD3<Float>(
                Float(cos(totalPitch) * sin(totalYaw)),
                Float(sin(totalPitch)),
                Float(cos(totalPitch) * cos(totalYaw))
            )

            let aspect = Float(max(view.drawableSize.width, 1.0) / max(view.drawableSize.height, 1.0))
            let viewAspect = aspect >= 1.0 ? SIMD2<Float>(aspect, 1.0) : SIMD2<Float>(1.0, 1.0 / aspect)

            let matMode: Float
            switch editState.materialPreset {
            case .original: matMode = 0
            case .clay: matMode = 1
            case .matte: matMode = 2
            case .gloss: matMode = 3
            }

            let lightMode: Float
            switch editState.lighting {
            case .studio: lightMode = 0
            case .soft: lightMode = 1
            case .dramatic: lightMode = 2
            }

            let tintRgb: SIMD3<Float>
            let hasTint: Float
            if let hex = editState.tintHex, let ui = UIColor(hexString: hex) {
                var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
                ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                tintRgb = SIMD3<Float>(Float(r), Float(g), Float(b))
                hasTint = 1.0
            } else {
                tintRgb = SIMD3<Float>(1, 1, 1)
                hasTint = 0.0
            }

            let normDir = simd_normalize(dir)
            var uniforms = ImpostorUniforms(
                viewDirZoom: SIMD4<Float>(normDir.x, normDir.y, normDir.z, Float(zoom)),
                gridFlags: SIMD4<Float>(gridSize, normalTex != nil ? 1.0 : 0.0, editState.textures ? 1.0 : 0.0, matMode),
                lightingAspect: SIMD4<Float>(lightMode, hasTint, viewAspect.x, viewAspect.y),
                tintColor: SIMD4<Float>(tintRgb.x, tintRgb.y, tintRgb.z, 0.0)
            )

            enc.setRenderPipelineState(pipeline)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<ImpostorUniforms>.stride, index: 0)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<ImpostorUniforms>.stride, index: 0)
            enc.setFragmentTexture(albedoTex, index: 0)
            enc.setFragmentTexture(normalTex ?? albedoTex, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()

            cmd.present(drawable)
            cmd.commit()
        }
    }
}
