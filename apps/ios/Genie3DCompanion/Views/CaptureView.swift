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
            // AR Camera View
            ARViewContainer(session: arSession)
                .edgesIgnoringSafeArea(.all)
            
            // Flash overlay on capture
            if showFlash {
                Color.white.opacity(0.4)
                    .edgesIgnoringSafeArea(.all)
                    .animation(.easeOut(duration: 0.15), value: showFlash)
            }
            
            // HUD Overlay
            VStack {
                // Top status bar
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("GUIDED ORBIT SCAN")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.blue)
                        Text(trackingStatusText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(isTrackingOptimal ? .green : .orange)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.7))
                    .cornerRadius(8)
                    
                    Spacer()
                    
                    // Photo counter
                    HStack(spacing: 4) {
                        Image(systemName: "photo.stack")
                        Text("\(capturedCount)")
                            .fontWeight(.bold)
                    }
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.7))
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                .padding(.horizontal)
                .padding(.top, 8)
                
                Spacer()
                
                // Orbit coverage ring
                OrbitRingOverlay(coveredSectors: tracker.coveredSectors, totalSectors: tracker.totalSectors)
                    .frame(width: 140, height: 140)
                    .padding(.bottom, 12)
                
                // Pass selector
                Picker("Pass", selection: $selectedPass) {
                    Text("Lower").tag("Lower")
                    Text("Eye Level").tag("Eye Level")
                    Text("Upper").tag("Upper")
                }
                .pickerStyle(SegmentedPickerStyle())
                .padding(.horizontal, 40)
                .padding(.bottom, 12)
                
                // Bottom controls
                HStack(spacing: 36) {
                    // Auto-shutter toggle
                    Button(action: {
                        tracker.setAutoShutter(enabled: !tracker.isAutoShutterEnabled)
                    }) {
                        VStack(spacing: 4) {
                            Image(systemName: tracker.isAutoShutterEnabled ? "bolt.badge.automatic.fill" : "bolt.slash")
                                .font(.system(size: 20))
                            Text(tracker.isAutoShutterEnabled ? "Auto: ON" : "Auto: OFF")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundColor(tracker.isAutoShutterEnabled ? .yellow : .gray)
                        .frame(width: 64, height: 64)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Circle())
                    }
                    
                    // Manual shutter button
                    Button(action: triggerManualCapture) {
                        ZStack {
                            Circle()
                                .stroke(Color.white, lineWidth: 4)
                                .frame(width: 72, height: 72)
                            Circle()
                                .fill(LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 60, height: 60)
                        }
                    }
                    
                    // Reset / New session
                    Button(action: {
                        tracker.resetSession()
                        capturedCount = 0
                    }) {
                        VStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 20))
                            Text("Reset")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .frame(width: 64, height: 64)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Circle())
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
        
        // Convert pixelBuffer to JPEG in background
        DispatchQueue.global(qos: .userInitiated).async {
            let pixelBuffer = frame.capturedImage
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            let context = CIContext()
            
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let jpegData = context.jpegRepresentation(of: ciImage, colorSpace: colorSpace, options: [:]) else {
                return
            }
            
            let tempDir = FileManager.default.temporaryDirectory
            let filename = "orbit-\(capturedCount)-\(Int(Date().timeIntervalSince1970)).jpg"
            let fileURL = tempDir.appendingPathComponent(filename)
            
            try? jpegData.write(to: fileURL)
            
            let metadata = CapturedFrameMetadata(
                filename: filename,
                checksumSha256: "", // will be calculated in network enqueue
                width: CVPixelBufferGetWidth(pixelBuffer),
                height: CVPixelBufferGetHeight(pixelBuffer),
                pose: pose,
                intrinsics: intrinsics
            )
            
            NetworkService.shared.enqueuePhoto(fileURL: fileURL, filename: filename, metadata: metadata)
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

// 360-degree sector ring widget showing viewpoint coverage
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
                    .fill(isCovered ? Color.green : Color.white.opacity(0.3))
                    .frame(width: 3, height: 10)
                    .offset(y: -60)
                    .rotationEffect(.degrees(angle))
            }
            
            VStack(spacing: 2) {
                Text("\(Int(Double(coveredSectors.count) / Double(totalSectors) * 100))%")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                Text("COVERAGE")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.gray)
            }
        }
        .background(Color.black.opacity(0.4))
        .clipShape(Circle())
    }
}
