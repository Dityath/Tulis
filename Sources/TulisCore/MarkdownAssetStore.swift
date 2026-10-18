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
    }

    public static let defaultMaximumImageBytes = 25 * 1024 * 1024
    private static let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "tif", "tiff", "heic", "webp"]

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

        let assetsDirectory = documentURL.deletingLastPathComponent()
            .appendingPathComponent(documentURL.deletingPathExtension().lastPathComponent + ".assets", isDirectory: true)
        try createSafeAssetDirectory(assetsDirectory)

        let stem = safeStem(documentURL.lastPathComponent)
        var index = 1
        while index < Int.max {
            let candidateName = index == 1 ? "\(stem)-image.\(ext.lowercased())" : "\(stem)-image-\(index).\(ext.lowercased())"
            let destination = assetsDirectory.appendingPathComponent(candidateName, isDirectory: false)
            do {
                try data.write(to: destination, options: .withoutOverwriting)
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
}
