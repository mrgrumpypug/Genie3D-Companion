import Foundation
import ImageIO
import CoreImage
import UIKit
import UniformTypeIdentifiers

public enum UploadQualityMode: String, Codable, CaseIterable, Sendable {
    case compressed
    case original

    public var displayName: String {
        switch self {
        case .compressed: return "Compressed (1600px)"
        case .original: return "Original Quality"
        }
    }

    public var detailDescription: String {
        switch self {
        case .compressed:
            return "Resizes to max 1600px, bakes EXIF orientation, and encodes JPEG at 82% quality for fast tunnel transfers."
        case .original:
            return "Sends full-resolution original bytes (HEIC converted to 95% JPEG). Uses significantly more bandwidth."
        }
    }
}

public enum UploadQualityPreferences {
    public static let userDefaultsKey = "genie.upload_quality_mode"

    public static func currentMode(userDefaults: UserDefaults = .standard) -> UploadQualityMode {
        guard let raw = userDefaults.string(forKey: userDefaultsKey),
              let mode = UploadQualityMode(rawValue: raw) else {
            return .compressed
        }
        return mode
    }

    public static func setMode(_ mode: UploadQualityMode, userDefaults: UserDefaults = .standard) {
        userDefaults.set(mode.rawValue, forKey: userDefaultsKey)
    }
}

public struct UploadImageMetadata: Codable, Equatable, Sendable {
    public let uploadMode: UploadQualityMode
    public let originalWidth: Int
    public let originalHeight: Int
    public let originalBytes: Int
    public let encodedWidth: Int
    public let encodedHeight: Int
    public let encodedBytes: Int
    public let exifBaked: Bool

    public init(
        uploadMode: UploadQualityMode,
        originalWidth: Int,
        originalHeight: Int,
        originalBytes: Int,
        encodedWidth: Int,
        encodedHeight: Int,
        encodedBytes: Int,
        exifBaked: Bool
    ) {
        self.uploadMode = uploadMode
        self.originalWidth = max(0, originalWidth)
        self.originalHeight = max(0, originalHeight)
        self.originalBytes = max(0, originalBytes)
        self.encodedWidth = max(0, encodedWidth)
        self.encodedHeight = max(0, encodedHeight)
        self.encodedBytes = max(0, encodedBytes)
        self.exifBaked = exifBaked
    }

    public var bytesSavedPercent: Int {
        guard originalBytes > 0, encodedBytes < originalBytes else { return 0 }
        return Int(round((Double(originalBytes - encodedBytes) / Double(originalBytes)) * 100.0))
    }

    public func dictionaryRepresentation() -> [String: Any] {
        [
            "uploadMode": uploadMode.rawValue,
            "originalWidth": originalWidth,
            "originalHeight": originalHeight,
            "originalBytes": originalBytes,
            "encodedWidth": encodedWidth,
            "encodedHeight": encodedHeight,
            "encodedBytes": encodedBytes,
            "exifBaked": exifBaked
        ]
    }
}

public struct PreparedUploadImage: Equatable, Sendable {
    public let data: Data
    public let fileExtension: String
    public let mimeType: String
    public let metadata: UploadImageMetadata

    public init(data: Data, fileExtension: String, mimeType: String, metadata: UploadImageMetadata) {
        self.data = data
        self.fileExtension = fileExtension
        self.mimeType = mimeType
        self.metadata = metadata
    }
}

public enum ImageCompressor {
    public static let defaultMaxEdge = 1600
    public static let defaultJpegQuality: CGFloat = 0.82
    public static let originalHeicQuality: CGFloat = 0.95
    public static let maxUploadBytes = 32 * 1024 * 1024
    public static let passthroughJpegCeilingBytes = 250 * 1024

    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    private enum DetectedFormat {
        case jpeg
        case png
        case webp
        case other

        var fileExtension: String {
            switch self {
            case .jpeg: return "jpg"
            case .png: return "png"
            case .webp: return "webp"
            case .other: return "jpg"
            }
        }

        var mimeType: String {
            switch self {
            case .jpeg: return "image/jpeg"
            case .png: return "image/png"
            case .webp: return "image/webp"
            case .other: return "image/jpeg"
            }
        }
    }

    public static func prepareImageData(
        _ data: Data,
        mode: UploadQualityMode = UploadQualityPreferences.currentMode(),
        maxEdge: Int = defaultMaxEdge,
        jpegQuality: CGFloat = defaultJpegQuality
    ) throws -> PreparedUploadImage {
        guard !data.isEmpty, data.count <= maxUploadBytes else {
            throw error("Choose images up to 32 MiB.")
        }

        let detected = detectFormat(data)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw error("Could not decode image data.")
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let rawWidth = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let rawHeight = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let orientationRaw = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let swapsAxes = (5...8).contains(orientationRaw)
        let orientedWidth = swapsAxes ? rawHeight : rawWidth
        let orientedHeight = swapsAxes ? rawWidth : rawHeight

        guard orientedWidth > 0, orientedHeight > 0 else {
            throw error("Image dimensions are invalid.")
        }

        if mode == .original {
            switch detected {
            case .jpeg, .png, .webp:
                let metadata = UploadImageMetadata(
                    uploadMode: .original,
                    originalWidth: orientedWidth,
                    originalHeight: orientedHeight,
                    originalBytes: data.count,
                    encodedWidth: orientedWidth,
                    encodedHeight: orientedHeight,
                    encodedBytes: data.count,
                    exifBaked: orientationRaw == 1
                )
                return PreparedUploadImage(
                    data: data,
                    fileExtension: detected.fileExtension,
                    mimeType: detected.mimeType,
                    metadata: metadata
                )
            case .other:
                let fullEdge = max(orientedWidth, orientedHeight)
                let encoded = try encodeUprightJPEG(
                    source: source,
                    maxPixelSize: fullEdge,
                    quality: originalHeicQuality,
                    fallbackData: data
                )
                let metadata = UploadImageMetadata(
                    uploadMode: .original,
                    originalWidth: orientedWidth,
                    originalHeight: orientedHeight,
                    originalBytes: data.count,
                    encodedWidth: encoded.width,
                    encodedHeight: encoded.height,
                    encodedBytes: encoded.data.count,
                    exifBaked: true
                )
                return PreparedUploadImage(
                    data: encoded.data,
                    fileExtension: "jpg",
                    mimeType: "image/jpeg",
                    metadata: metadata
                )
            }
        }

        // Default `.compressed` path:
        // Fast pass-through only if already upright JPEG within maxEdge and <= 250 KiB.
        if detected == .jpeg,
           orientationRaw == 1,
           max(orientedWidth, orientedHeight) <= maxEdge,
           data.count <= passthroughJpegCeilingBytes {
            let metadata = UploadImageMetadata(
                uploadMode: .compressed,
                originalWidth: orientedWidth,
                originalHeight: orientedHeight,
                originalBytes: data.count,
                encodedWidth: orientedWidth,
                encodedHeight: orientedHeight,
                encodedBytes: data.count,
                exifBaked: true
            )
            return PreparedUploadImage(
                data: data,
                fileExtension: "jpg",
                mimeType: "image/jpeg",
                metadata: metadata
            )
        }

        // Never upscale images whose longest edge is already <= maxEdge.
        let targetMaxEdge = min(max(orientedWidth, orientedHeight), max(1, maxEdge))
        let encoded = try encodeUprightJPEG(
            source: source,
            maxPixelSize: targetMaxEdge,
            quality: jpegQuality,
            fallbackData: data
        )

        let metadata = UploadImageMetadata(
            uploadMode: .compressed,
            originalWidth: orientedWidth,
            originalHeight: orientedHeight,
            originalBytes: data.count,
            encodedWidth: encoded.width,
            encodedHeight: encoded.height,
            encodedBytes: encoded.data.count,
            exifBaked: true
        )
        return PreparedUploadImage(
            data: encoded.data,
            fileExtension: "jpg",
            mimeType: "image/jpeg",
            metadata: metadata
        )
    }

    public static func prepareARPixelBuffer(
        _ pixelBuffer: CVPixelBuffer,
        mode: UploadQualityMode = UploadQualityPreferences.currentMode(),
        maxEdge: Int = defaultMaxEdge,
        jpegQuality: CGFloat = defaultJpegQuality
    ) throws -> PreparedUploadImage {
        let origWidth = CVPixelBufferGetWidth(pixelBuffer)
        let origHeight = CVPixelBufferGetHeight(pixelBuffer)
        guard origWidth > 0, origHeight > 0 else {
            throw error("Captured frame dimensions are invalid.")
        }

        let originalBytes = CVPixelBufferGetDataSize(pixelBuffer)
        var ciImage = CIImage(cvPixelBuffer: pixelBuffer)

        if mode == .compressed {
            let clampedMaxEdge = max(1, maxEdge)
            let longest = max(origWidth, origHeight)
            if longest > clampedMaxEdge {
                let scale = Double(clampedMaxEdge) / Double(longest)
                if let lanczos = CIFilter(name: "CILanczosScaleTransform") {
                    lanczos.setValue(ciImage, forKey: kCIInputImageKey)
                    lanczos.setValue(scale, forKey: kCIInputScaleKey)
                    lanczos.setValue(1.0, forKey: kCIInputAspectRatioKey)
                    if let output = lanczos.outputImage {
                        ciImage = output
                    }
                } else {
                    ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                }
            }
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw error("Could not allocate sRGB color space.")
        }

        let quality = mode == .original ? originalHeicQuality : jpegQuality
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality
        ]
        guard let jpegData = sharedCIContext.jpegRepresentation(of: ciImage, colorSpace: colorSpace, options: options),
              !jpegData.isEmpty,
              jpegData.count <= maxUploadBytes else {
            throw error("Could not encode captured frame.")
        }

        let encodedDims = readDimensions(from: jpegData) ?? (
            width: Int(ciImage.extent.width.rounded()),
            height: Int(ciImage.extent.height.rounded())
        )

        let metadata = UploadImageMetadata(
            uploadMode: mode,
            originalWidth: origWidth,
            originalHeight: origHeight,
            originalBytes: originalBytes,
            encodedWidth: encodedDims.width,
            encodedHeight: encodedDims.height,
            encodedBytes: jpegData.count,
            exifBaked: true
        )
        return PreparedUploadImage(
            data: jpegData,
            fileExtension: "jpg",
            mimeType: "image/jpeg",
            metadata: metadata
        )
    }

    private static func encodeUprightJPEG(
        source: CGImageSource,
        maxPixelSize: Int,
        quality: CGFloat,
        fallbackData: Data
    ) throws -> (data: Data, width: Int, height: Int) {
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize)
        ]

        let cgImage: CGImage
        if let created = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            cgImage = created
        } else if let uiImage = UIImage(data: fallbackData) {
            let renderer = UIGraphicsImageRenderer(size: fitSize(uiImage.size, maxEdge: CGFloat(maxPixelSize)))
            let drawn = renderer.image { _ in
                uiImage.draw(in: CGRect(origin: .zero, size: fitSize(uiImage.size, maxEdge: CGFloat(maxPixelSize))))
            }
            guard let drawnCG = drawn.cgImage else {
                throw error("Could not normalize image.")
            }
            cgImage = drawnCG
        } else {
            throw error("Could not process image.")
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw error("Could not initialize JPEG encoder.")
        }

        let destinationProperties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyOrientation: 1
        ]
        CGImageDestinationAddImage(destination, cgImage, destinationProperties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw error("Could not finalize compressed JPEG.")
        }

        let encodedData = output as Data
        guard !encodedData.isEmpty, encodedData.count <= maxUploadBytes else {
            throw error("Encoded image exceeds 32 MiB.")
        }

        let actualDims = readDimensions(from: encodedData) ?? (width: cgImage.width, height: cgImage.height)
        return (encodedData, actualDims.width, actualDims.height)
    }

    private static func readDimensions(from data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              w > 0, h > 0 else {
            return nil
        }
        return (w, h)
    }

    private static func fitSize(_ size: CGSize, maxEdge: CGFloat) -> CGSize {
        let clampedMaxEdge = max(1, maxEdge)
        let longest = max(size.width, size.height)
        guard longest > clampedMaxEdge, longest > 0 else {
            return CGSize(
                width: max(1, Int(floor(size.width))),
                height: max(1, Int(floor(size.height)))
            )
        }
        let ratio = clampedMaxEdge / longest
        return CGSize(
            width: max(1, Int(floor(size.width * ratio))),
            height: max(1, Int(floor(size.height * ratio)))
        )
    }

    private static func detectFormat(_ data: Data) -> DetectedFormat {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0xFF, 0xD8]) {
            return .jpeg
        }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return .png
        }
        if bytes.count >= 12,
           String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
           String(bytes: bytes[8..<12], encoding: .ascii) == "WEBP" {
            return .webp
        }
        return .other
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "GenieImageCompressor", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
