import Foundation
import UIKit

// Preserve supported image bytes. HEIC/other picker formats use the existing JPEG fallback.
enum CompanionPhotoImport {
    static func prepare(_ data: Data) throws -> (url: URL, name: String) {
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024 else { throw failure() }
        let bytes = [UInt8](data.prefix(12))
        let extensionName: String
        let payload: Data
        if bytes.starts(with: [0xff, 0xd8]) { extensionName = "jpg"; payload = data }
        else if bytes.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) { extensionName = "png"; payload = data }
        else if bytes.count >= 12, String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF", String(bytes: bytes[8..<12], encoding: .ascii) == "WEBP" { extensionName = "webp"; payload = data }
        else {
            guard let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.95), jpeg.count <= 32 * 1024 * 1024 else { throw failure() }
            extensionName = "jpg"; payload = jpeg
        }
        let name = "gallery-\(UUID().uuidString).\(extensionName)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try payload.write(to: url, options: .atomic)
        return (url, name)
    }
    private static func failure() -> NSError { NSError(domain: "GeniePhotoImport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Choose images up to 32 MiB."]) }
}
