import Foundation

/// Describes the on-disk encoding of a text file so decoded text can be written
/// back without changing any bytes.
public struct TextFileEncoding: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case utf8
        case utf16LittleEndian
        case utf16BigEndian
        case utf32LittleEndian
        case utf32BigEndian
        case foundation(UInt)
        case isoLatin1
    }

    public let kind: Kind
    public let hasByteOrderMark: Bool

    public init(kind: Kind, hasByteOrderMark: Bool = false) {
        self.kind = kind
        self.hasByteOrderMark = hasByteOrderMark
    }

    /// UTF-8 without a byte order mark, used for new and empty documents.
    public static let utf8 = TextFileEncoding(kind: .utf8)

    public struct Decoded: Equatable, Sendable {
        public let text: String
        public let encoding: TextFileEncoding

        public init(text: String, encoding: TextFileEncoding) {
            self.text = text
            self.encoding = encoding
        }
    }

    private struct ByteOrderMark {
        let bytes: [UInt8]
        let kind: Kind
    }

    private static let byteOrderMarks: [ByteOrderMark] = [
        ByteOrderMark(bytes: [0x00, 0x00, 0xFE, 0xFF], kind: .utf32BigEndian),
        ByteOrderMark(bytes: [0xFF, 0xFE, 0x00, 0x00], kind: .utf32LittleEndian),
        ByteOrderMark(bytes: [0xEF, 0xBB, 0xBF], kind: .utf8),
        ByteOrderMark(bytes: [0xFE, 0xFF], kind: .utf16BigEndian),
        ByteOrderMark(bytes: [0xFF, 0xFE], kind: .utf16LittleEndian),
    ]

    private static let fallbackEightBitEncodings: [String.Encoding] = [
        .windowsCP1252,
        .macOSRoman,
    ]

    /// Decodes `data` using the first lossless candidate: a BOM, strict UTF-8,
    /// Foundation's detection, a common 8-bit encoding, then ISO Latin-1.
    public static func decode(_ data: Data) -> Decoded {
        for mark in byteOrderMarks where data.starts(with: mark.bytes) {
            let candidate = TextFileEncoding(kind: mark.kind, hasByteOrderMark: true)
            let payload = Data(data.dropFirst(mark.bytes.count))
            if let text = decodeStrict(payload, as: candidate),
               encodeStrict(text, using: candidate) == data {
                return Decoded(text: text, encoding: candidate)
            }
        }

        if let text = String(data: data, encoding: .utf8) {
            return Decoded(text: text, encoding: .utf8)
        }

        for (text, rawEncoding) in detectedCandidates(data) {
            let candidate = TextFileEncoding(kind: .foundation(rawEncoding))
            if !text.unicodeScalars.contains(where: { $0.value == 0xFFFD }),
               encodeStrict(text, using: candidate) == data {
                return Decoded(text: text, encoding: candidate)
            }
        }

        let latin1 = TextFileEncoding(kind: .isoLatin1)
        if let text = decodeStrict(data, as: latin1) {
            return Decoded(text: text, encoding: latin1)
        }

        // ISO Latin-1 maps every byte, so this is only a defensive fallback.
        return Decoded(text: String(decoding: data, as: UTF8.self), encoding: .utf8)
    }

    /// Encodes `text` with `encoding` when every character is representable.
    /// Otherwise falls back to UTF-8 without a byte order mark.
    public static func encode(_ text: String, using encoding: TextFileEncoding) -> Data {
        encodeStrict(text, using: encoding) ?? Data(text.utf8)
    }

    /// Returns the encoding that will actually be used when saving `text`, which
    /// is UTF-8 without a byte order mark when `preferred` cannot represent it.
    public static func writableEncoding(for text: String, preferred: TextFileEncoding) -> TextFileEncoding {
        encodeStrict(text, using: preferred) != nil ? preferred : .utf8
    }

    private static func detectedCandidates(_ data: Data) -> [(String, UInt)] {
        var candidates: [(String, UInt)] = []

        var converted: NSString?
        var usedLossyConversion = ObjCBool(false)
        let detected = NSString.stringEncoding(
            for: data,
            encodingOptions: [.allowLossyKey: false],
            convertedString: &converted,
            usedLossyConversion: &usedLossyConversion
        )
        if detected != 0, !usedLossyConversion.boolValue, let converted {
            candidates.append((converted as String, detected))
        }

        for encoding in fallbackEightBitEncodings
        where !candidates.contains(where: { $0.1 == encoding.rawValue }) {
            if let text = String(data: data, encoding: encoding) {
                candidates.append((text, encoding.rawValue))
            }
        }

        return candidates
    }

    private static func decodeStrict(_ data: Data, as encoding: TextFileEncoding) -> String? {
        switch encoding.kind {
        case .utf8:
            return String(data: data, encoding: .utf8)
        case .utf16LittleEndian:
            return String(data: data, encoding: .utf16LittleEndian)
        case .utf16BigEndian:
            return String(data: data, encoding: .utf16BigEndian)
        case .utf32LittleEndian:
            return String(data: data, encoding: .utf32LittleEndian)
        case .utf32BigEndian:
            return String(data: data, encoding: .utf32BigEndian)
        case .foundation(let rawEncoding):
            return String(data: data, encoding: String.Encoding(rawValue: rawEncoding))
        case .isoLatin1:
            return String(data: data, encoding: .isoLatin1)
        }
    }

    private static func encodeStrict(_ text: String, using encoding: TextFileEncoding) -> Data? {
        let body: Data?
        switch encoding.kind {
        case .utf8:
            body = text.data(using: .utf8, allowLossyConversion: false)
        case .utf16LittleEndian:
            body = text.data(using: .utf16LittleEndian, allowLossyConversion: false)
        case .utf16BigEndian:
            body = text.data(using: .utf16BigEndian, allowLossyConversion: false)
        case .utf32LittleEndian:
            body = text.data(using: .utf32LittleEndian, allowLossyConversion: false)
        case .utf32BigEndian:
            body = text.data(using: .utf32BigEndian, allowLossyConversion: false)
        case .foundation(let rawEncoding):
            body = text.data(
                using: String.Encoding(rawValue: rawEncoding),
                allowLossyConversion: false
            )
        case .isoLatin1:
            body = text.data(using: .isoLatin1, allowLossyConversion: false)
        }

        guard let body else { return nil }
        guard encoding.hasByteOrderMark else { return body }

        switch encoding.kind {
        case .utf8:
            return Data([0xEF, 0xBB, 0xBF]) + body
        case .utf16LittleEndian:
            return Data([0xFF, 0xFE]) + body
        case .utf16BigEndian:
            return Data([0xFE, 0xFF]) + body
        case .utf32LittleEndian:
            return Data([0xFF, 0xFE, 0x00, 0x00]) + body
        case .utf32BigEndian:
            return Data([0x00, 0x00, 0xFE, 0xFF]) + body
        case .foundation, .isoLatin1:
            return nil
        }
    }
}
