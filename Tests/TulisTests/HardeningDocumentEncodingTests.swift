import Foundation
import Testing
import TulisCore
@testable import Tulis

@Suite("Hardening H11: encoding of saved files")
struct HardeningDocumentEncodingTests {
    private static let original = Data([0x63, 0x61, 0x66, 0xE9])

    @Test("H11: undoing a character that the original encoding cannot hold restores the original bytes")
    func undoneEmojiRestoresOriginalBytes() throws {
        var document = MarkdownDocument(data: Self.original)
        let text = document.text
        try #require(document.encoding != .utf8)
        document.text = text + " 🙂"
        try #require(document.data() == Data((text + " 🙂").utf8))
        document.text = text
        withKnownIssue("H11") {
            #expect(document.data() == Self.original)
        }
    }

    @Test("H11: saving an unchanged file in a legacy encoding keeps its bytes")
    func unchangedFileKeepsBytes() {
        #expect(MarkdownDocument(data: Self.original).data() == Self.original)
    }

    @Test("H11: an edit that the original encoding can hold stays in that encoding")
    func encodableEditKeepsEncoding() throws {
        var document = MarkdownDocument(data: Self.original)
        document.text += "!"
        #expect(document.data() == Self.original + Data([0x21]))
    }
}
