import Foundation

enum CompanionPhotoImport {
    static func prepare(
        _ data: Data,
        mode: UploadQualityMode = UploadQualityPreferences.currentMode()
    ) throws -> (url: URL, name: String, uploadMetadata: UploadImageMetadata) {
        let prepared = try ImageCompressor.prepareImageData(data, mode: mode)
        let name = "gallery-\(UUID().uuidString).\(prepared.fileExtension)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try prepared.data.write(to: url, options: .atomic)
        return (url, name, prepared.metadata)
    }
}
