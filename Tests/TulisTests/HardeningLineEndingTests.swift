import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite("Hardening H10c: line endings typed in the editor", .serialized)
struct HardeningLineEndingTests {
    @Test("H10c: Enter in a CRLF note inserts CRLF")
    func enterInCRLFNoteInsertsCRLF() throws {
        let h = try HardeningEditor("one\r\ntwo", caret: 3)
        h.command(#selector(NSResponder.insertNewline(_:)))
        withKnownIssue("H10c") {
            #expect(h.source == "one\r\n\r\ntwo", "\(h.state)")
        }
    }

    @Test("H10c: Enter in an LF note inserts LF")
    func enterInLFNoteInsertsLF() throws {
        let h = try HardeningEditor("one\ntwo", caret: 3)
        h.command(#selector(NSResponder.insertNewline(_:)))
        #expect(h.source == "one\n\ntwo", "\(h.state)")
    }

    @Test("H10c: Enter in a CRLF list continues the list with CRLF")
    func enterInCRLFListContinuesWithCRLF() throws {
        let h = try HardeningEditor("- a\r\n- b", caret: 3)
        h.command(#selector(NSResponder.insertNewline(_:)))
        #expect(h.source == "- a\r\n- \r\n- b", "\(h.state)")
    }
}
