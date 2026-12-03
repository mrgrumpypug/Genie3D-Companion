import SwiftUI
import ARKit

struct ARViewContainer: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        view.automaticallyUpdatesLighting = true
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

public struct CaptureView: View {
    @StateObject private var tracker = OrbitScanTracker()
    @ObservedObject private var networkService = NetworkService.shared

    private let arSession = ARSession()
    @State private var trackingStatusText: String = "Starting ARKit..."
    @State private var isTrackingOptimal: Bool = false
    @State private var capturedCount: Int = 0
    @State private var selectedPass: String = "Eye Level"
    @State private var showFlash: Bool = false
    @State private var scanCoordinator: Coordinator?

    public init() {}

    public var body: some View {
        ZStack {
            ARViewContainer(session: arSession)
                .edgesIgnoringSafeArea(.all)

            if showFlash {
                Color.white.opacity(0.4)
                    .edgesIgnoringSafeArea(.all)
                    .animation(.easeOut(duration: 0.15), value: showFlash)
            }

            VStack {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("GUIDED ORBIT SCAN")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(GenieTokens.Colors.blueLight)
                        Text(trackingStatusText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isTrackingOptimal ? GenieTokens.Colors.statusOnline : GenieTokens.Colors.statusConnecting)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .smokedGlass(cornerRadius: GenieTokens.Radius.row)

                    Spacer()

                    HStack(spacing: 6) {
                        Image(systemName: "photo.stack")
                            .foregroundStyle(GenieTokens.Colors.blueLight)
                        Text("\(capturedCount)")
                            .fontWeight(.bold)
                            .monospacedDigit()
                    }
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                    .smokedGlass(cornerRadius: GenieTokens.Radius.row)
                }
                .padding(.horizontal)
                .padding(.top, 8)

                Spacer()

                OrbitRingOverlay(coveredSectors: tracker.coveredSectors, totalSectors: tracker.totalSectors)
                    .frame(width: 140, height: 140)
                    .padding(.bottom, 12)

                Picker("Pass", selection: $selectedPass) {
                    Text("Lower").tag("Lower")
                    Text("Eye Level").tag("Eye Level")
                    Text("Upper").tag("Upper")
                }
                .pickerStyle(SegmentedPickerStyle())
                .padding(.horizontal, 40)
                .padding(.bottom, 12)

                GenieGlassGroup(spacing: 36) {
                    HStack(spacing: 36) {
                        Button {
                            tracker.setAutoShutter(enabled: !tracker.isAutoShutterEnabled)
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: tracker.isAutoShutterEnabled ? "bolt.badge.automatic.fill" : "bolt.slash")
                                    .font(.system(size: 20))
                                Text(tracker.isAutoShutterEnabled ? "Auto: ON" : "Auto: OFF")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(tracker.isAutoShutterEnabled ? GenieTokens.Colors.statusConnecting : GenieTokens.Colors.textMuted)
                            .frame(width: 64, height: 64)
                            .genieGlassSurface(
                                in: Circle(),
                                tint: tracker.isAutoShutterEnabled ? GenieTokens.Colors.statusConnecting.opacity(0.25) : nil,
                                interactive: true
                            )
                        }
                        .buttonStyle(.plain)

                        Button(action: triggerManualCapture) {
                            ZStack {
                                Circle()
                                    .stroke(GenieTokens.Colors.textPrimary, lineWidth: 4)
                                    .frame(width: 72, height: 72)
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [GenieTokens.Colors.bluePrimary, GenieTokens.Colors.violet],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 60, height: 60)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Capture frame")

                        Button {
                            tracker.resetSession()
                            capturedCount = 0
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 20))
                                Text("Reset")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                            .frame(width: 64, height: 64)
                            .genieGlassSurface(in: Circle(), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .onAppear {
            setupAR()
        }
        .onDisappear {
            arSession.pause()
            tracker.delegate = nil
            scanCoordinator = nil
        }
    }

    private func setupAR() {
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.isAutoFocusEnabled = true
        arSession.delegate = tracker
        let coordinator = Coordinator(parent: self)
        scanCoordinator = coordinator
        tracker.delegate = coordinator
        arSession.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    private func triggerManualCapture() {
        guard let currentFrame = arSession.currentFrame else { return }
        let camera = currentFrame.camera
        let transform = camera.transform
        let pos = simd_make_float3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        let rot = simd_quatf(transform)
        let pose = CameraPose(position: pos, orientation: rot)
        let mat = camera.intrinsics
        let intrinsics = CameraIntrinsics(fx: mat[0, 0], fy: mat[1, 1], cx: mat[2, 0], cy: mat[2, 1])
        saveAndEnqueue(frame: currentFrame, pose: pose, intrinsics: intrinsics)
    }

    func saveAndEnqueue(frame: ARFrame, pose: CameraPose, intrinsics: CameraIntrinsics) {
        showFlash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.showFlash = false
        }

        capturedCount += 1
        let frameNumber = capturedCount
        let qualityMode = UploadQualityPreferences.currentMode()
        let pixelBuffer = frame.capturedImage
        let transform = frame.camera.transform
        let cameraIntrinsics = frame.camera.intrinsics
        let resolvedPose = pose
        let resolvedIntrinsics = CameraIntrinsics(
            fx: cameraIntrinsics[0, 0],
            fy: cameraIntrinsics[1, 1],
            cx: cameraIntrinsics[2, 0],
            cy: cameraIntrinsics[2, 1]
        )
        _ = (transform, intrinsics)

        DispatchQueue.global(qos: .userInitiated).async {
            guard let prepared = try? ImageCompressor.prepareARPixelBuffer(pixelBuffer, mode: qualityMode) else {
                return
            }

            let tempDir = FileManager.default.temporaryDirectory
            let filename = "orbit-\(frameNumber)-\(Int(Date().timeIntervalSince1970)).\(prepared.fileExtension)"
            let fileURL = tempDir.appendingPathComponent(filename)

            do {
                try prepared.data.write(to: fileURL, options: .atomic)
            } catch {
                return
            }

            let uploadMeta = prepared.metadata
            let scaleX = uploadMeta.originalWidth > 0
                ? Float(uploadMeta.encodedWidth) / Float(uploadMeta.originalWidth)
                : 1.0
            let scaleY = uploadMeta.originalHeight > 0
                ? Float(uploadMeta.encodedHeight) / Float(uploadMeta.originalHeight)
                : 1.0
            let scaledIntrinsics = resolvedIntrinsics.scaled(scaleX: scaleX, scaleY: scaleY)

            let metadata = CapturedFrameMetadata(
                filename: filename,
                checksumSha256: "",
                width: uploadMeta.encodedWidth,
                height: uploadMeta.encodedHeight,
                pose: resolvedPose,
                intrinsics: scaledIntrinsics,
                uploadMode: uploadMeta.uploadMode,
                originalWidth: uploadMeta.originalWidth,
                originalHeight: uploadMeta.originalHeight,
                originalBytes: uploadMeta.originalBytes,
                encodedBytes: uploadMeta.encodedBytes,
                exifBaked: uploadMeta.exifBaked
            )

            NetworkService.shared.enqueuePhoto(
                fileURL: fileURL,
                filename: filename,
                metadata: metadata,
                uploadMetadata: uploadMeta
            )
        }
    }

    final class Coordinator: OrbitScanDelegate {
        let parent: CaptureView

        init(parent: CaptureView) {
            self.parent = parent
        }

        func orbitScanDidTriggerAutoCapture(frame: ARFrame, pose: CameraPose, intrinsics: CameraIntrinsics) {
            DispatchQueue.main.async {
                self.parent.saveAndEnqueue(frame: frame, pose: pose, intrinsics: intrinsics)
            }
        }

        func orbitScanDidUpdateCoverage(coveredAngles: Set<Int>, totalSectors: Int) {}

        func orbitScanTrackingStateChanged(isTrackingReady: Bool, reason: String) {
            DispatchQueue.main.async {
                self.parent.isTrackingOptimal = isTrackingReady
                self.parent.trackingStatusText = reason
            }
        }
    }
}

struct OrbitRingOverlay: View {
    let coveredSectors: Set<Int>
    let totalSectors: Int

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.2), lineWidth: 6)

            ForEach(0..<totalSectors, id: \.self) { sector in
                let angle = Double(sector) * (360.0 / Double(totalSectors))
                let isCovered = coveredSectors.contains(sector)

                Rectangle()
                    .fill(isCovered ? GenieTokens.Colors.statusOnline : Color.white.opacity(0.3))
                    .frame(width: 3, height: 10)
                    .offset(y: -60)
                    .rotationEffect(.degrees(angle))
            }

            VStack(spacing: 2) {
                Text("\(Int(Double(coveredSectors.count) / Double(totalSectors) * 100))%")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                Text("COVERAGE")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }
        }
        .background(GenieTokens.Colors.bgSmokedGlass)
        .clipShape(Circle())
    }
}
