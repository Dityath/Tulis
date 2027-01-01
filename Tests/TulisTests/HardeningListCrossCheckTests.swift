import AppKit
import Testing
import TulisCore
@testable import Tulis

/// Editor-level counterparts of H05a, H05b and H05e, which are also covered in TulisCore.
@MainActor
@Suite("Hardening H05 cross-check: list editing in the editor", .serialized)
struct HardeningListCrossCheckTests {
    @Test("H05a: Shift+Tab at the start of a nested item, then typing, keeps the line above")
    func backtabAtLineStartThenTypingKeepsLineAbove() throws {
        let h = try HardeningEditor("- a\n  - b", caret: 4)
        h.command(#selector(NSResponder.insertBacktab(_:)))
        try #require(h.source == "- a\n- b", "\(h.state)")
        h.insert("x")
        withKnownIssue("H05a") {
            #expect(h.source == "- a\nx- b", "\(h.state)")
        }
    }

    @Test("H05a: Shift+Tab with the caret in a nested item's text, then typing, types at the caret")
    func backtabInItemTextThenTyping() throws {
        let h = try HardeningEditor("- a\n  - b", caret: 9)
        h.command(#selector(NSResponder.insertBacktab(_:)))
        try #require(h.source == "- a\n- b", "\(h.state)")
        h.insert("x")
        #expect(h.source == "- a\n- bx", "\(h.state)")
    }

    @Test("H05b: Enter on the blank line below a list at the end of a note inserts a plain newline")
    func enterBelowListInsertsPlainNewline() throws {
        let h = try HardeningEditor("- satu\n- dua\n", caret: 13)
        h.command(#selector(NSResponder.insertNewline(_:)))
        withKnownIssue("H05b") {
            #expect(h.source == "- satu\n- dua\n\n", "\(h.state)")
        }
    }

    @Test("H05b: Enter at the end of the last list item still continues the list")
    func enterAtEndOfLastItemContinuesList() throws {
        let h = try HardeningEditor("- satu\n- dua", caret: 12)
        h.command(#selector(NSResponder.insertNewline(_:)))
        #expect(h.source == "- satu\n- dua\n- ", "\(h.state)")
    }

    @Test("H05e: replacing the text of a nested numbered item keeps its marker")
    func replacingNestedItemTextKeepsMarker() throws {
        let h = try HardeningEditor("intro\n\n10. parent\n    1. child")
        try h.select(displayed: " child")
        h.insert(" new")
        withKnownIssue("H05e") {
            #expect(h.source == "intro\n\n10. parent\n    1. new", "\(h.state)")
        }
    }

    @Test("H05e: replacing the text of a top-level numbered item keeps its marker")
    func replacingTopLevelItemTextKeepsMarker() throws {
        let h = try HardeningEditor("intro\n\n10. parent\n    1. child")
        try h.select(displayed: " parent")
        h.insert(" top")
        #expect(h.source == "intro\n\n10. top\n    1. child", "\(h.state)")
    }
}
