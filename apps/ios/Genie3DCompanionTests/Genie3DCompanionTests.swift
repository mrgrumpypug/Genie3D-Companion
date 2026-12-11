import XCTest
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import simd
@testable import Genie3DCompanion

final class Genie3DCompanionTests: XCTestCase {
    func testReconnectSessionExpiresAtFifteenMinutes() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        XCTAssertFalse(CompanionReconnectSession.expired(since: now.addingTimeInterval(-899), now: now))
        XCTAssertTrue(CompanionReconnectSession.expired(since: now.addingTimeInterval(-900), now: now))
        XCTAssertTrue(CompanionReconnectSession.expired(since: now.addingTimeInterval(1), now: now))
        XCTAssertTrue(CompanionReconnectSession.expired(since: nil, now: now))
    }

    func testCaptureModeRawValues() {
        XCTAssertEqual(CaptureMode.manual.rawValue, "manual")
        XCTAssertEqual(CaptureMode.orbitScan.rawValue, "orbit_scan")
        XCTAssertEqual(CaptureMode.turntable.rawValue, "turntable")
    }

    func testCameraIntrinsicsInitAndScale() {
        let intrinsics = CameraIntrinsics(fx: 1000.0, fy: 1000.0, cx: 500.0, cy: 500.0)
        XCTAssertEqual(intrinsics.focalLengthX, 1000.0)
        XCTAssertEqual(intrinsics.focalLengthY, 1000.0)
        XCTAssertEqual(intrinsics.principalPointX, 500.0)
        XCTAssertEqual(intrinsics.principalPointY, 500.0)

        let scaled = intrinsics.scaled(scaleX: 0.5, scaleY: 0.5)
        XCTAssertEqual(scaled.focalLengthX, 500.0, accuracy: 0.01)
        XCTAssertEqual(scaled.principalPointY, 250.0, accuracy: 0.01)
    }

    func testWorkspaceSnapshotWithPreview3dDecodes() throws {
        let sha = String(repeating: "a", count: 64)
        let json = """
        {
          "protocol": 1,
          "revision": "rev-42",
          "project": "Alpine Lantern",
          "mode": "Image to 3D",
          "stage": "Result",
          "prompt": "Weathered stone lantern",
          "inputs": [
            { "id": "in-1", "name": "front.jpg", "selected": true, "role": "staged", "order": 0, "preview": "asset-1" }
          ],
          "fields": [
            { "id": "model", "label": "Model", "value": "hunyuan-2.1", "readOnly": true }
          ],
          "actions": [
            { "id": "preview_edit", "label": "Edit Preview", "enabled": true }
          ],
          "notice": "",
          "busy": false,
          "preview3d": {
            "id": "mesh_v4",
            "revision": 4,
            "sha256": "\(sha)",
            "size": 1420512,
            "triangles": 18400,
            "format": "glb",
            "maxEdgePx": 1024,
            "editState": {
              "pitchDeg": -15,
              "yawDeg": 90,
              "rollDeg": 0,
              "autoLeveled": true,
              "textures": true,
              "wireframe": false,
              "spin": true,
              "lighting": "dramatic",
              "materialPreset": "gloss",
              "tintHex": "#60A5FA"
            }
          }
        }
        """
        let doc = try JSONDecoder().decode(WorkspaceDocument.self, from: Data(json.utf8))
        XCTAssertEqual(doc.protocol, 1)
        XCTAssertEqual(doc.inputs.first?.preview, "asset-1")
        XCTAssertEqual(doc.preview3d?.id, "mesh_v4")
        XCTAssertEqual(doc.preview3d?.triangles, 18400)
        XCTAssertEqual(doc.preview3d?.editState.lighting, .dramatic)
        XCTAssertEqual(doc.preview3d?.editState.materialPreset, .gloss)
        XCTAssertEqual(doc.preview3d?.editState.tintHex, "#60A5FA")
        XCTAssertTrue(doc.preview3d?.isValid ?? false)
    }

    func testPreview3DMetadataValidationRejectsOversizedOrBadHash() {
        let validSha = String(repeating: "f", count: 64)
        let oversized = Preview3DMetadata(
            id: "m1",
            revision: 1,
            sha256: validSha,
            size: WorkspaceProtocolLimits.preview3DMaxBytes + 1,
            triangles: 1000
        )
        XCTAssertFalse(oversized.isValid)

        let badHash = Preview3DMetadata(
            id: "m2",
            revision: 1,
            sha256: "not-a-sha256",
            size: 1024,
            triangles: 1000
        )
        XCTAssertFalse(badHash.isValid)
    }

    func testPreviewEditPayloadSerialization() throws {
        let cases: [(PreviewEditPayload, String)] = [
            (.rotateX(degrees: -15), "rotate_x"),
            (.rotateY(degrees: 90), "rotate_y"),
            (.rotateZ(degrees: 45), "rotate_z"),
            (.autoLevel, "auto_level"),
            (.resetOrientation, "reset_orientation"),
            (.toggleTextures(enabled: false), "toggle_textures"),
            (.toggleWireframe(enabled: true), "toggle_wireframe"),
            (.toggleSpin(enabled: true), "toggle_spin"),
            (.setLighting(.soft), "set_lighting"),
            (.setMaterial(.clay, tintHex: "#9CA3AF"), "set_material")
        ]

        for (payload, expectedOp) in cases {
            let text = try payload.jsonString()
            XCTAssertLessThanOrEqual(text.utf8.count, 1024)
            let obj = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            XCTAssertEqual(obj?["op"] as? String, expectedOp)
        }
    }

    func testPreview3DCacheHitMissCorruptionAndLRUEviction() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview3d-cache-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = Preview3DCache(directory: tempDir, maxEntries: 2, maxBytes: 256)
        let payloadA = Data("glTF-model-A-payload-0001".utf8)
        let metaA = Preview3DMetadata(
            id: "a",
            revision: 1,
            sha256: Preview3DCache.sha256Hex(payloadA),
            size: payloadA.count,
            triangles: 100
        )

        var fetchCount = 0
        let first = try await cache.resolvePreview(metadata: metaA) { _ in
            fetchCount += 1
            return payloadA
        }
        XCTAssertFalse(first.fromCache)
        XCTAssertEqual(fetchCount, 1)

        let second = try await cache.resolvePreview(metadata: metaA) { _ in
            fetchCount += 1
            return payloadA
        }
        XCTAssertTrue(second.fromCache)
        XCTAssertEqual(fetchCount, 1)

        // Corrupt cached bytes on disk -> must detect SHA-256 mismatch and re-fetch
        try Data("corrupted".utf8).write(to: first.url, options: .atomic)
        let third = try await cache.resolvePreview(metadata: metaA) { _ in
            fetchCount += 1
            return payloadA
        }
        XCTAssertFalse(third.fromCache)
        XCTAssertEqual(fetchCount, 2)

        // Store two more entries so maxEntries = 2 evicts oldest entry
        let payloadB = Data("glTF-model-B-payload-0002".utf8)
        let metaB = Preview3DMetadata(
            id: "b",
            revision: 2,
            sha256: Preview3DCache.sha256Hex(payloadB),
            size: payloadB.count,
            triangles: 200
        )
        let payloadC = Data("glTF-model-C-payload-0003".utf8)
        let metaC = Preview3DMetadata(
            id: "c",
            revision: 3,
            sha256: Preview3DCache.sha256Hex(payloadC),
            size: payloadC.count,
            triangles: 300
        )

        try await cache.store(data: payloadB, metadata: metaB)
        try await Task.sleep(nanoseconds: 15_000_000)
        try await cache.store(data: payloadC, metadata: metaC)

        let stats = await cache.stats()
        XCTAssertLessThanOrEqual(stats.entryCount, 2)
        let missA = await cache.cachedURLIfValid(sha256: metaA.sha256, expectedSize: metaA.size)
        XCTAssertNil(missA)
        let hitC = await cache.cachedURLIfValid(sha256: metaC.sha256, expectedSize: metaC.size)
        XCTAssertNotNil(hitC)
    }

    func testImageCompressorDefaultCompressesAndBakesExif() throws {
        // Raw 4032x3024 stored with EXIF orientation 6 (.right) -> oriented 3024x4032
        let rawLarge = try makeTestJPEG(width: 4032, height: 3024, exifOrientation: 6, quality: 0.96)
        let compressed = try ImageCompressor.prepareImageData(rawLarge, mode: .compressed)

        XCTAssertEqual(compressed.metadata.uploadMode, .compressed)
        XCTAssertEqual(compressed.metadata.originalWidth, 3024)
        XCTAssertEqual(compressed.metadata.originalHeight, 4032)
        XCTAssertEqual(compressed.metadata.encodedWidth, 1200)
        XCTAssertEqual(compressed.metadata.encodedHeight, 1600)
        XCTAssertTrue(compressed.metadata.exifBaked)
        XCTAssertLessThan(compressed.data.count, rawLarge.count)

        let source = CGImageSourceCreateWithData(compressed.data as CFData, nil)
        let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
        let outOrientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        XCTAssertEqual(outOrientation, 1)

        // Small image 800x600 must never upscale
        let rawSmall = try makeTestJPEG(width: 800, height: 600, exifOrientation: 1, quality: 0.96)
        let compressedSmall = try ImageCompressor.prepareImageData(rawSmall, mode: .compressed)
        XCTAssertEqual(compressedSmall.metadata.encodedWidth, 800)
        XCTAssertEqual(compressedSmall.metadata.encodedHeight, 600)
    }

    func testImageCompressorOriginalModePreservesBytesAndDimensions() throws {
        let rawLarge = try makeTestJPEG(width: 4032, height: 3024, exifOrientation: 1, quality: 0.92)
        let original = try ImageCompressor.prepareImageData(rawLarge, mode: .original)

        XCTAssertEqual(original.metadata.uploadMode, .original)
        XCTAssertEqual(original.metadata.originalWidth, 4032)
        XCTAssertEqual(original.metadata.originalHeight, 3024)
        XCTAssertEqual(original.metadata.encodedWidth, 4032)
        XCTAssertEqual(original.metadata.encodedHeight, 3024)
        XCTAssertEqual(original.metadata.encodedBytes, rawLarge.count)
        XCTAssertEqual(original.data, rawLarge)
    }

    func testTransientErrorClassificationAndWaitingForConnection() {
        XCTAssertTrue(NetworkService.isTransientTransferError(URLError(.notConnectedToInternet)))
        XCTAssertTrue(NetworkService.isTransientTransferError(URLError(.timedOut)))
        XCTAssertTrue(NetworkService.isTransientTransferError(nil, statusCode: 503))

        XCTAssertFalse(NetworkService.isTransientTransferError(nil, statusCode: 400))
        XCTAssertFalse(NetworkService.isTransientTransferError(nil, statusCode: 413))
        XCTAssertFalse(NetworkService.isTransientTransferError(nil, statusCode: 422))

        let badChecksum = NSError(
            domain: "Genie",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Downloaded checksum mismatch"]
        )
        XCTAssertFalse(NetworkService.isTransientTransferError(badChecksum))
        XCTAssertEqual(TransferItemStatus.waitingForConnection.rawValue, "waiting_for_connection")
    }

    func testWorkspaceProjectsAndMediaListDecoding() throws {
        let projectsJSON = """
        {
          "projects": [
            {
              "id": "proj-1",
              "name": "Alpine Cabin",
              "updatedAt": "2026-11-26T20:00:00Z",
              "photoCount": 14,
              "stage": "Result",
              "mode": "Photogrammetry",
              "hasPreview3d": true,
              "isActive": true,
              "thumbnailAsset": "thumb-1"
            }
          ],
          "total": 1,
          "offset": 0,
          "limit": 20,
          "hasMore": false
        }
        """
        let projectsReply = try JSONDecoder().decode(WorkspaceProjectsReply.self, from: Data(projectsJSON.utf8))
        XCTAssertEqual(projectsReply.projects.count, 1)
        XCTAssertEqual(projectsReply.projects.first?.hasPreview3d, true)

        let mediaJSON = """
        {
          "items": [
            {
              "id": "media-1",
              "name": "angle_01.jpg",
              "kind": "image",
              "createdAt": "2026-11-26T20:00:00Z",
              "size": 182400,
              "preview": "asset-media-1",
              "selected": true
            }
          ],
          "total": 1,
          "offset": 0,
          "limit": 20,
          "hasMore": false
        }
        """
        let mediaReply = try JSONDecoder().decode(WorkspaceMediaListReply.self, from: Data(mediaJSON.utf8))
        XCTAssertEqual(mediaReply.items.first?.kind, .image)
        XCTAssertEqual(mediaReply.items.first?.selected, true)
    }

    func testGenieTokensMatchDesignSystem() {
        XCTAssertEqual(GenieTokens.Colors.bgBaseHex, 0x07070E)
        XCTAssertEqual(GenieTokens.Colors.bgPanelHex, 0x0E0E1A)
        XCTAssertEqual(GenieTokens.Colors.bgHubHex, 0x13151E)
        XCTAssertEqual(GenieTokens.Viewport.bgCenterHex, 0x0A0A18)
        XCTAssertEqual(GenieTokens.Viewport.bgEdgeHex, 0x050508)
        XCTAssertEqual(GenieTokens.Radius.omnibox, 22)
        XCTAssertEqual(GenieTokens.Layout.minTouchTarget, 44)
        XCTAssertEqual(GenieTokens.Layout.drawerWidth, 288)
    }

    func testTouchMaskCanvasNormalizedPointMatchesAspectFitImage() {
        let imageSize = CGSize(width: 300, height: 400)
        let containerSize = CGSize(width: 360, height: 280)
        let fitted = TouchMaskCanvasView.fittedImageRect(imageSize: imageSize, containerSize: containerSize)
        XCTAssertEqual(fitted.origin.x, 75, accuracy: 0.01)
        XCTAssertEqual(fitted.origin.y, 0, accuracy: 0.01)
        XCTAssertEqual(fitted.size.width, 210, accuracy: 0.01)
        XCTAssertEqual(fitted.size.height, 280, accuracy: 0.01)

        let leftEdge = TouchMaskCanvasView.normalizedPoint(
            CGPoint(x: 75, y: 140),
            imageSize: imageSize,
            containerSize: containerSize
        )
        XCTAssertEqual(leftEdge.x, 0.0, accuracy: 0.001)
        XCTAssertEqual(leftEdge.y, 0.5, accuracy: 0.001)

        let rightEdge = TouchMaskCanvasView.normalizedPoint(
            CGPoint(x: 285, y: 140),
            imageSize: imageSize,
            containerSize: containerSize
        )
        XCTAssertEqual(rightEdge.x, 1.0, accuracy: 0.001)
        XCTAssertEqual(rightEdge.y, 0.5, accuracy: 0.001)

        // Zoom 2x around container center (180, 140) + pan (20, -10):
        // Visual left edge is (75 - 180) * 2 + 180 + 20 = -10; visual mid-y is 140 - 10 = 130.
        let zoomedLeftEdge = TouchMaskCanvasView.normalizedPoint(
            CGPoint(x: -10, y: 130),
            imageSize: imageSize,
            containerSize: containerSize,
            zoomScale: 2.0,
            panOffset: CGSize(width: 20, height: -10)
        )
        XCTAssertEqual(zoomedLeftEdge.x, 0.0, accuracy: 0.001)
        XCTAssertEqual(zoomedLeftEdge.y, 0.5, accuracy: 0.001)
    }

    func testPreviewEditPayloadOptimisticTintValidation() throws {
        let validState = PreviewEditPayload.setMaterial(.clay, tintHex: "#60A5FA")
            .applyingOptimistically(to: .defaultState)
        XCTAssertEqual(validState.materialPreset, .clay)
        XCTAssertEqual(validState.tintHex, "#60A5FA")
        XCTAssertTrue(validState.isValid)

        let invalidState = PreviewEditPayload.setMaterial(.gloss, tintHex: "not-a-hex")
            .applyingOptimistically(to: .defaultState)
        XCTAssertEqual(invalidState.materialPreset, .gloss)
        XCTAssertNil(invalidState.tintHex)
        XCTAssertTrue(invalidState.isValid)

        let json = try PreviewEditPayload.setMaterial(.matte, tintHex: "#12345").jsonString()
        let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        XCTAssertNil(obj?["tintHex"])
    }

    func testImageCompressorExtremeAspectRatioNeverProducesZeroDimension() throws {
        let rawExtreme = try makeTestJPEG(width: 3200, height: 1, exifOrientation: 1, quality: 0.9)
        let compressed = try ImageCompressor.prepareImageData(rawExtreme, mode: .compressed)
        XCTAssertGreaterThanOrEqual(compressed.metadata.encodedWidth, 1)
        XCTAssertGreaterThanOrEqual(compressed.metadata.encodedHeight, 1)
        XCTAssertLessThanOrEqual(compressed.metadata.encodedWidth, 1600)
    }

    func testImageCompressorPrepareARPixelBufferAndMaxEdgeClamp() throws {
        let buffer = try makeTestPixelBuffer(width: 200, height: 100)
        let compressed = try ImageCompressor.prepareARPixelBuffer(buffer, mode: .compressed, maxEdge: 80)
        XCTAssertEqual(compressed.metadata.uploadMode, .compressed)
        XCTAssertEqual(compressed.metadata.originalWidth, 200)
        XCTAssertEqual(compressed.metadata.originalHeight, 100)
        XCTAssertEqual(compressed.metadata.encodedWidth, 80)
        XCTAssertEqual(compressed.metadata.encodedHeight, 40)
        XCTAssertTrue(compressed.metadata.exifBaked)

        let original = try ImageCompressor.prepareARPixelBuffer(buffer, mode: .original)
        XCTAssertEqual(original.metadata.uploadMode, .original)
        XCTAssertEqual(original.metadata.encodedWidth, 200)
        XCTAssertEqual(original.metadata.encodedHeight, 100)

        let squareBuffer = try makeTestPixelBuffer(width: 64, height: 64)
        let clamped = try ImageCompressor.prepareARPixelBuffer(squareBuffer, mode: .compressed, maxEdge: 0)
        XCTAssertGreaterThanOrEqual(clamped.metadata.encodedWidth, 1)
        XCTAssertGreaterThanOrEqual(clamped.metadata.encodedHeight, 1)
    }

    func testNetworkServiceCheckHeartbeatUnpairedInvokesCompletion() {
        let expectation = expectation(description: "heartbeat completion invoked")
        NetworkService.shared.checkHeartbeat { alive in
            XCTAssertFalse(alive)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 3.0)
    }

    func testOrbitScanTrackerAutoShutterDefaultsOff() {
        let tracker = OrbitScanTracker()
        XCTAssertFalse(tracker.isAutoShutterEnabled)
        tracker.setAutoShutter(enabled: true)
        XCTAssertTrue(tracker.isAutoShutterEnabled)
        tracker.setAutoShutter(enabled: false)
        XCTAssertFalse(tracker.isAutoShutterEnabled)
    }

    @MainActor
    func testCaptureSessionModelStagesDiscardsAndSendsExplicitly() async throws {
        let network = NetworkService.shared
        await network.clearQueue()
        let session = CaptureSessionModel()
        let tempDir = FileManager.default.temporaryDirectory
        let data = try makeTestJPEG(width: 64, height: 64, exifOrientation: 1, quality: 0.8)

        let url1 = tempDir.appendingPathComponent("unit-stage-1-\(UUID().uuidString).jpg")
        let url2 = tempDir.appendingPathComponent("unit-stage-2-\(UUID().uuidString).jpg")
        try data.write(to: url1, options: .atomic)
        try data.write(to: url2, options: .atomic)

        let uploadMeta = UploadImageMetadata(
            uploadMode: .compressed,
            originalWidth: 64,
            originalHeight: 64,
            originalBytes: data.count,
            encodedWidth: 64,
            encodedHeight: 64,
            encodedBytes: data.count,
            exifBaked: true
        )

        let frame1 = StagedCaptureFrame(
            fileURL: url1,
            filename: "orbit-1.jpg",
            passLabel: "Eye Level",
            metadata: CapturedFrameMetadata(filename: "orbit-1.jpg", checksumSha256: "", width: 64, height: 64),
            uploadMetadata: uploadMeta
        )
        let frame2 = StagedCaptureFrame(
            fileURL: url2,
            filename: "orbit-2.jpg",
            passLabel: "Upper",
            metadata: CapturedFrameMetadata(filename: "orbit-2.jpg", checksumSha256: "", width: 64, height: 64),
            uploadMetadata: uploadMeta
        )

        session.addStagedFrame(frame1)
        session.addStagedFrame(frame2)
        XCTAssertEqual(session.stagedFrames.count, 2)
        // Staging must NOT automatically enqueue into NetworkService.
        XCTAssertTrue(network.uploadQueue.isEmpty)

        session.removeFrame(id: frame1.id)
        XCTAssertEqual(session.stagedFrames.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url1.path))

        let sentCount = session.sendAll(to: network)
        XCTAssertEqual(sentCount, 1)
        XCTAssertTrue(session.stagedFrames.isEmpty)

        // Allow DispatchQueue.main.async inside enqueuePhoto to drain.
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(network.uploadQueue.count, 1)
        XCTAssertEqual(network.uploadQueue.first?.filename, "orbit-2.jpg")

        await network.clearQueue()
        XCTAssertTrue(network.uploadQueue.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url2.path))
    }

    @MainActor
    func testNetworkServiceOfflinePauseResumeRemoveAndClearQueue() async throws {
        let network = NetworkService.shared
        await network.clearQueue()

        let tempDir = FileManager.default.temporaryDirectory
        let data = try makeTestJPEG(width: 48, height: 48, exifOrientation: 1, quality: 0.8)
        let url1 = tempDir.appendingPathComponent("unit-queue-1-\(UUID().uuidString).jpg")
        let url2 = tempDir.appendingPathComponent("unit-queue-2-\(UUID().uuidString).jpg")
        try data.write(to: url1, options: .atomic)
        try data.write(to: url2, options: .atomic)

        network.enqueuePhoto(fileURL: url1, filename: "q1.jpg", metadata: nil)
        network.enqueuePhoto(fileURL: url2, filename: "q2.jpg", metadata: nil)
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(network.uploadQueue.count, 2)
        XCTAssertEqual(network.uploadQueue[0].status, .waitingForConnection)

        await network.pauseQueue()
        XCTAssertTrue(network.isQueuePaused)
        XCTAssertTrue(network.uploadQueue.allSatisfy { $0.status == .paused })

        await network.resumeQueue()
        XCTAssertFalse(network.isQueuePaused)
        XCTAssertTrue(network.uploadQueue.allSatisfy { $0.status == .waitingForConnection })

        let firstID = network.uploadQueue[0].id
        await network.removeTransfer(firstID)
        XCTAssertEqual(network.uploadQueue.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url1.path))

        await network.clearQueue()
        XCTAssertTrue(network.uploadQueue.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url2.path))
    }

    private func makeTestPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
            throw NSError(domain: "Test", code: 5)
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        if let baseAddress = CVPixelBufferGetBaseAddress(buffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            memset(baseAddress, 0x7F, bytesPerRow * height)
        }
        return buffer
    }

    private func makeTestJPEG(width: Int, height: Int, exifOrientation: Int, quality: CGFloat) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "Test", code: 1)
        }
        ctx.setFillColor(red: 0.23, green: 0.51, blue: 0.96, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(red: 0.65, green: 0.54, blue: 0.98, alpha: 1.0)
        ctx.fill(CGRect(x: width / 6, y: height / 6, width: width / 2, height: height / 2))

        guard let cgImage = ctx.makeImage() else {
            throw NSError(domain: "Test", code: 2)
        }

        let mutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutable as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw NSError(domain: "Test", code: 3)
        }
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyOrientation: exifOrientation
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "Test", code: 4)
        }
        return mutable as Data
    }

    func testGOCTContainerAndOctahedralRoundTrip() throws {
        let dirs: [SIMD3<Float>] = [
            SIMD3<Float>(0, 1, 0),
            SIMD3<Float>(0, -1, 0),
            SIMD3<Float>(1, 0, 0),
            SIMD3<Float>(0, 0, 1),
            simd_normalize(SIMD3<Float>(0.6, -0.5, 0.62))
        ]
        for d in dirs {
            let uv = GOCTContainer.octEncode(d)
            let back = GOCTContainer.octDecode(u: Double(uv.x), v: Double(uv.y))
            XCTAssertGreaterThan(simd_dot(d, back), 0.9999)
        }

        let albedo = Data("WEBP_ALB".utf8)
        let normal = Data("WEBP_NRM".utf8)
        let hdrJSON = """
        {"gridSize":8,"cellPx":256,"normalCellPx":128,"mapping":"oct_full_sphere","albedoOffset":0,"albedoBytes":8,"hasNormals":true,"normalOffset":8,"normalBytes":8,"origTriangles":1200}
        """
        let hdrData = Data(hdrJSON.utf8)
        var blob = Data("GOCT".utf8)
        blob.append(contentsOf: [1, 0])
        var lenLE = UInt32(hdrData.count).littleEndian
        withUnsafeBytes(of: &lenLE) { blob.append(contentsOf: $0) }
        blob.append(hdrData)
        blob.append(albedo)
        blob.append(normal)

        let parsed = try GOCTContainer.parse(blob)
        XCTAssertEqual(parsed.header.gridSize, 8)
        XCTAssertEqual(parsed.albedoData, albedo)
        XCTAssertEqual(parsed.normalData, normal)
    }

    func testPreview3DMetadataAcceptsOctaAtlasV1() {
        let meta = Preview3DMetadata(
            id: "car-imp",
            revision: 3,
            sha256: String(repeating: "a", count: 64),
            size: 240_000,
            triangles: 120_000,
            format: "octa_atlas_v1",
            gridSize: 8,
            cellPx: 256,
            hasNormals: true,
            fallbackGlb: Preview3DFallbackRef(sha256: String(repeating: "b", count: 64), size: 900_000, triangles: 12_000)
        )
        XCTAssertTrue(meta.isValid)
    }

    @MainActor
    func testRemoteTelemetryStoreDeduplicatesRevisionsAndPreviewReady() {
        let store = RemoteTelemetryStore.shared
        store.reset()
        var revChanges = 0
        var previewEvents = 0
        store.onWorkspaceRevisionChanged = { _ in revChanges += 1 }
        store.onPreviewReady = { _ in previewEvents += 1 }

        let sha = String(repeating: "c", count: 64)
        store.ingestPush(topic: "workspace_delta", payload: ["workspaceRev": "ep:1"])
        store.ingestPush(topic: "workspace_delta", payload: ["workspaceRev": "ep:1"])
        store.ingestPush(topic: "preview_ready", payload: [
            "previewReady": ["id": "m1", "sha256": sha, "format": "octa_atlas_v1", "size": 200_000, "revision": 1]
        ])
        store.ingestPush(topic: "preview_ready", payload: [
            "previewReady": ["id": "m1", "sha256": sha, "format": "octa_atlas_v1", "size": 200_000, "revision": 1]
        ])
        XCTAssertEqual(revChanges, 1)
        XCTAssertEqual(previewEvents, 1)
        store.reset()
    }
}
