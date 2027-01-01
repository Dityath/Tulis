import Foundation
import Testing
@testable import TulisCore

private let testPNGSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
private let testExifPrefix: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0]
private let testLatitudeBytes: [UInt8] = [
    0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88,
    0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0x12, 0x34,
    0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0, 0x0F, 0x1E,
]
private let testLongitudeBytes: [UInt8] = [
    0xA1, 0xA2, 0xA3, 0xA4, 0xB1, 0xB2, 0xB3, 0xB4,
    0xC1, 0xC2, 0xC3, 0xC4, 0xD1, 0xD2, 0xD3, 0xD4,
    0xE1, 0xE2, 0xE3, 0xE4, 0xF1, 0xF2, 0xF3, 0xF4,
]
private let testCaptureDate = "2026:12:31 09:41:00"

private enum TestEndian {
    case little
    case big

    var isLittle: Bool { self == .little }
}

private enum TestValue {
    case inline([UInt8])
    case data([UInt8])
    case directory(Int)
}

private struct TestEntry {
    let tag: UInt16
    let type: UInt16
    let count: UInt32
    let value: TestValue
}

private struct TestDirectory {
    let entries: [TestEntry]
    let next: Int?
    let omitTrailingPointer: Bool

    init(entries: [TestEntry], next: Int? = nil, omitTrailingPointer: Bool = false) {
        self.entries = entries
        self.next = next
        self.omitTrailingPointer = omitTrailingPointer
    }
}

private enum GPSPlacement {
    case firstDirectory
    case linkedDirectory
}

private func testReadBE32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
    guard offset >= 0, offset + 4 <= bytes.count else { return nil }
    return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
        | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
}

private func testReadU16(_ bytes: [UInt8], _ offset: Int, little: Bool) -> UInt16? {
    guard offset >= 0, offset + 2 <= bytes.count else { return nil }
    let first = UInt16(bytes[offset])
    let second = UInt16(bytes[offset + 1])
    return little ? (first | (second << 8)) : ((first << 8) | second)
}

private func testReadU32(_ bytes: [UInt8], _ offset: Int, little: Bool) -> UInt32? {
    guard offset >= 0, offset + 4 <= bytes.count else { return nil }
    let b0 = UInt32(bytes[offset])
    let b1 = UInt32(bytes[offset + 1])
    let b2 = UInt32(bytes[offset + 2])
    let b3 = UInt32(bytes[offset + 3])
    return little
        ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
        : ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
}

private func testWriteU16(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt16, little: Bool) {
    if little {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8(value >> 8)
    } else {
        bytes[offset] = UInt8(value >> 8)
        bytes[offset + 1] = UInt8(value & 0xFF)
    }
}

private func testWriteU32(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt32, little: Bool) {
    if little {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((value >> 24) & 0xFF)
    } else {
        bytes[offset] = UInt8((value >> 24) & 0xFF)
        bytes[offset + 1] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 3] = UInt8(value & 0xFF)
    }
}

private func testCRC32(_ bytes: [UInt8]) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in bytes {
        crc ^= UInt32(byte)
        for _ in 0..<8 {
            crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
        }
    }
    return crc ^ 0xFFFF_FFFF
}

private func testChunk(_ type: String, _ payload: [UInt8]) -> [UInt8] {
    let typeBytes = Array(type.utf8)
    var bytes: [UInt8] = []
    let length = UInt32(payload.count)
    bytes.append(UInt8((length >> 24) & 0xFF))
    bytes.append(UInt8((length >> 16) & 0xFF))
    bytes.append(UInt8((length >> 8) & 0xFF))
    bytes.append(UInt8(length & 0xFF))
    bytes.append(contentsOf: typeBytes)
    bytes.append(contentsOf: payload)
    let crc = testCRC32(typeBytes + payload)
    bytes.append(UInt8((crc >> 24) & 0xFF))
    bytes.append(UInt8((crc >> 16) & 0xFF))
    bytes.append(UInt8((crc >> 8) & 0xFF))
    bytes.append(UInt8(crc & 0xFF))
    return bytes
}

private func testPNG(_ chunks: [(String, [UInt8])]) -> Data {
    var bytes = testPNGSignature
    for (type, payload) in chunks {
        bytes.append(contentsOf: testChunk(type, payload))
    }
    return Data(bytes)
}

private func testXMPChunk(_ xml: String) -> [UInt8] {
    var payload = Array("XML:com.adobe.xmp".utf8)
    payload.append(0)
    payload.append(0)
    payload.append(0)
    payload.append(0)
    payload.append(0)
    payload.append(contentsOf: Array(xml.utf8))
    return payload
}

private func testBuildTIFF(endian: TestEndian, directories: [TestDirectory]) -> [UInt8] {
    let little = endian.isLittle
    var externalOffsets = directories.map { Array(repeating: Int?.none, count: $0.entries.count) }
    var cursor = 8
    for (directoryIndex, directory) in directories.enumerated() {
        for (entryIndex, entry) in directory.entries.enumerated() {
            if case .data(let data) = entry.value {
                externalOffsets[directoryIndex][entryIndex] = cursor
                cursor += data.count
            }
        }
    }
    var tableOffsets = [Int](repeating: 0, count: directories.count)
    for (directoryIndex, directory) in directories.enumerated() {
        tableOffsets[directoryIndex] = cursor
        cursor += 2 + directory.entries.count * 12 + (directory.omitTrailingPointer ? 0 : 4)
    }
    var bytes = [UInt8](repeating: 0, count: cursor)
    bytes[0] = little ? 0x49 : 0x4D
    bytes[1] = little ? 0x49 : 0x4D
    testWriteU16(&bytes, 2, 42, little: little)
    testWriteU32(&bytes, 4, UInt32(tableOffsets[0]), little: little)

    for (directoryIndex, directory) in directories.enumerated() {
        for (entryIndex, entry) in directory.entries.enumerated() {
            if case .data(let data) = entry.value, let offset = externalOffsets[directoryIndex][entryIndex] {
                bytes.replaceSubrange(offset..<(offset + data.count), with: data)
            }
        }
        let tableStart = tableOffsets[directoryIndex]
        testWriteU16(&bytes, tableStart, UInt16(directory.entries.count), little: little)
        for (entryIndex, entry) in directory.entries.enumerated() {
            let position = tableStart + 2 + entryIndex * 12
            testWriteU16(&bytes, position, entry.tag, little: little)
            testWriteU16(&bytes, position + 2, entry.type, little: little)
            testWriteU32(&bytes, position + 4, entry.count, little: little)
            switch entry.value {
            case .inline(let value):
                let padded = value + [UInt8](repeating: 0, count: max(0, 4 - value.count))
                bytes.replaceSubrange((position + 8)..<(position + 12), with: Array(padded.prefix(4)))
            case .data:
                let offset = externalOffsets[directoryIndex][entryIndex] ?? 0
                testWriteU32(&bytes, position + 8, UInt32(offset), little: little)
            case .directory(let target):
                testWriteU32(&bytes, position + 8, UInt32(tableOffsets[target]), little: little)
            }
        }
        if !directory.omitTrailingPointer {
            let nextPosition = tableStart + 2 + directory.entries.count * 12
            let nextValue = directory.next.map { UInt32(tableOffsets[$0]) } ?? 0
            testWriteU32(&bytes, nextPosition, nextValue, little: little)
        }
    }
    return bytes
}

private func testEXIF(endian: TestEndian, gpsType: UInt16, placement: GPSPlacement, omitLastPointer: Bool = false) -> [UInt8] {
    let little = endian.isLittle
    let orientation = TestEntry(
        tag: 0x0112,
        type: 3,
        count: 1,
        value: .inline(little ? [0x06, 0x00] : [0x00, 0x06])
    )
    let captureDate = TestEntry(
        tag: 0x9003,
        type: 2,
        count: UInt32(testCaptureDate.utf8.count + 1),
        value: .data(Array(testCaptureDate.utf8) + [0])
    )
    let gpsEntries = [
        TestEntry(tag: 0x0001, type: 2, count: 2, value: .inline([0x4E, 0])),
        TestEntry(tag: 0x0002, type: 5, count: 3, value: .data(testLatitudeBytes)),
        TestEntry(tag: 0x0003, type: 2, count: 2, value: .inline([0x45, 0])),
        TestEntry(tag: 0x0004, type: 5, count: 3, value: .data(testLongitudeBytes)),
    ]
    switch placement {
    case .firstDirectory:
        let ifd0 = TestDirectory(entries: [
            orientation,
            TestEntry(tag: 0x8769, type: 4, count: 1, value: .directory(1)),
            TestEntry(tag: 0x8825, type: gpsType, count: 1, value: .directory(2)),
        ])
        let exif = TestDirectory(entries: [captureDate])
        let gps = TestDirectory(entries: gpsEntries, omitTrailingPointer: omitLastPointer)
        return testBuildTIFF(endian: endian, directories: [ifd0, exif, gps])
    case .linkedDirectory:
        let ifd0 = TestDirectory(entries: [
            orientation,
            TestEntry(tag: 0x8769, type: 4, count: 1, value: .directory(1)),
        ], next: 3)
        let exif = TestDirectory(entries: [captureDate])
        let gps = TestDirectory(entries: gpsEntries)
        let linked = TestDirectory(entries: [
            TestEntry(tag: 0x8825, type: gpsType, count: 1, value: .directory(2)),
        ], omitTrailingPointer: omitLastPointer)
        return testBuildTIFF(endian: endian, directories: [ifd0, exif, gps, linked])
    }
}

private func testEXIFPayload(in data: Data) -> [UInt8]? {
    let bytes = [UInt8](data)
    guard bytes.count >= 8, Array(bytes[0..<8]) == testPNGSignature else { return nil }
    var offset = 8
    while offset + 12 <= bytes.count {
        guard let lengthValue = testReadBE32(bytes, offset) else { return nil }
        let length = Int(lengthValue)
        guard offset + 12 + length <= bytes.count else { return nil }
        let type = String(bytes: bytes[(offset + 4)..<(offset + 8)], encoding: .ascii) ?? ""
        let payload = Array(bytes[(offset + 8)..<(offset + 8 + length)])
        if type == "eXIf" { return payload }
        offset += 12 + length
    }
    return nil
}

private func testAllChunkCRCsValid(_ data: Data) -> Bool {
    let bytes = [UInt8](data)
    guard bytes.count >= 8, Array(bytes[0..<8]) == testPNGSignature else { return false }
    var offset = 8
    while offset < bytes.count {
        guard bytes.count - offset >= 12,
              let lengthValue = testReadBE32(bytes, offset) else { return false }
        let length = Int(lengthValue)
        guard length <= bytes.count - offset - 12 else { return false }
        let typeAndPayload = Array(bytes[(offset + 4)..<(offset + 8 + length)])
        guard let stored = testReadBE32(bytes, offset + 8 + length) else { return false }
        if stored != testCRC32(typeAndPayload) { return false }
        offset += 12 + length
    }
    return offset == bytes.count
}

private func testContains(_ haystack: Data, _ needle: [UInt8]) -> Bool {
    let bytes = [UInt8](haystack)
    guard !needle.isEmpty, needle.count <= bytes.count else { return false }
    for start in 0...(bytes.count - needle.count) {
        if Array(bytes[start..<(start + needle.count)]) == needle { return true }
    }
    return false
}

private struct TestEntryInfo {
    let position: Int
    let type: UInt16
    let count: UInt32
    let valueField: UInt32
}

private func testFindEntry(_ payload: [UInt8], directoryOffset: Int, tag: UInt16, little: Bool) -> TestEntryInfo? {
    guard let count = testReadU16(payload, directoryOffset, little: little) else { return nil }
    for index in 0..<Int(count) {
        let position = directoryOffset + 2 + index * 12
        guard let entryTag = testReadU16(payload, position, little: little),
              let type = testReadU16(payload, position + 2, little: little),
              let entryCount = testReadU32(payload, position + 4, little: little),
              let valueField = testReadU32(payload, position + 8, little: little) else { return nil }
        if entryTag == tag {
            return TestEntryInfo(position: position, type: type, count: entryCount, valueField: valueField)
        }
    }
    return nil
}

private func testNextDirectoryOffset(_ payload: [UInt8], directoryOffset: Int, little: Bool) -> Int? {
    guard let count = testReadU16(payload, directoryOffset, little: little) else { return nil }
    let nextPosition = directoryOffset + 2 + Int(count) * 12
    guard let next = testReadU32(payload, nextPosition, little: little), next != 0 else { return nil }
    return Int(next)
}

private func testAssertPhotoMetadataPreserved(_ payload: [UInt8]) throws {
    let little = payload[0] == 0x49
    let ifd0 = Int(try #require(testReadU32(payload, 4, little: little)))
    let orientation = try #require(testFindEntry(payload, directoryOffset: ifd0, tag: 0x0112, little: little))
    #expect(orientation.type == 3 && orientation.count == 1)
    #expect(testReadU16(payload, orientation.position + 8, little: little) == 6)
    #expect(testFindEntry(payload, directoryOffset: ifd0, tag: 0x8825, little: little) == nil)
    let exifPointer = try #require(testFindEntry(payload, directoryOffset: ifd0, tag: 0x8769, little: little))
    let exifOffset = Int(exifPointer.valueField)
    let date = try #require(testFindEntry(payload, directoryOffset: exifOffset, tag: 0x9003, little: little))
    let dateOffset = Int(date.valueField)
    let dateEnd = dateOffset + Int(date.count)
    let dateBytes = Array(payload[dateOffset..<dateEnd])
    let dateString = String(decoding: dateBytes.dropLast(), as: UTF8.self)
    #expect(dateString == testCaptureDate)
}

@Suite("Hardening H15: PNG location removal")
struct HardeningPNGLocationTests {
    @Test("H15: GPS in the first directory is removed for type 4 and 13 in both byte orders")
    func firstDirectoryGPS() throws {
        for endian in [TestEndian.little, .big] {
            for gpsType: UInt16 in [4, 13] {
                let png = testPNG([
                    ("eXIf", testEXIF(endian: endian, gpsType: gpsType, placement: .firstDirectory)),
                    ("IEND", []),
                ])
                let output = try #require(PNGLocation.removingLocation(from: png))
                #expect(output != png)
                #expect(!testContains(output, testLatitudeBytes))
                #expect(!testContains(output, testLongitudeBytes))
                #expect(testAllChunkCRCsValid(output))
                let payload = try #require(testEXIFPayload(in: output))
                try testAssertPhotoMetadataPreserved(payload)
            }
        }
    }

    @Test("H15: GPS in a linked directory is removed")
    func linkedDirectoryGPS() throws {
        for gpsType: UInt16 in [4, 13] {
            let png = testPNG([
                ("eXIf", testEXIF(endian: .little, gpsType: gpsType, placement: .linkedDirectory)),
                ("IEND", []),
            ])
            let output = try #require(PNGLocation.removingLocation(from: png))
            #expect(!testContains(output, testLatitudeBytes))
            #expect(!testContains(output, testLongitudeBytes))
            #expect(testAllChunkCRCsValid(output))
            let payload = try #require(testEXIFPayload(in: output))
            try testAssertPhotoMetadataPreserved(payload)
            let ifd0 = Int(try #require(testReadU32(payload, 4, little: true)))
            let linked = Int(try #require(testNextDirectoryOffset(payload, directoryOffset: ifd0, little: true)))
            #expect(testFindEntry(payload, directoryOffset: linked, tag: 0x8825, little: true) == nil)
        }
    }

    @Test("H15: a directory without the trailing pointer is accepted")
    func directoryWithoutTrailingPointer() throws {
        for placement in [GPSPlacement.firstDirectory, .linkedDirectory] {
            let png = testPNG([
                ("eXIf", testEXIF(endian: .little, gpsType: 13, placement: placement, omitLastPointer: true)),
                ("IEND", []),
            ])
            let output = try #require(PNGLocation.removingLocation(from: png))
            #expect(!testContains(output, testLatitudeBytes))
            #expect(!testContains(output, testLongitudeBytes))
            #expect(testAllChunkCRCsValid(output))
            let payload = try #require(testEXIFPayload(in: output))
            try testAssertPhotoMetadataPreserved(payload)
        }
    }

    @Test("H15: removal keeps orientation and capture date readable")
    func keepsOrientationAndDate() throws {
        for endian in [TestEndian.little, .big] {
            let png = testPNG([
                ("eXIf", testEXIF(endian: endian, gpsType: 4, placement: .firstDirectory)),
                ("IEND", []),
            ])
            let output = try #require(PNGLocation.removingLocation(from: png))
            let payload = try #require(testEXIFPayload(in: output))
            try testAssertPhotoMetadataPreserved(payload)
        }
    }

    @Test("H15: no coordinate bytes remain anywhere in the output")
    func noCoordinateBytesRemain() throws {
        for gpsType: UInt16 in [4, 13] {
            let png = testPNG([
                ("eXIf", testEXIF(endian: .big, gpsType: gpsType, placement: .firstDirectory)),
                ("IEND", []),
            ])
            let output = try #require(PNGLocation.removingLocation(from: png))
            #expect(!testContains(output, testLatitudeBytes))
            #expect(!testContains(output, testLongitudeBytes))
            let gpsTagBytesLittle: [UInt8] = [0x25, 0x88]
            let gpsTagBytesBig: [UInt8] = [0x88, 0x25]
            let payload = try #require(testEXIFPayload(in: output))
            #expect(!testContains(Data(payload), gpsTagBytesLittle))
            #expect(!testContains(Data(payload), gpsTagBytesBig))
        }
    }

    @Test("H15: a self-closing XMP GPS element keeps the rating")
    func selfClosingXMPKeepsRating() throws {
        let xml = #"<x:xmpmeta><rdf:RDF><rdf:Description><exif:GPSLatitude/><xmp:Rating>4</xmp:Rating><exif:GPSLatitude>48,51N</exif:GPSLatitude></rdf:Description></rdf:RDF></x:xmpmeta>"#
        let png = testPNG([
            ("iTXt", testXMPChunk(xml)),
            ("IEND", []),
        ])
        let output = try #require(PNGLocation.removingLocation(from: png))
        #expect(testAllChunkCRCsValid(output))
        let text = String(decoding: output, as: UTF8.self)
        #expect(text.contains("<xmp:Rating>4</xmp:Rating>"))
        #expect(!text.contains("GPS"))
    }

    @Test("H15: many repeated Exif prefixes finish quickly")
    func repeatedExifPrefixesFinishQuickly() throws {
        let prefixRepeated = Array(repeating: testExifPrefix, count: 100_000).flatMap { $0 }
        let png = testPNG([
            ("eXIf", prefixRepeated),
            ("IEND", []),
        ])
        let start = Date()
        let output = PNGLocation.removingLocation(from: png)
        #expect(Date().timeIntervalSince(start) < 2)
        #expect(output != nil)
        #expect(testAllChunkCRCsValid(output ?? Data()))
    }

    @Test("H15: a GPS entry with an unlocatable directory returns nil")
    func unlocatableGPSDirectoryReturnsNil() {
        let ifd0 = TestDirectory(entries: [
            TestEntry(tag: 0x0112, type: 3, count: 1, value: .inline([0x06, 0x00])),
            TestEntry(tag: 0x8825, type: 13, count: 1, value: .inline([0x00, 0x00, 0x00, 0x00])),
        ])
        let tiff = testBuildTIFF(endian: .little, directories: [ifd0])
        let png = testPNG([
            ("eXIf", tiff),
            ("IEND", []),
        ])
        #expect(PNGLocation.removingLocation(from: png) == nil)
    }

    @Test("H15: a GPS value with an impossible size is refused", arguments: [UInt32(4), .max])
    func gpsValueWithImpossibleSizeIsRefused(count: UInt32) {
        let ifd0 = TestDirectory(entries: [TestEntry(tag: 0x8825, type: 4, count: 1, value: .directory(1))])
        // The value starts where the coordinates are, and the data ends before four rationals fit.
        let gps = TestDirectory(entries: [TestEntry(tag: 0x0002, type: 5, count: count, value: .inline([44, 0, 0, 0]))])
        let tiff = testBuildTIFF(endian: .little, directories: [ifd0, gps]) + testLatitudeBytes
        #expect(PNGLocation.removingLocation(from: testPNG([("eXIf", tiff), ("IEND", [])])) == nil)
    }

    @Test("H15: a GPS directory that is also used for other metadata is refused")
    func sharedGPSDirectoryIsRefused() {
        let ifd0 = TestDirectory(entries: [TestEntry(tag: 0x8825, type: 4, count: 1, value: .directory(1))], next: 1)
        let gps = TestDirectory(entries: [TestEntry(tag: 0x0002, type: 5, count: 3, value: .data(testLatitudeBytes))])
        let tiff = testBuildTIFF(endian: .little, directories: [ifd0, gps])
        #expect(PNGLocation.removingLocation(from: testPNG([("eXIf", tiff), ("IEND", [])])) == nil)
    }

    @Test("H15: coordinates in a second, chained GPS directory are removed")
    func chainedGPSDirectoryIsRemoved() throws {
        let ifd0 = TestDirectory(entries: [TestEntry(tag: 0x8825, type: 4, count: 1, value: .directory(1))])
        let first = TestDirectory(entries: [TestEntry(tag: 0x0002, type: 5, count: 3, value: .data(testLatitudeBytes))], next: 2)
        let second = TestDirectory(entries: [TestEntry(tag: 0x0004, type: 5, count: 3, value: .data(testLongitudeBytes))])
        let tiff = testBuildTIFF(endian: .little, directories: [ifd0, first, second])
        let output = try #require(PNGLocation.removingLocation(from: testPNG([("eXIf", tiff), ("IEND", [])])))
        #expect(!testContains(output, testLatitudeBytes))
        #expect(!testContains(output, testLongitudeBytes))
    }

    @Test("H15: unchanged chunks are copied as they are")
    func unchangedChunksAreCopied() throws {
        var broken = testChunk("tEXt", Array("Comment\0hello".utf8))
        broken[broken.count - 1] ^= 0xFF
        let exif = testChunk("eXIf", testEXIF(endian: .little, gpsType: 4, placement: .firstDirectory))
        let output = try #require(PNGLocation.removingLocation(from: Data(testPNGSignature + broken + exif + testChunk("IEND", []))))
        #expect(testContains(output, broken))
    }

    @Test("H15: truncated chunks and oversized lengths return nil")
    func malformedChunksReturnNil() {
        var truncated = [UInt8](testPNG([("IEND", [])]))
        truncated.removeLast(3)
        #expect(PNGLocation.removingLocation(from: Data(truncated)) == nil)

        var shortPayload = testPNGSignature
        shortPayload.append(contentsOf: [0, 0, 0, 5])
        shortPayload.append(contentsOf: Array("eXIf".utf8))
        shortPayload.append(contentsOf: [1, 2, 3])
        #expect(PNGLocation.removingLocation(from: Data(shortPayload)) == nil)

        var hugeLength = testPNGSignature
        hugeLength.append(contentsOf: [0xFF, 0xFF, 0xFF, 0xFF])
        hugeLength.append(contentsOf: Array("eXIf".utf8))
        hugeLength.append(contentsOf: [0, 0, 0, 0])
        #expect(PNGLocation.removingLocation(from: Data(hugeLength)) == nil)

        #expect(PNGLocation.removingLocation(from: Data(testPNGSignature)) == nil)
        #expect(PNGLocation.removingLocation(from: Data([0, 1, 2, 3])) == nil)
    }

    @Test("H15: every chunk in the output has a correct CRC")
    func outputChunkCRCsAreCorrect() throws {
        let png = testPNG([
            ("tEXt", Array("Comment\0hello".utf8)),
            ("eXIf", testEXIF(endian: .big, gpsType: 13, placement: .firstDirectory)),
            ("iTXt", testXMPChunk(#"<rdf:Description exif:GPSLatitude="48,51N" xmp:Rating="4"/>"#)),
            ("IEND", []),
        ])
        let output = try #require(PNGLocation.removingLocation(from: png))
        #expect(testAllChunkCRCsValid(output))
        #expect(testContains(output, Array("Comment\0hello".utf8)))
        #expect(testContains(output, Array("Rating".utf8)))
        #expect(!testContains(output, Array("GPS".utf8)))
    }
}
