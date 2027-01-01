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
    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    private enum PNGChunkEdit {
        case unchanged
        case replace([UInt8])
        case drop
    }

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
        var copyError: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &copyError) else {
            throw AssetError.unableToRemoveLocation
        }

        var stripped = output as Data
        if (type as String) == pngTypeIdentifier, let pngStripped = stripPNGLocation(stripped) {
            stripped = pngStripped
        }
        guard let checkSource = CGImageSourceCreateWithData(stripped as CFData, nil),
              CGImageSourceGetCount(checkSource) == imageCount,
              !hasImageLocation(checkSource) else {
            throw AssetError.unableToRemoveLocation
        }
        return stripped
    }

    private static func stripPNGLocation(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, Array(bytes[0..<8]) == pngSignature else { return nil }
        var output = Array(bytes[0..<8])
        var offset = 8
        while offset + 12 <= bytes.count {
            guard let lengthValue = readBE32(bytes, offset) else { return nil }
            let length = Int(lengthValue)
            guard offset + 12 + length <= bytes.count else { return nil }
            let typeBytes = Array(bytes[(offset + 4)..<(offset + 8)])
            let type = String(bytes: typeBytes, encoding: .ascii) ?? ""
            let payloadStart = offset + 8
            let payload = Array(bytes[payloadStart..<(payloadStart + length)])
            let chunkEnd = payloadStart + length + 4
            var replacement: [UInt8]?
            var drop = false
            if type == "eXIf" {
                if let stripped = stripEXIFLocation(payload), stripped != payload {
                    replacement = stripped
                }
            } else if type == "iTXt" {
                switch stripITXtXMPLocation(payload) {
                case .unchanged: break
                case .replace(let newPayload): replacement = newPayload
                case .drop: drop = true
                }
            }
            if drop {
                // The compressed XMP cannot be edited in place; dropping it removes the location.
            } else if let newPayload = replacement {
                appendBE32(&output, UInt32(newPayload.count))
                output.append(contentsOf: typeBytes)
                output.append(contentsOf: newPayload)
                appendBE32(&output, pngCRC(typeBytes + newPayload))
            } else {
                output.append(contentsOf: bytes[offset..<chunkEnd])
            }
            offset = chunkEnd
        }
        guard offset == bytes.count else { return nil }
        return Data(output)
    }

    private static func stripITXtXMPLocation(_ payload: [UInt8]) -> PNGChunkEdit {
        guard let keywordEnd = payload.firstIndex(of: 0) else { return .unchanged }
        let keyword = String(bytes: payload[0..<keywordEnd], encoding: .isoLatin1) ?? ""
        guard keyword == "XML:com.adobe.xmp" else { return .unchanged }
        let flagIndex = keywordEnd + 1
        guard flagIndex + 1 < payload.count else { return .unchanged }
        if payload[flagIndex] != 0 { return .drop }
        var cursor = flagIndex + 2
        guard cursor <= payload.count, let languageEnd = payload[cursor...].firstIndex(of: 0) else { return .unchanged }
        cursor = languageEnd + 1
        guard cursor <= payload.count, let translatedEnd = payload[cursor...].firstIndex(of: 0) else { return .unchanged }
        let textStart = translatedEnd + 1
        let xml = String(decoding: Data(payload[textStart...]), as: UTF8.self)
        let stripped = stripXMPLocation(xml)
        guard stripped != xml else { return .unchanged }
        var newPayload = Array(payload[0..<textStart])
        newPayload.append(contentsOf: Array(stripped.utf8))
        return .replace(newPayload)
    }

    private static func stripXMPLocation(_ xml: String) -> String {
        let patterns = [
            #"<([A-Za-z0-9_.:-]*GPS[A-Za-z0-9_.:-]*)\b[^>]*>.*?</\1\s*>"#,
            #"<[A-Za-z0-9_.:-]*GPS[A-Za-z0-9_.:-]*\b[^>]*/>"#,
            #"\s+[A-Za-z0-9_.:-]*GPS[A-Za-z0-9_.:-]*\s*=\s*(?:"[^"]*"|'[^']*')"#,
        ]
        var result = xml
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        return result
    }

    private static func stripEXIFLocation(_ payload: [UInt8]) -> [UInt8]? {
        if payload.count >= 6, Array(payload[0..<6]) == [0x45, 0x78, 0x69, 0x66, 0, 0] {
            guard let stripped = stripEXIFLocation(Array(payload.dropFirst(6))) else { return nil }
            return Array(payload[0..<6]) + stripped
        }
        guard payload.count >= 8 else { return nil }
        let little: Bool
        if payload[0] == 0x49 && payload[1] == 0x49 {
            little = true
        } else if payload[0] == 0x4D && payload[1] == 0x4D {
            little = false
        } else {
            return nil
        }
        guard readU16(payload, 2, little: little) == 42,
              let ifd0Value = readU32(payload, 4, little: little) else { return nil }
        let ifd0 = Int(ifd0Value)
        guard ifd0 >= 8 else { return nil }
        let exifIFD = ifdTagValueOffset(payload, ifdOffset: ifd0, tag: 0x8769, little: little)
        var mutable = payload
        var changed = false
        let removedFromIFD0 = removeIFDTag(&mutable, ifdOffset: ifd0, tag: 0x8825, little: little)
        if removedFromIFD0.removed {
            changed = true
            if let gpsOffset = removedFromIFD0.valueOffset {
                zeroTIFFIFD(&mutable, ifdOffset: gpsOffset, little: little)
            }
        }
        if let exifIFD {
            let removedFromExif = removeIFDTag(&mutable, ifdOffset: exifIFD, tag: 0x8825, little: little)
            if removedFromExif.removed {
                changed = true
                if let gpsOffset = removedFromExif.valueOffset {
                    zeroTIFFIFD(&mutable, ifdOffset: gpsOffset, little: little)
                }
            }
        }
        return changed ? mutable : payload
    }

    private static func ifdTagValueOffset(_ bytes: [UInt8], ifdOffset: Int, tag: UInt16, little: Bool) -> Int? {
        guard let countValue = readU16(bytes, ifdOffset, little: little) else { return nil }
        let count = Int(countValue)
        let entriesStart = ifdOffset + 2
        guard entriesStart + count * 12 + 4 <= bytes.count else { return nil }
        for index in 0..<count {
            let position = entriesStart + index * 12
            if readU16(bytes, position, little: little) == tag,
               let value = readU32(bytes, position + 8, little: little) {
                return Int(value)
            }
        }
        return nil
    }

    private static func removeIFDTag(_ bytes: inout [UInt8], ifdOffset: Int, tag: UInt16, little: Bool) -> (removed: Bool, valueOffset: Int?) {
        guard let countValue = readU16(bytes, ifdOffset, little: little) else { return (false, nil) }
        let count = Int(countValue)
        let entriesStart = ifdOffset + 2
        let nextOffsetPosition = entriesStart + count * 12
        guard count > 0, nextOffsetPosition + 4 <= bytes.count else { return (false, nil) }
        var kept: [[UInt8]] = []
        var valueOffset: Int?
        for index in 0..<count {
            let position = entriesStart + index * 12
            guard position + 12 <= bytes.count else { return (false, nil) }
            let entry = Array(bytes[position..<(position + 12)])
            if readU16(bytes, position, little: little) == tag {
                if valueOffset == nil,
                   readU16(bytes, position + 2, little: little) == 4,
                   readU32(bytes, position + 4, little: little) == 1,
                   let value = readU32(bytes, position + 8, little: little) {
                    valueOffset = Int(value)
                }
            } else {
                kept.append(entry)
            }
        }
        guard kept.count < count else { return (false, nil) }
        let nextBytes = Array(bytes[nextOffsetPosition..<(nextOffsetPosition + 4)])
        for (index, entry) in kept.enumerated() {
            let destination = entriesStart + index * 12
            bytes.replaceSubrange(destination..<(destination + 12), with: entry)
        }
        let newNextPosition = entriesStart + kept.count * 12
        bytes.replaceSubrange(newNextPosition..<(newNextPosition + 4), with: nextBytes)
        let zeroStart = newNextPosition + 4
        if zeroStart < nextOffsetPosition + 4 {
            for index in zeroStart..<(nextOffsetPosition + 4) { bytes[index] = 0 }
        }
        writeU16(&bytes, ifdOffset, UInt16(kept.count), little: little)
        return (true, valueOffset)
    }

    private static func zeroTIFFIFD(_ bytes: inout [UInt8], ifdOffset: Int, little: Bool) {
        guard ifdOffset >= 8, let countValue = readU16(bytes, ifdOffset, little: little) else { return }
        let count = Int(countValue)
        let entriesStart = ifdOffset + 2
        let end = entriesStart + count * 12 + 4
        guard end <= bytes.count else { return }
        var ranges: [(Int, Int)] = [(ifdOffset, end - ifdOffset)]
        for index in 0..<count {
            let position = entriesStart + index * 12
            guard let type = readU16(bytes, position + 2, little: little),
                  let componentCount = readU32(bytes, position + 4, little: little) else { continue }
            let unit = tiffTypeSize(type)
            guard unit > 0 else { continue }
            let (total, overflow) = unit.multipliedReportingOverflow(by: Int(componentCount))
            guard !overflow, total > 4,
                  let offsetValue = readU32(bytes, position + 8, little: little) else { continue }
            let valueOffset = Int(offsetValue)
            guard valueOffset >= 8, valueOffset + total <= bytes.count else { continue }
            ranges.append((valueOffset, total))
        }
        for (start, length) in ranges {
            for index in start..<(start + length) { bytes[index] = 0 }
        }
    }

    private static func tiffTypeSize(_ type: UInt16) -> Int {
        switch type {
        case 1, 2, 6, 7: return 1
        case 3, 8: return 2
        case 4, 9, 11, 13: return 4
        case 5, 10, 12: return 8
        default: return 0
        }
    }

    private static func readU16(_ bytes: [UInt8], _ offset: Int, little: Bool) -> UInt16? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        let first = UInt16(bytes[offset])
        let second = UInt16(bytes[offset + 1])
        return little ? (first | (second << 8)) : ((first << 8) | second)
    }

    private static func readU32(_ bytes: [UInt8], _ offset: Int, little: Bool) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        let b0 = UInt32(bytes[offset])
        let b1 = UInt32(bytes[offset + 1])
        let b2 = UInt32(bytes[offset + 2])
        let b3 = UInt32(bytes[offset + 3])
        return little
            ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
            : ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
    }

    private static func writeU16(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt16, little: Bool) {
        guard offset >= 0, offset + 2 <= bytes.count else { return }
        if little {
            bytes[offset] = UInt8(value & 0xFF)
            bytes[offset + 1] = UInt8(value >> 8)
        } else {
            bytes[offset] = UInt8(value >> 8)
            bytes[offset + 1] = UInt8(value & 0xFF)
        }
    }

    private static func readBE32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    private static func appendBE32(_ bytes: inout [UInt8], _ value: UInt32) {
        bytes.append(UInt8((value >> 24) & 0xFF))
        bytes.append(UInt8((value >> 16) & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8(value & 0xFF))
    }

    private static func pngCRC(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}
