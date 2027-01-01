import Foundation
import ImageIO

public struct MarkdownAssetStore {
    public struct ImportedAsset: Sendable {
        public let relativePath: String
        public let fileURL: URL
        public let markdown: String

        public init(relativePath: String, fileURL: URL, markdown: String) {
            self.relativePath = relativePath
            self.fileURL = fileURL
            self.markdown = markdown
        }
    }

    public enum AssetError: Error, Equatable {
        case unsavedDocument
        case invalidDocumentURL
        case invalidImage
        case imageTooLarge
        case invalidFileExtension
        case unsafeAssetDirectory
        case unableToCreateAsset
        case unableToRemoveLocation
    }

    public static let defaultMaximumImageBytes = 25 * 1024 * 1024
    private static let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "tif", "tiff", "heic", "webp"]
    private static let pngTypeIdentifier = "public.png"

    private let maximumImageBytes: Int
    private let fileManager: FileManager

    public init(maximumImageBytes: Int = MarkdownAssetStore.defaultMaximumImageBytes, fileManager: FileManager = .default) {
        self.maximumImageBytes = maximumImageBytes
        self.fileManager = fileManager
    }

    public func importImage(data: Data, fileExtension: String, documentURL: URL?) throws -> ImportedAsset {
        guard let documentURL else { throw AssetError.unsavedDocument }
        try validateDocumentURL(documentURL)
        guard data.count <= maximumImageBytes else { throw AssetError.imageTooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw AssetError.invalidImage
        }
        let ext = fileExtension.hasPrefix(".") ? String(fileExtension.dropFirst()) : fileExtension
        guard !ext.isEmpty, ext.count <= 16, ext.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }),
              Self.allowedExtensions.contains(ext.lowercased()) else {
            throw AssetError.invalidFileExtension
        }

        let imageData = Self.hasImageLocation(source) ? try Self.removingImageLocation(from: data, source: source) : data

        let assetsDirectory = documentURL.deletingLastPathComponent()
            .appendingPathComponent(documentURL.deletingPathExtension().lastPathComponent + ".assets", isDirectory: true)
        try createSafeAssetDirectory(assetsDirectory)

        let stem = safeStem(documentURL.lastPathComponent)
        var index = 1
        while index < Int.max {
            let candidateName = index == 1 ? "\(stem)-image.\(ext.lowercased())" : "\(stem)-image-\(index).\(ext.lowercased())"
            let destination = assetsDirectory.appendingPathComponent(candidateName, isDirectory: false)
            do {
                try imageData.write(to: destination, options: .withoutOverwriting)
                let relativePath = assetsDirectory.lastPathComponent + "/" + candidateName
                let encodedPath = encodeMarkdownPath(relativePath)
                return ImportedAsset(relativePath: relativePath, fileURL: destination, markdown: "![](\(encodedPath))")
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                index += 1
            } catch {
                throw AssetError.unableToCreateAsset
            }
        }
        throw AssetError.unableToCreateAsset
    }

    public func importImage(at sourceURL: URL, documentURL: URL?) throws -> ImportedAsset {
        guard sourceURL.isFileURL else { throw AssetError.invalidDocumentURL }
        let data: Data
        do { data = try Data(contentsOf: sourceURL, options: [.mappedIfSafe]) }
        catch { throw AssetError.invalidImage }
        return try importImage(data: data, fileExtension: sourceURL.pathExtension, documentURL: documentURL)
    }

    public func resolveImagePath(_ path: String, documentURL: URL?) -> URL? {
        guard let documentURL, (try? validateDocumentURL(documentURL)) != nil,
              !path.isEmpty, !path.contains("?") && !path.contains("#"),
              !path.unicodeScalars.contains(where: { $0.value == 0 }),
              let decoded = path.removingPercentEncoding, !decoded.isEmpty,
              !decoded.unicodeScalars.contains(where: { $0.value == 0 }) else { return nil }
        if let url = URL(string: path), let scheme = url.scheme {
            guard scheme.lowercased() == "file", url.isFileURL else { return nil }
            return url.standardizedFileURL
        }
        // Encoded URL schemes must not become a way to import or resolve remote content.
        if decoded.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) != nil { return nil }
        guard !decoded.hasPrefix("//") else { return nil }
        return URL(fileURLWithPath: decoded, relativeTo: documentURL.deletingLastPathComponent()).standardizedFileURL
    }

    private func encodeMarkdownPath(_ path: String) -> String {
        let safeCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")
        return path.addingPercentEncoding(withAllowedCharacters: safeCharacters) ?? path
    }

    private func validateDocumentURL(_ url: URL) throws {
        guard url.isFileURL, url.scheme?.lowercased() == "file", !url.path.isEmpty else {
            throw AssetError.invalidDocumentURL
        }
    }

    private func createSafeAssetDirectory(_ url: URL) throws {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values?.isSymbolicLink != true, values?.isDirectory == true else { throw AssetError.unsafeAssetDirectory }
        } else {
            do { try fileManager.createDirectory(at: url, withIntermediateDirectories: false) }
            catch { throw AssetError.unableToCreateAsset }
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values?.isSymbolicLink != true, values?.isDirectory == true else { throw AssetError.unsafeAssetDirectory }
        }
    }

    private func safeStem(_ filename: String) -> String {
        let stem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        let cleaned = String(stem.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? Character($0) : "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cleaned.isEmpty ? "image" : cleaned
    }

    private static func hasImageLocation(_ source: CGImageSource) -> Bool {
        let count = CGImageSourceGetCount(source)
        for index in 0..<count {
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
               properties[kCGImagePropertyGPSDictionary as String] != nil {
                return true
            }
            if let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil),
               metadataHasGPSTags(metadata) {
                return true
            }
        }
        return false
    }

    private static func metadataHasGPSTags(_ metadata: CGImageMetadata) -> Bool {
        var found = false
        let options = [kCGImageMetadataEnumerateRecursively as String: true] as CFDictionary
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, options) { path, _ in
            if (path as String).contains("GPS") {
                found = true
                return false
            }
            return true
        }
        return found
    }

    private static func gpsTagPaths(in metadata: CGImageMetadata) -> [String] {
        var paths: [String] = []
        let options = [kCGImageMetadataEnumerateRecursively as String: true] as CFDictionary
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, options) { path, _ in
            let pathString = path as String
            if pathString.contains("GPS") {
                paths.append(pathString)
            }
            return true
        }
        return paths
    }

    private static func firstMetadata(of source: CGImageSource) -> CGImageMetadata? {
        for index in 0..<CGImageSourceGetCount(source) {
            if let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil) {
                return metadata
            }
        }
        return nil
    }

    private static func removingImageLocation(from data: Data, source: CGImageSource) throws -> Data {
        guard let type = CGImageSourceGetType(source) else { throw AssetError.unableToRemoveLocation }
        let imageCount = CGImageSourceGetCount(source)
        let stripped: Data
        if (type as String) == pngTypeIdentifier {
            guard let pngStripped = PNGLocation.removingLocation(from: data) else {
                throw AssetError.unableToRemoveLocation
            }
            stripped = pngStripped
        } else {
            guard let metadata = firstMetadata(of: source),
                  let mutableMetadata = CGImageMetadataCreateMutableCopy(metadata) else {
                throw AssetError.unableToRemoveLocation
            }
            for path in gpsTagPaths(in: metadata) {
                _ = CGImageMetadataRemoveTagWithPath(mutableMetadata, nil, path as CFString)
            }

            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, type, imageCount, nil) else {
                throw AssetError.unableToRemoveLocation
            }
            let options: [String: Any] = [
                kCGImageDestinationMetadata as String: mutableMetadata,
                kCGImageDestinationMergeMetadata as String: false,
            ]
            guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) else {
                throw AssetError.unableToRemoveLocation
            }
            stripped = output as Data
        }
        guard let checkSource = CGImageSourceCreateWithData(stripped as CFData, nil),
              CGImageSourceGetCount(checkSource) == imageCount,
              !hasImageLocation(checkSource) else {
            throw AssetError.unableToRemoveLocation
        }
        return stripped
    }
}
