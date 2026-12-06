import Foundation
import CryptoKit

public actor Preview3DCache {
    public static let shared = Preview3DCache()

    public struct ManifestEntry: Codable, Equatable, Sendable {
        public let sha256: String
        public let id: String
        public let size: Int
        public let triangles: Int
        public var lastAccessedAt: TimeInterval
    }

    private struct CacheManifest: Codable {
        var entries: [String: ManifestEntry] = [:]
    }

    private let directory: URL
    private let manifestURL: URL
    private let maxEntries: Int
    private let maxBytes: Int
    private var manifest: CacheManifest
    private var inFlight: [String: Task<URL, Error>] = [:]

    public init(
        directory: URL? = nil,
        maxEntries: Int = 32,
        maxBytes: Int = 64 * 1024 * 1024
    ) {
        let resolvedDir = directory ?? FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Preview3D", isDirectory: true)
        self.directory = resolvedDir
        self.manifestURL = resolvedDir.appendingPathComponent("manifest.json", isDirectory: false)
        self.maxEntries = max(1, maxEntries)
        self.maxBytes = max(1, maxBytes)
        self.manifest = Self.loadManifest(from: manifestURL)
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public func cachedURLIfValid(sha256: String, expectedSize: Int? = nil, format: String = "glb") -> URL? {
        guard Self.isValidSha256(sha256) else { return nil }
        let fileURL = fileURL(for: sha256, format: format)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            if manifest.entries.removeValue(forKey: sha256) != nil {
                saveManifest()
            }
            return nil
        }

        guard let data = try? Data(contentsOf: fileURL),
              data.count <= WorkspaceProtocolLimits.preview3DMaxBytes,
              expectedSize == nil || data.count == expectedSize,
              Self.sha256Hex(data) == sha256 else {
            try? FileManager.default.removeItem(at: fileURL)
            manifest.entries.removeValue(forKey: sha256)
            saveManifest()
            return nil
        }

        if var entry = manifest.entries[sha256] {
            entry.lastAccessedAt = Date().timeIntervalSince1970
            manifest.entries[sha256] = entry
        } else {
            manifest.entries[sha256] = ManifestEntry(
                sha256: sha256,
                id: sha256,
                size: data.count,
                triangles: 0,
                lastAccessedAt: Date().timeIntervalSince1970
            )
        }
        saveManifest()
        return fileURL
    }

    @discardableResult
    public func store(data: Data, metadata: Preview3DMetadata) throws -> URL {
        guard metadata.isValid else {
            throw cacheError("Invalid 3D preview metadata.")
        }
        guard data.count == metadata.size, data.count <= WorkspaceProtocolLimits.preview3DMaxBytes else {
            throw cacheError("3D preview payload size mismatch.")
        }
        guard Self.sha256Hex(data) == metadata.sha256 else {
            throw cacheError("3D preview checksum did not match.")
        }

        try ensureDirectory()
        let destination = fileURL(for: metadata.sha256, format: metadata.format)
        try data.write(to: destination, options: .atomic)

        manifest.entries[metadata.sha256] = ManifestEntry(
            sha256: metadata.sha256,
            id: metadata.id,
            size: data.count,
            triangles: metadata.triangles,
            lastAccessedAt: Date().timeIntervalSince1970
        )
        evictLRUIfNeeded(protecting: metadata.sha256)
        saveManifest()
        return destination
    }

    public func resolvePreview(
        metadata: Preview3DMetadata,
        fetcher: @escaping @Sendable (Preview3DMetadata) async throws -> Data
    ) async throws -> (url: URL, fromCache: Bool) {
        guard metadata.isValid else {
            throw cacheError("Invalid 3D preview metadata.")
        }

        if let hit = cachedURLIfValid(sha256: metadata.sha256, expectedSize: metadata.size, format: metadata.format) {
            return (hit, true)
        }

        if let existingTask = inFlight[metadata.sha256] {
            let url = try await existingTask.value
            return (url, false)
        }

        let task = Task<URL, Error> { [self] in
            let data = try await fetcher(metadata)
            return try self.store(data: data, metadata: metadata)
        }
        inFlight[metadata.sha256] = task
        defer { inFlight.removeValue(forKey: metadata.sha256) }
        let url = try await task.value
        return (url, false)
    }

    public func stats() -> (entryCount: Int, totalBytes: Int) {
        let total = manifest.entries.values.reduce(0) { $0 + $1.size }
        return (manifest.entries.count, total)
    }

    public func clear() {
        manifest.entries.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    public func prefetch(
        metadata: Preview3DMetadata,
        fetcher: @escaping @Sendable (Preview3DMetadata) async throws -> Data
    ) {
        Task {
            _ = try? await resolvePreview(metadata: metadata, fetcher: fetcher)
        }
    }

    private func fileURL(for sha256: String, format: String = "glb") -> URL {
        let ext = format == "octa_atlas_v1" ? "goct" : "glb"
        return directory.appendingPathComponent("\(sha256).\(ext)", isDirectory: false)
    }

    private func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func evictLRUIfNeeded(protecting protectedSha: String) {
        var totalBytes = manifest.entries.values.reduce(0) { $0 + $1.size }
        guard manifest.entries.count > maxEntries || totalBytes > maxBytes else { return }

        let sorted = manifest.entries.values.sorted { $0.lastAccessedAt < $1.lastAccessedAt }
        for entry in sorted {
            if manifest.entries.count <= maxEntries && totalBytes <= maxBytes {
                break
            }
            if entry.sha256 == protectedSha && manifest.entries.count > 1 {
                continue
            }
            manifest.entries.removeValue(forKey: entry.sha256)
            totalBytes -= entry.size
            try? FileManager.default.removeItem(at: fileURL(for: entry.sha256, format: "glb"))
            try? FileManager.default.removeItem(at: fileURL(for: entry.sha256, format: "goct"))
        }
    }

    private func saveManifest() {
        guard (try? ensureDirectory()) != nil,
              let encoded = try? JSONEncoder().encode(manifest) else { return }
        try? encoded.write(to: manifestURL, options: .atomic)
    }

    private static func loadManifest(from url: URL) -> CacheManifest {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CacheManifest.self, from: data) else {
            return CacheManifest()
        }
        return decoded
    }

    private static func isValidSha256(_ value: String) -> Bool {
        value.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil
    }

    private func cacheError(_ message: String) -> NSError {
        NSError(domain: "GeniePreview3DCache", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
