import Foundation

enum PNGLocation {
    static func removingLocation(from data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 8, Array(bytes[0..<8]) == signature else { return nil }
        var output = Array(bytes[0..<8])
        output.reserveCapacity(bytes.count)
        var offset = 8
        while offset < bytes.count {
            guard bytes.count - offset >= 12,
                  let lengthValue = readBE32(bytes, offset) else { return nil }
            let length = Int(lengthValue)
            let payloadStart = offset + 8
            let available = bytes.count - payloadStart - 4
            guard length <= available else { return nil }
            let typeBytes = Array(bytes[(offset + 4)..<payloadStart])
            let type = String(bytes: typeBytes, encoding: .ascii) ?? ""
            let payloadRange = payloadStart..<(payloadStart + length)
            let chunkEnd = payloadStart + length + 4
            var replacement: [UInt8]?
            var drop = false
            if type == "eXIf" {
                switch stripEXIFLocation(Array(bytes[payloadRange])) {
                case .unchanged: break
                case .stripped(let stripped): replacement = stripped
                case .failure: return nil
                }
            } else if type == "iTXt" {
                switch stripITXtXMPLocation(Array(bytes[payloadRange])) {
                case .unchanged: break
                case .replace(let newPayload): replacement = newPayload
                case .drop: drop = true
                }
            }
            if let replacement {
                appendBE32(&output, UInt32(replacement.count))
                output.append(contentsOf: typeBytes)
                output.append(contentsOf: replacement)
                appendBE32(&output, pngCRC(typeBytes + replacement))
            } else if !drop {
                output.append(contentsOf: bytes[offset..<chunkEnd])
            }
            offset = chunkEnd
        }
        guard offset == bytes.count else { return nil }
        return Data(output)
    }

    private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let exifPrefix: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0]

    private enum PNGChunkEdit {
        case unchanged
        case replace([UInt8])
        case drop
    }

    private enum EXIFStripResult {
        case unchanged
        case stripped([UInt8])
        case failure
    }

    private struct TIFFEntry {
        let offset: Int
        let tag: UInt16
        let type: UInt16
        let count: UInt32
        let valueFieldValue: UInt32?
        let byteCount: Int?
        let valueOffset: Int?
    }

    private struct TIFFDirectory {
        let offset: Int
        let count: Int
        let entriesStart: Int
        let entriesEnd: Int
        let tableEnd: Int
        let nextPointerOffset: Int?
        let nextOffset: UInt32?
        let entries: [TIFFEntry]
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
            #"<([A-Za-z0-9_.:-]*GPS[A-Za-z0-9_.:-]*)\b[^>]*?(?<!/)>.*?</\1\s*>"#,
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

    private static func stripEXIFLocation(_ payload: [UInt8]) -> EXIFStripResult {
        let hasPrefix = payload.count >= exifPrefix.count && Array(payload[0..<exifPrefix.count]) == exifPrefix
        let body = hasPrefix ? Array(payload.dropFirst(exifPrefix.count)) : payload
        switch stripTIFFLocation(body) {
        case .unchanged:
            return .unchanged
        case .stripped(let stripped):
            return .stripped(hasPrefix ? exifPrefix + stripped : stripped)
        case .failure:
            return .failure
        }
    }

    private static func stripTIFFLocation(_ bytes: [UInt8]) -> EXIFStripResult {
        guard bytes.count >= 8 else { return .unchanged }
        let little: Bool
        if bytes[0] == 0x49 && bytes[1] == 0x49 {
            little = true
        } else if bytes[0] == 0x4D && bytes[1] == 0x4D {
            little = false
        } else {
            return .unchanged
        }
        guard readU16(bytes, 2, little: little) == 42,
              let firstValue = readU32(bytes, 4, little: little) else { return .unchanged }
        let firstOffset = Int(firstValue)
        if firstOffset == 0 { return .unchanged }

        var visited = Set<Int>()
        var queue: [Int] = [firstOffset]
        var directories: [Int: TIFFDirectory] = [:]
        var order: [Int] = []
        var gpsDirectories: [Int: TIFFDirectory] = [:]
        var hasGPSPointer = false

        while !queue.isEmpty {
            let offset = queue.removeFirst()
            if visited.contains(offset) { continue }
            visited.insert(offset)
            guard let directory = parseTIFFDirectory(bytes, offset: offset, little: little) else {
                return .failure
            }
            directories[offset] = directory
            order.append(offset)
            for entry in directory.entries {
                if entry.tag == 0x8769 {
                    if let target = pointerDirectoryOffset(entry), !visited.contains(target) {
                        queue.append(target)
                    }
                } else if entry.tag == 0x8825 {
                    hasGPSPointer = true
                    guard let gpsOffset = pointerDirectoryOffset(entry),
                          let gpsDirectory = parseTIFFDirectory(bytes, offset: gpsOffset, little: little) else {
                        return .failure
                    }
                    gpsDirectories[gpsOffset] = gpsDirectory
                }
            }
            if let next = directory.nextOffset, next != 0 {
                let target = Int(next)
                if !visited.contains(target) { queue.append(target) }
            }
        }

        guard hasGPSPointer else { return .unchanged }

        var chained = Array(gpsDirectories.values)
        while let directory = chained.popLast() {
            guard let next = directory.nextOffset, next != 0, gpsDirectories[Int(next)] == nil else { continue }
            guard let following = parseTIFFDirectory(bytes, offset: Int(next), little: little) else { return .failure }
            gpsDirectories[Int(next)] = following
            chained.append(following)
        }
        // A directory that also holds other metadata cannot be erased, so the coordinates would stay in the file.
        if gpsDirectories.keys.contains(where: { directories[$0] != nil }) { return .failure }

        var protectedRanges: [(Int, Int)] = [(0, 8)]
        for offset in order {
            guard let directory = directories[offset] else { continue }
            protectedRanges.append((directory.offset, directory.tableEnd))
            for entry in directory.entries {
                if let start = entry.valueOffset, let length = entry.byteCount, length > 4 {
                    let (end, overflow) = start.addingReportingOverflow(length)
                    if !overflow, start >= 0, start < bytes.count, end <= bytes.count, end > start {
                        protectedRanges.append((start, end))
                    }
                }
            }
        }

        var gpsRanges: [(Int, Int)] = []
        for (_, directory) in gpsDirectories {
            gpsRanges.append((directory.offset, directory.tableEnd))
            for entry in directory.entries {
                // Without a valid size it is unknown which bytes hold coordinates, so the import has to be refused.
                guard let length = entry.byteCount else { return .failure }
                guard length > 4 else { continue }
                guard let start = entry.valueOffset else { return .failure }
                let (end, overflow) = start.addingReportingOverflow(length)
                guard !overflow, end <= bytes.count else { return .failure }
                gpsRanges.append((start, end))
            }
        }

        let mergedProtected = mergeRanges(protectedRanges)
        var mutable = bytes
        for range in gpsRanges {
            for piece in subtractRanges(mergedProtected, from: range) {
                guard piece.0 >= 0, piece.1 <= mutable.count, piece.0 < piece.1 else { continue }
                for index in piece.0..<piece.1 { mutable[index] = 0 }
            }
        }

        for offset in order {
            guard let directory = directories[offset] else { continue }
            if directory.entries.contains(where: { $0.tag == 0x8825 }) {
                removeEntries(&mutable, from: directory, tag: 0x8825, little: little)
            }
        }
        return .stripped(mutable)
    }

    private static func parseTIFFDirectory(_ bytes: [UInt8], offset: Int, little: Bool) -> TIFFDirectory? {
        guard offset >= 8, offset <= bytes.count - 2,
              let countValue = readU16(bytes, offset, little: little) else { return nil }
        let count = Int(countValue)
        let entriesStart = offset + 2
        let entriesEnd = entriesStart + count * 12
        guard entriesEnd <= bytes.count else { return nil }
        var entries: [TIFFEntry] = []
        entries.reserveCapacity(count)
        for index in 0..<count {
            let position = entriesStart + index * 12
            guard let tag = readU16(bytes, position, little: little),
                  let type = readU16(bytes, position + 2, little: little),
                  let components = readU32(bytes, position + 4, little: little),
                  let valueFieldValue = readU32(bytes, position + 8, little: little) else { return nil }
            let unit = tiffTypeSize(type)
            let (total, overflow) = unit.multipliedReportingOverflow(by: Int(components))
            let byteCount: Int? = unit > 0 && !overflow ? total : nil
            var valueOffset: Int?
            if let byteCount, byteCount > 4 {
                valueOffset = Int(valueFieldValue)
            }
            entries.append(TIFFEntry(
                offset: position,
                tag: tag,
                type: type,
                count: components,
                valueFieldValue: valueFieldValue,
                byteCount: byteCount,
                valueOffset: valueOffset
            ))
        }
        let remaining = bytes.count - entriesEnd
        let entriesEndInsideValue = entries.contains { entry in
            guard let start = entry.valueOffset, let length = entry.byteCount, length > 4 else { return false }
            let (end, overflow) = start.addingReportingOverflow(length)
            return !overflow && start <= entriesEnd && entriesEnd < end
        }
        var nextPointerOffset: Int?
        var nextOffset: UInt32?
        let tableEnd: Int
        if remaining == 0 || entriesEndInsideValue {
            tableEnd = entriesEnd
        } else if remaining >= 4 {
            guard let next = readU32(bytes, entriesEnd, little: little) else { return nil }
            nextPointerOffset = entriesEnd
            nextOffset = next
            tableEnd = entriesEnd + 4
        } else {
            return nil
        }
        return TIFFDirectory(
            offset: offset,
            count: count,
            entriesStart: entriesStart,
            entriesEnd: entriesEnd,
            tableEnd: tableEnd,
            nextPointerOffset: nextPointerOffset,
            nextOffset: nextOffset,
            entries: entries
        )
    }

    private static func pointerDirectoryOffset(_ entry: TIFFEntry) -> Int? {
        guard entry.type == 4 || entry.type == 13, entry.count == 1,
              let value = entry.valueFieldValue else { return nil }
        return Int(value)
    }

    private static func removeEntries(_ bytes: inout [UInt8], from directory: TIFFDirectory, tag: UInt16, little: Bool) {
        let keptEntries = directory.entries.filter { $0.tag != tag }
        guard keptEntries.count < directory.count else { return }
        let keptBytes = keptEntries.map { Array(bytes[$0.offset..<($0.offset + 12)]) }
        let nextBytes = directory.nextPointerOffset.map { Array(bytes[$0..<($0 + 4)]) }
        for (index, entryBytes) in keptBytes.enumerated() {
            let destination = directory.entriesStart + index * 12
            bytes.replaceSubrange(destination..<(destination + 12), with: entryBytes)
        }
        var cursor = directory.entriesStart + keptBytes.count * 12
        if let nextBytes {
            bytes.replaceSubrange(cursor..<(cursor + 4), with: nextBytes)
            cursor += 4
        }
        if cursor < directory.tableEnd {
            for index in cursor..<directory.tableEnd { bytes[index] = 0 }
        }
        writeU16(&bytes, directory.offset, UInt16(keptEntries.count), little: little)
    }

    private static func mergeRanges(_ ranges: [(Int, Int)]) -> [(Int, Int)] {
        let sorted = ranges.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
        var merged: [(Int, Int)] = []
        for range in sorted {
            if let last = merged.last, range.0 <= last.1 {
                merged[merged.count - 1].1 = max(last.1, range.1)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private static func subtractRanges(_ protected: [(Int, Int)], from range: (Int, Int)) -> [(Int, Int)] {
        var pieces: [(Int, Int)] = []
        var cursor = range.0
        for blocked in protected {
            if blocked.1 <= cursor { continue }
            if blocked.0 >= range.1 { break }
            if blocked.0 > cursor {
                pieces.append((cursor, min(blocked.0, range.1)))
            }
            cursor = max(cursor, blocked.1)
            if cursor >= range.1 { break }
        }
        if cursor < range.1 {
            pieces.append((cursor, range.1))
        }
        return pieces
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
