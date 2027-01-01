import CoreGraphics
import Foundation
import ImageIO
import Testing
import TulisCore

enum PhotoImportEntry: String, CaseIterable, Sendable {
    case data
    case file
}

enum PhotoFormat: String, Sendable {
    case jpeg
    case heic
    case png

    var typeIdentifier: String { "public.\(rawValue)" }
    var fileExtension: String { self == .jpeg ? "jpg" : rawValue }

    /// HEIC needs an HEVC encoder, which not every Mac has; the others are always covered.
    static var writable: [PhotoFormat] {
        let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return identifiers.contains(PhotoFormat.heic.typeIdentifier) ? [.jpeg, .png, .heic] : [.jpeg, .png]
    }
}

private enum PhotoFixture {
    static let width = 16
    static let height = 12
    static let orientation = 6
    static let captureDate = "2026:12:31 09:41:00"
    static let xmpWithLocation = """
    <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF \
    xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" \
    xmlns:exif="http://ns.adobe.com/exif/1.0/" exif:GPSLatitude="48,51.504N" exif:GPSLongitude="2,17.67E" \
    exif:GPSAltitude="35/1" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="4"/></rdf:RDF></x:xmpmeta><?xpacket end="w"?>
    """

    /// Distinct pixels in Display P3, so a dropped colour profile or a rotation changes the decoded result.
    static func image() throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for y in 0..<height {
            for x in 0..<width {
                context.setFillColor(red: CGFloat(x) / CGFloat(width), green: CGFloat(y) / CGFloat(height), blue: 0.5, alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return try #require(context.makeImage())
    }

    static func photo(_ format: PhotoFormat, withLocation: Bool) throws -> Data {
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output as CFMutableData, format.typeIdentifier as CFString, 1, nil))
        var properties: [String: Any] = [
            kCGImagePropertyOrientation as String: orientation,
            kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifDateTimeOriginal as String: captureDate],
            kCGImageDestinationLossyCompressionQuality as String: 0.9,
        ]
        if withLocation {
            properties[kCGImagePropertyGPSDictionary as String] = [
                kCGImagePropertyGPSLatitude as String: 48.8584,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 2.2945,
                kCGImagePropertyGPSLongitudeRef as String: "E",
                kCGImagePropertyGPSAltitude as String: 35.0,
            ]
        }
        let pixels = try image()
        CGImageDestinationAddImage(destination, pixels, properties as CFDictionary)
        try #require(CGImageDestinationFinalize(destination), "ImageIO could not write the \(format) fixture")
        var data = output as Data
        if withLocation, format == .jpeg {
            data = try insertingXMP(xmpWithLocation, into: data)
        }
        let written = try ImageFacts(data)
        try #require(written.width == width && written.height == height && written.orientation == orientation
                     && written.captureDate == captureDate && written.iccProfile != nil,
                     "the \(format) fixture lost its metadata: \(written)")
        try #require((written.gps != nil) == withLocation, "the \(format) fixture GPS is \(String(describing: written.gps))")
        if withLocation, format == .jpeg {
            try #require(xmpPackets(in: data).contains { $0.contains("GPSLatitude") }, "the XMP location was not written")
        }
        return data
    }

    /// ImageIO writes GPS only into EXIF, so the XMP copy that photo apps also keep is spliced in as its own APP1 segment.
    static func insertingXMP(_ xmp: String, into jpeg: Data) throws -> Data {
        var bytes = [UInt8](jpeg)
        try #require(bytes.count > 4 && bytes[0] == 0xFF && bytes[1] == 0xD8, "not a JPEG")
        var offset = 2
        while offset + 4 <= bytes.count, bytes[offset] == 0xFF, (0xE0...0xEF).contains(bytes[offset + 1]) {
            offset += 2 + (Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3]))
        }
        let payload = Array("http://ns.adobe.com/xap/1.0/\u{0}".utf8) + Array(xmp.utf8)
        let length = payload.count + 2
        try #require(length <= 0xFFFF && offset <= bytes.count)
        bytes.insert(contentsOf: [0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)] + payload, at: offset)
        return Data(bytes)
    }
}

private func xmpPackets(in data: Data) -> [String] {
    let text = String(decoding: data, as: UTF8.self)
    var packets: [String] = []
    var searchStart = text.startIndex
    while let open = text.range(of: "<x:xmpmeta", range: searchStart..<text.endIndex) {
        guard let close = text.range(of: "</x:xmpmeta>", range: open.upperBound..<text.endIndex) else {
            packets.append(String(text[open.lowerBound...]))
            break
        }
        packets.append(String(text[open.lowerBound..<close.upperBound]))
        searchStart = close.upperBound
    }
    return packets
}

private func xmpRating(in data: Data) -> String? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return nil }
    return CGImageMetadataCopyStringValueWithPath(metadata, nil, "xmp:Rating" as CFString) as String?
}

private struct ImageFacts: CustomStringConvertible {
    let width: Int?
    let height: Int?
    let orientation: Int?
    let captureDate: String?
    let gps: [String: Any]?
    let iccProfile: Data?
    let pixels: Data?

    init(_ data: Data) throws {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        width = properties[kCGImagePropertyPixelWidth as String] as? Int
        height = properties[kCGImagePropertyPixelHeight as String] as? Int
        orientation = properties[kCGImagePropertyOrientation as String] as? Int
        captureDate = (properties[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifDateTimeOriginal as String] as? String
        gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any]
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        iccProfile = image.colorSpace?.copyICCData() as Data?
        pixels = image.dataProvider?.data as Data?
    }

    var description: String {
        "width=\(String(describing: width)) height=\(String(describing: height)) orientation=\(String(describing: orientation)) date=\(String(describing: captureDate)) gps=\(String(describing: gps)) icc=\(iccProfile?.count ?? 0)B pixels=\(pixels?.count ?? 0)B"
    }
}

private struct PhotoImport {
    let folder: URL
    let document: URL
    let store = MarkdownAssetStore()

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tulis-asset-privacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        document = folder.appendingPathComponent("note.md")
    }

    /// The original lives outside the asset folder, the way a photo is dragged in from elsewhere.
    func writeOriginal(_ data: Data, fileExtension: String) throws -> URL {
        let downloads = folder.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let url = downloads.appendingPathComponent("IMG_0001.\(fileExtension)")
        try data.write(to: url)
        return url
    }

    func importPhoto(_ data: Data, fileExtension: String, through entry: PhotoImportEntry) throws -> Data {
        let imported: MarkdownAssetStore.ImportedAsset
        switch entry {
        case .data:
            imported = try store.importImage(data: data, fileExtension: fileExtension, documentURL: document)
        case .file:
            let original = try writeOriginal(data, fileExtension: fileExtension)
            imported = try store.importImage(at: original, documentURL: document)
        }
        try #require(imported.relativePath == "note.assets/note-image.\(fileExtension)", "unexpected asset \(imported.relativePath)")
        return try Data(contentsOf: imported.fileURL)
    }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }
}

@Suite("Hardening: imported photos lose their location")
struct HardeningAssetPrivacyTests {
    @Test("H15: an imported photo has no GPS dictionary", arguments: PhotoImportEntry.allCases, PhotoFormat.writable)
    func importedPhotoHasNoGPSDictionary(entry: PhotoImportEntry, format: PhotoFormat) throws {
        let workspace = try PhotoImport()
        defer { workspace.remove() }
        let original = try PhotoFixture.photo(format, withLocation: true)
        let saved = try ImageFacts(try workspace.importPhoto(original, fileExtension: format.fileExtension, through: entry))
        withKnownIssue("H15") {
            #expect(saved.gps == nil, "saved: \(saved)")
        }
    }

    @Test("H15: an imported JPEG has no GPS fields in its XMP", arguments: PhotoImportEntry.allCases)
    func importedJPEGHasNoXMPLocation(entry: PhotoImportEntry) throws {
        let workspace = try PhotoImport()
        defer { workspace.remove() }
        let original = try PhotoFixture.photo(.jpeg, withLocation: true)
        try #require(xmpRating(in: original) == "4", "ImageIO does not read the fixture's XMP")
        let saved = try workspace.importPhoto(original, fileExtension: "jpg", through: entry)
        // Dropping all XMP would also lose ratings and captions.
        #expect(xmpRating(in: saved) == "4")
        let packets = xmpPackets(in: saved)
        withKnownIssue("H15") {
            #expect(packets.allSatisfy { !$0.contains("GPS") }, "XMP: \(packets)")
        }
    }

    @Test("H15: a location stored only in XMP is removed", arguments: PhotoImportEntry.allCases)
    func importedJPEGLosesAnXMPOnlyLocation(entry: PhotoImportEntry) throws {
        let workspace = try PhotoImport()
        defer { workspace.remove() }
        let original = try PhotoFixture.insertingXMP(PhotoFixture.xmpWithLocation, into: PhotoFixture.photo(.jpeg, withLocation: false))
        try #require(xmpPackets(in: original).contains { $0.contains("GPSLatitude") })
        let saved = try workspace.importPhoto(original, fileExtension: "jpg", through: entry)
        #expect(try ImageFacts(saved).pixels == ImageFacts(original).pixels)
        let packets = xmpPackets(in: saved)
        withKnownIssue("H15") {
            #expect(packets.allSatisfy { !$0.contains("GPS") }, "XMP: \(packets)")
        }
    }

    @Test("H15: the location is removed when the file extension is wrong", arguments: PhotoImportEntry.allCases)
    func mislabelledPhotoLosesItsLocation(entry: PhotoImportEntry) throws {
        let workspace = try PhotoImport()
        defer { workspace.remove() }
        let original = try PhotoFixture.photo(.jpeg, withLocation: true)
        let saved = try ImageFacts(try workspace.importPhoto(original, fileExtension: "heic", through: entry))
        withKnownIssue("H15") {
            #expect(saved.gps == nil, "saved: \(saved)")
        }
    }

    @Test("H15: removing the location keeps pixels, orientation, colour profile and capture date",
          arguments: PhotoImportEntry.allCases, PhotoFormat.writable)
    func removingLocationKeepsTheRestOfThePhoto(entry: PhotoImportEntry, format: PhotoFormat) throws {
        let workspace = try PhotoImport()
        defer { workspace.remove() }
        let original = try PhotoFixture.photo(format, withLocation: true)
        let before = try ImageFacts(original)
        let after = try ImageFacts(try workspace.importPhoto(original, fileExtension: format.fileExtension, through: entry))
        try #require(before.pixels != nil)
        #expect(after.width == before.width)
        #expect(after.height == before.height)
        #expect(after.orientation == PhotoFixture.orientation)
        #expect(after.captureDate == PhotoFixture.captureDate)
        #expect(after.iccProfile == before.iccProfile)
        // Exact equality: the location must go without a lossy re-encode.
        #expect(after.pixels == before.pixels)
    }

    @Test("H15: a photo without a location is saved byte for byte", arguments: PhotoImportEntry.allCases, PhotoFormat.writable)
    func photoWithoutLocationIsSavedUnchanged(entry: PhotoImportEntry, format: PhotoFormat) throws {
        let workspace = try PhotoImport()
        defer { workspace.remove() }
        let original = try PhotoFixture.photo(format, withLocation: false)
        let saved = try workspace.importPhoto(original, fileExtension: format.fileExtension, through: entry)
        #expect(saved == original)
    }

    @Test("H15: importing a photo never changes the original file", arguments: PhotoFormat.writable)
    func importLeavesTheOriginalFileAlone(format: PhotoFormat) throws {
        let workspace = try PhotoImport()
        defer { workspace.remove() }
        let original = try PhotoFixture.photo(format, withLocation: true)
        let url = try workspace.writeOriginal(original, fileExtension: format.fileExtension)
        let modified = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        _ = try workspace.store.importImage(at: url, documentURL: workspace.document)
        #expect(try Data(contentsOf: url) == original)
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date == modified)
        #expect(try ImageFacts(Data(contentsOf: url)).gps != nil)
    }
}
