import Foundation
import UIKit

public struct StagedCaptureFrame: Identifiable, Sendable {
    public let id: String
    public let fileURL: URL
    public let filename: String
    public let passLabel: String
    public let metadata: CapturedFrameMetadata
    public let uploadMetadata: UploadImageMetadata
    public let capturedAt: Date

    public init(
        id: String = UUID().uuidString,
        fileURL: URL,
        filename: String,
        passLabel: String,
        metadata: CapturedFrameMetadata,
        uploadMetadata: UploadImageMetadata,
        capturedAt: Date = Date()
    ) {
        self.id = id
        self.fileURL = fileURL
        self.filename = filename
        self.passLabel = passLabel
        self.metadata = metadata
        self.uploadMetadata = uploadMetadata
        self.capturedAt = capturedAt
    }
}

@MainActor
public final class CaptureSessionModel: ObservableObject {
    public static let shared = CaptureSessionModel()

    @Published public private(set) var stagedFrames: [StagedCaptureFrame] = []
    @Published public private(set) var lastStatusMessage: String?

    private var nextFrameNumber: Int = 0

    public init() {}

    public func reserveNextFrameNumber() -> Int {
        nextFrameNumber += 1
        return nextFrameNumber
    }

    public func addStagedFrame(_ frame: StagedCaptureFrame) {
        stagedFrames.append(frame)
        lastStatusMessage = nil
    }

    public func removeFrame(id: String) {
        guard let index = stagedFrames.firstIndex(where: { $0.id == id }) else { return }
        let removed = stagedFrames.remove(at: index)
        removeTemporaryFileIfOwned(removed.fileURL)
        if stagedFrames.isEmpty {
            nextFrameNumber = 0
        }
    }

    public func discardAll() {
        for frame in stagedFrames {
            removeTemporaryFileIfOwned(frame.fileURL)
        }
        stagedFrames.removeAll()
        nextFrameNumber = 0
        lastStatusMessage = nil
    }

    @discardableResult
    public func sendAll(to networkService: NetworkService = .shared) -> Int {
        guard !stagedFrames.isEmpty else { return 0 }
        let frames = stagedFrames
        for frame in frames {
            networkService.enqueuePhoto(
                fileURL: frame.fileURL,
                filename: frame.filename,
                metadata: frame.metadata,
                uploadMetadata: frame.uploadMetadata
            )
        }
        stagedFrames.removeAll()
        nextFrameNumber = 0
        let count = frames.count
        lastStatusMessage = "Sent \(count) \(count == 1 ? "photo" : "photos") to queue"
        return count
    }

    public func clearStatusMessage() {
        lastStatusMessage = nil
    }

    private func removeTemporaryFileIfOwned(_ url: URL) {
        let tempPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        guard filePath.hasPrefix(tempPath) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    #if DEBUG
    public func seedDebugStagedFramesForUITests() {
        guard stagedFrames.isEmpty else { return }
        let tempDir = FileManager.default.temporaryDirectory
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
        let jpegData = renderer.jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor(hex: 0x3B82F6).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }

        for index in 1...2 {
            let filename = "orbit-fixture-\(index).jpg"
            let url = tempDir.appendingPathComponent(filename)
            try? jpegData.write(to: url, options: .atomic)
            let uploadMeta = UploadImageMetadata(
                uploadMode: .compressed,
                originalWidth: 4032,
                originalHeight: 3024,
                originalBytes: 4_200_000,
                encodedWidth: 1600,
                encodedHeight: 1200,
                encodedBytes: max(1, jpegData.count),
                exifBaked: true
            )
            let captureMeta = CapturedFrameMetadata(
                filename: filename,
                checksumSha256: "",
                width: uploadMeta.encodedWidth,
                height: uploadMeta.encodedHeight,
                uploadMode: uploadMeta.uploadMode,
                originalWidth: uploadMeta.originalWidth,
                originalHeight: uploadMeta.originalHeight,
                originalBytes: uploadMeta.originalBytes,
                encodedBytes: uploadMeta.encodedBytes,
                exifBaked: uploadMeta.exifBaked
            )
            stagedFrames.append(
                StagedCaptureFrame(
                    id: "capture-fixture-\(index)",
                    fileURL: url,
                    filename: filename,
                    passLabel: "Eye Level",
                    metadata: captureMeta,
                    uploadMetadata: uploadMeta
                )
            )
        }
        nextFrameNumber = stagedFrames.count
    }
    #endif
}
