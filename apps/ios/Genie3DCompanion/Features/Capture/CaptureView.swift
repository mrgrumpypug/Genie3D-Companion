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
    @ObservedObject private var session = CaptureSessionModel.shared
    @ObservedObject private var networkService = NetworkService.shared

    private let arSession = ARSession()
    @State private var trackingStatusText: String = "Starting ARKit..."
    @State private var isTrackingOptimal: Bool = false
    @State private var selectedPass: String = "Eye Level"
    @State private var showFlash: Bool = false
    @State private var scanCoordinator: Coordinator?
    @State private var showReviewSheet: Bool = false
    @State private var showDiscardConfirmation: Bool = false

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

                    Button {
                        if !session.stagedFrames.isEmpty {
                            showReviewSheet = true
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "photo.stack")
                                .foregroundStyle(GenieTokens.Colors.blueLight)
                            Text("\(session.stagedFrames.count)")
                                .fontWeight(.bold)
                                .monospacedDigit()
                        }
                        .font(.system(size: 14))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                        .smokedGlass(cornerRadius: GenieTokens.Radius.row)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Review \(session.stagedFrames.count) staged photos")
                    .accessibilityIdentifier("capture-review-button")
                }
                .padding(.horizontal)
                .padding(.top, 8)

                if let status = session.lastStatusMessage {
                    Text(status)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .smokedGlass(cornerRadius: GenieTokens.Radius.pill)
                        .padding(.top, 6)
                        .transition(.opacity)
                        .onAppear {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                                session.clearStatusMessage()
                            }
                        }
                }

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
                .padding(.bottom, 10)

                if !session.stagedFrames.isEmpty {
                    HStack(spacing: 10) {
                        Button {
                            showReviewSheet = true
                        } label: {
                            Label("Review", systemImage: "photo.on.rectangle.angled")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(GenieTokens.Colors.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                        }
                        .genieGlassButton(prominent: false)

                        Button {
                            sendStagedToQueue()
                        } label: {
                            Label("Send (\(session.stagedFrames.count))", systemImage: "paperplane.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                        .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary)
                        .accessibilityIdentifier("capture-send-button")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .smokedGlass(cornerRadius: GenieTokens.Radius.pill)
                    .padding(.bottom, 10)
                }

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
                        .accessibilityIdentifier("capture-auto-toggle")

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
                        .accessibilityIdentifier("capture-shutter-button")

                        Button {
                            if session.stagedFrames.isEmpty {
                                tracker.setAutoShutter(enabled: false)
                                tracker.resetSession()
                            } else {
                                showDiscardConfirmation = true
                            }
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
                        .accessibilityIdentifier("capture-reset-button")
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
            tracker.setAutoShutter(enabled: false)
            tracker.delegate = nil
            scanCoordinator = nil
        }
        .confirmationDialog(
            "Discard \(session.stagedFrames.count) captured \(session.stagedFrames.count == 1 ? "photo" : "photos")?",
            isPresented: $showDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button("Discard & Reset", role: .destructive) {
                tracker.setAutoShutter(enabled: false)
                session.discardAll()
                tracker.resetSession()
            }
            Button("Keep Photos", role: .cancel) {}
        } message: {
            Text("Staged photos have not been sent to the desktop queue yet.")
        }
        .sheet(isPresented: $showReviewSheet) {
            captureReviewSheet
        }
    }

    private var captureReviewSheet: some View {
        NavigationStack {
            ZStack {
                GenieTokens.Colors.bgBase.ignoresSafeArea()

                if session.stagedFrames.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.stack")
                            .font(.system(size: 40))
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                        Text("No Staged Photos")
                            .font(.headline)
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                        Text("Take photos with the shutter or enable Auto to stage frames here before sending.")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                            .padding(.horizontal, 32)
                    }
                } else {
                    List {
                        ForEach(session.stagedFrames) { frame in
                            HStack(spacing: 12) {
                                if let uiImage = UIImage(contentsOfFile: frame.fileURL.path) {
                                    Image(uiImage: uiImage)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 52, height: 52)
                                        .clipShape(RoundedRectangle(cornerRadius: GenieTokens.Radius.sm, style: .continuous))
                                } else {
                                    RoundedRectangle(cornerRadius: GenieTokens.Radius.sm, style: .continuous)
                                        .fill(GenieTokens.Colors.bgElevated)
                                        .frame(width: 52, height: 52)
                                        .overlay {
                                            Image(systemName: "photo")
                                                .foregroundStyle(GenieTokens.Colors.textMuted)
                                        }
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(frame.filename)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                                        .lineLimit(1)
                                    Text("\(frame.passLabel) · \(frame.uploadMetadata.encodedWidth)×\(frame.uploadMetadata.encodedHeight)")
                                        .font(.caption)
                                        .foregroundStyle(GenieTokens.Colors.textSecondary)
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(frame.uploadMetadata.encodedBytes), countStyle: .file))
                                        .font(.caption2)
                                        .foregroundStyle(GenieTokens.Colors.textMuted)
                                }

                                Spacer()

                                Button(role: .destructive) {
                                    session.removeFrame(id: frame.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(GenieTokens.Colors.statusError)
                                }
                                .buttonStyle(.borderless)
                                .minTouchTarget()
                                .accessibilityLabel("Remove \(frame.filename)")
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(GenieTokens.Colors.bgPanel)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Remove", role: .destructive) {
                                    session.removeFrame(id: frame.id)
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Captured Photos (\(session.stagedFrames.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Discard All", role: .destructive) {
                        tracker.setAutoShutter(enabled: false)
                        session.discardAll()
                        tracker.resetSession()
                        showReviewSheet = false
                    }
                    .disabled(session.stagedFrames.isEmpty)
                    .accessibilityIdentifier("capture-discard-all-button")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        showReviewSheet = false
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !session.stagedFrames.isEmpty {
                    Button {
                        sendStagedToQueue()
                        showReviewSheet = false
                    } label: {
                        Label(
                            "Send \(session.stagedFrames.count) \(session.stagedFrames.count == 1 ? "Photo" : "Photos") to Queue",
                            systemImage: "paperplane.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(GenieTokens.Colors.bluePrimary)
                    .padding()
                    .background(GenieTokens.Colors.bgPanel)
                    .accessibilityIdentifier("capture-sheet-send-button")
                }
            }
        }
    }

    private func sendStagedToQueue() {
        tracker.setAutoShutter(enabled: false)
        _ = session.sendAll(to: networkService)
        tracker.resetSession()
    }

    private func setupAR() {
        guard ARWorldTrackingConfiguration.isSupported else {
            isTrackingOptimal = false
            trackingStatusText = "ARKit unavailable on this device"
            return
        }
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
        captureFrame(frame: currentFrame, pose: pose, intrinsics: intrinsics)
    }

    func captureFrame(frame: ARFrame, pose: CameraPose, intrinsics: CameraIntrinsics) {
        showFlash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.showFlash = false
        }

        let frameNumber = session.reserveNextFrameNumber()
        let passLabel = selectedPass
        let qualityMode = UploadQualityPreferences.currentMode()
        let pixelBuffer = frame.capturedImage
        let cameraIntrinsics = frame.camera.intrinsics
        let resolvedPose = pose
        let resolvedIntrinsics = CameraIntrinsics(
            fx: cameraIntrinsics[0, 0],
            fy: cameraIntrinsics[1, 1],
            cx: cameraIntrinsics[2, 0],
            cy: cameraIntrinsics[2, 1]
        )
        _ = intrinsics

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

            let staged = StagedCaptureFrame(
                fileURL: fileURL,
                filename: filename,
                passLabel: passLabel,
                metadata: metadata,
                uploadMetadata: uploadMeta
            )
            Task { @MainActor in
                CaptureSessionModel.shared.addStagedFrame(staged)
            }
        }
    }

    final class Coordinator: OrbitScanDelegate {
        let parent: CaptureView

        init(parent: CaptureView) {
            self.parent = parent
        }

        func orbitScanDidTriggerAutoCapture(frame: ARFrame, pose: CameraPose, intrinsics: CameraIntrinsics) {
            DispatchQueue.main.async {
                self.parent.captureFrame(frame: frame, pose: pose, intrinsics: intrinsics)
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
