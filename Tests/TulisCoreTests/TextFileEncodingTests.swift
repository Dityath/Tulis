import Foundation
import Testing
@testable import TulisCore

@Suite struct TextFileEncodingTests {
    private static let utf8BOM = Data([0xEF, 0xBB, 0xBF])
    private static let utf16LEBOM = Data([0xFF, 0xFE])
    private static let utf16BEBOM = Data([0xFE, 0xFF])
    private static let utf32LEBOM = Data([0xFF, 0xFE, 0x00, 0x00])
    private static let utf32BEBOM = Data([0x00, 0x00, 0xFE, 0xFF])

    @Test func decodesAndRoundTripsUTF8WithoutBOM() {
        let data = Data("hello\nworld\n".utf8)
        let decoded = TextFileEncoding.decode(data)

        #expect(decoded.text == "hello\nworld\n")
        #expect(decoded.encoding.kind == .utf8)
        #expect(!decoded.encoding.hasByteOrderMark)
        #expect(TextFileEncoding.encode(decoded.text, using: decoded.encoding) == data)
    }

    @Test func stripsUTF8BOMFromTextAndRestoresItOnWrite() {
        let data = Self.utf8BOM + Data("hello\n".utf8)
        let decoded = TextFileEncoding.decode(data)

        #expect(decoded.text == "hello\n")
        #expect(!decoded.text.hasPrefix("\u{FEFF}"))
        #expect(decoded.encoding.kind == .utf8)
        #expect(decoded.encoding.hasByteOrderMark)
        #expect(TextFileEncoding.encode(decoded.text, using: decoded.encoding) == data)
    }

    @Test func decodesAndRoundTripsUTF16WithBOM() throws {
        let body = "Héllo 🙂\r\n"
        let cases: [(Data, TextFileEncoding.Kind)] = [
            (Self.utf16LEBOM + (try #require(body.data(using: .utf16LittleEndian))), .utf16LittleEndian),
            (Self.utf16BEBOM + (try #require(body.data(using: .utf16BigEndian))), .utf16BigEndian),
        ]

        for (data, kind) in cases {
            let decoded = TextFileEncoding.decode(data)
            #expect(decoded.text == body)
            #expect(decoded.encoding.kind == kind)
            #expect(decoded.encoding.hasByteOrderMark)
            #expect(TextFileEncoding.encode(decoded.text, using: decoded.encoding) == data)
        }
    }

    @Test func decodesAndRoundTripsUTF32WithBOM() throws {
        let body = "Héllo 🙂\r\n"
        let cases: [(Data, TextFileEncoding.Kind)] = [
            (Self.utf32LEBOM + (try #require(body.data(using: .utf32LittleEndian))), .utf32LittleEndian),
            (Self.utf32BEBOM + (try #require(body.data(using: .utf32BigEndian))), .utf32BigEndian),
        ]

        for (data, kind) in cases {
            let decoded = TextFileEncoding.decode(data)
            #expect(decoded.text == body)
            #expect(decoded.encoding.kind == kind)
            #expect(decoded.encoding.hasByteOrderMark)
            #expect(TextFileEncoding.encode(decoded.text, using: decoded.encoding) == data)
        }
    }

    @Test func preservesValidReplacementCharacterInDetectedUnicodeEncoding() throws {
        let body = "A\u{FFFD}B"
        let data = try #require(body.data(using: .utf32BigEndian))
        let decoded = TextFileEncoding.decode(data)

        #expect(decoded.text == body)
        #expect(decoded.encoding.kind == .foundation(String.Encoding.utf32BigEndian.rawValue))
        #expect(TextFileEncoding.encode(decoded.text, using: decoded.encoding) == data)
    }

    @Test func decodesWindows1252Latin1AndRoundTrips() {
        let data = Data([0x63, 0x61, 0x66, 0xE9])
        let decoded = TextFileEncoding.decode(data)

        #expect(decoded.text == "café")
        #expect(!decoded.encoding.hasByteOrderMark)
        #expect(TextFileEncoding.encode(decoded.text, using: decoded.encoding) == data)
    }

    @Test func decodesInvalidUTF8WithoutReplacementCharactersAndRoundTrips() {
        let data = Data([0x80, 0x81, 0x9F, 0xFF])
        let decoded = TextFileEncoding.decode(data)

        #expect(!decoded.text.isEmpty)
        #expect(!decoded.text.unicodeScalars.contains(where: { $0.value == 0xFFFD }))
        #expect(TextFileEncoding.encode(decoded.text, using: decoded.encoding) == data)
    }

    @Test func preservesCRLFLineEndings() {
        let data = Data("one\r\ntwo\r\n".utf8)
        let decoded = TextFileEncoding.decode(data)

        #expect(decoded.text == "one\r\ntwo\r\n")
        #expect(TextFileEncoding.encode(decoded.text, using: decoded.encoding) == data)
    }

    @Test func emptyFileIsUTF8WithoutBOM() {
        let decoded = TextFileEncoding.decode(Data())

        #expect(decoded.text.isEmpty)
        #expect(decoded.encoding == .utf8)
        #expect(TextFileEncoding.encode(decoded.text, using: decoded.encoding) == Data())
    }

    @Test func editKeepsUTF8BOM() {
        let data = Self.utf8BOM + Data("hello".utf8)
        let decoded = TextFileEncoding.decode(data)
        let edited = decoded.text + " world"

        let encoding = TextFileEncoding.writableEncoding(for: edited, preferred: decoded.encoding)

        #expect(encoding == decoded.encoding)
        #expect(TextFileEncoding.encode(edited, using: encoding) == Self.utf8BOM + Data("hello world".utf8))
    }

    @Test func editKeepsUTF16EncodingAndBOM() throws {
        let body = "hello"
        let data = Self.utf16LEBOM + (try #require(body.data(using: .utf16LittleEndian)))
        let decoded = TextFileEncoding.decode(data)
        let edited = decoded.text + " world"

        let encoding = TextFileEncoding.writableEncoding(for: edited, preferred: decoded.encoding)

        #expect(encoding == decoded.encoding)
        #expect(
            TextFileEncoding.encode(edited, using: encoding)
                == Self.utf16LEBOM + (try #require("hello world".data(using: .utf16LittleEndian)))
        )
    }

    @Test func smallEditToLatin1FileStaysLatin1() {
        let data = Data([0x63, 0x61, 0x66, 0xE9])
        let decoded = TextFileEncoding.decode(data)
        let edited = decoded.text + "!"

        let encoding = TextFileEncoding.writableEncoding(for: edited, preferred: decoded.encoding)

        #expect(encoding == decoded.encoding)
        #expect(TextFileEncoding.encode(edited, using: encoding) == data + Data([0x21]))
    }

    @Test func unencodableEditFallsBackToUTF8AndUpdatesEncoding() throws {
        let data = Data([0x63, 0x61, 0x66, 0xE9])
        let decoded = TextFileEncoding.decode(data)
        let edited = decoded.text + " 🙂"

        let encoding = TextFileEncoding.writableEncoding(for: edited, preferred: decoded.encoding)
        let encoded = TextFileEncoding.encode(edited, using: encoding)

        #expect(encoding == .utf8)
        #expect(encoded == Data(edited.utf8))
        #expect(TextFileEncoding.decode(encoded).text == edited)
        #expect(TextFileEncoding.writableEncoding(for: edited, preferred: encoding) == .utf8)
    }
}
