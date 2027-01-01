import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite("Hardening H01: fences and images typed key by key", .serialized)
struct HardeningFenceTests {
    private static let notes = "Intro\n\n\n\nAfter one\n\nAfter two"
    private static let notesWithFence = "Intro\n\n```\n\nAfter one\n\nAfter two"
    private static let closedFence = "Intro\n\n```swift\nlet x = 1\n```\n\nAfter"

    @Test("H01a: a fence typed above existing text leaves the text below visible")
    func typedFenceLeavesTextBelowVisible() throws {
        let h = try HardeningEditor(Self.notes, caret: 7)
        h.type("```")
        try #require(h.source == Self.notesWithFence, "\(h.state)")
        withKnownIssue("H01a") {
            #expect(h.view.string == Self.notesWithFence, "\(h.state)")
        }
    }

    @Test("H01a: the language typed after a new fence stays on the fence line")
    func languageStaysOnFenceLine() throws {
        let h = try HardeningEditor(Self.notes, caret: 7)
        h.type("```")
        try #require(h.source == Self.notesWithFence, "\(h.state)")
        h.type("swift")
        withKnownIssue("H01a") {
            #expect(h.source == "Intro\n\n```swift\n\nAfter one\n\nAfter two", "\(h.state)")
        }
    }

    @Test("H01a: Backspace after a new fence deletes one backtick and keeps the text below")
    func backspaceAfterNewFenceDeletesOneBacktick() throws {
        let h = try HardeningEditor(Self.notes, caret: 7)
        h.type("```")
        try #require(h.source == Self.notesWithFence, "\(h.state)")
        h.command(#selector(NSResponder.deleteBackward(_:)))
        withKnownIssue("H01a") {
            #expect(h.source == "Intro\n\n``\n\nAfter one\n\nAfter two", "\(h.state)")
        }
    }

    @Test("H01a: a closed fence is still folded into one code block")
    func closedFenceIsStillFolded() throws {
        let code = try #require(MarkdownAnalysis(source: Self.closedFence).codeBlocks.first?.range)
        let h = try HardeningEditor(Self.closedFence, caret: 0)
        #expect(h.view.string == (Self.closedFence as NSString).replacingCharacters(in: code, with: "\u{FFFC}"), "\(h.state)")
    }

    @Test("H01a: Backspace right after a closed code block removes that block and keeps the text below")
    func backspaceAfterClosedCodeBlockKeepsTextBelow() throws {
        let code = try #require(MarkdownAnalysis(source: Self.closedFence).codeBlocks.first?.range)
        let h = try HardeningEditor(Self.closedFence, caret: NSMaxRange(code))
        h.command(#selector(NSResponder.deleteBackward(_:)))
        #expect(h.source == (Self.closedFence as NSString).replacingCharacters(in: code, with: ""), "\(h.state)")
    }

    @Test("H01b: code typed on the line after a fence at the end of a note keeps its brackets in order")
    func codeAfterFenceAtEndKeepsBrackets() throws {
        let h = try HardeningEditor("")
        h.type("```")
        h.command(#selector(NSResponder.insertNewline(_:)))
        try #require(h.source == "```\n", "\(h.state)")
        h.type("f(x)")
        withKnownIssue("H01b") {
            #expect(h.source == "```\nf(x)", "\(h.state)")
        }
    }

    @Test("H01b: brackets typed in a paragraph stay in order")
    func bracketsInParagraphStayInOrder() throws {
        let h = try HardeningEditor("")
        h.type("f(x)")
        #expect(h.source == "f(x)", "\(h.state)")
    }

    @Test("H01c: an image reference typed by hand keeps its path in one piece")
    func imageTypedByHandKeepsPath() throws {
        let h = try HardeningEditor("")
        h.type("![alt](abc.png)")
        withKnownIssue("H01c") {
            #expect(h.source == "![alt](abc.png)", "\(h.state)")
        }
    }

    @Test("H01c: a pasted image reference renders as one image block once the caret leaves it")
    func pastedImageRendersAsOneBlock() throws {
        let h = try HardeningEditor("\n\nnext")
        h.paste("![alt](abc.png)")
        #expect(h.source == "![alt](abc.png)\n\nnext", "\(h.state)")
        h.coordinator.refresh(preserving: NSRange(location: (h.source as NSString).length, length: 0))
        #expect(h.view.string == "\u{FFFC}\n\nnext", "\(h.state)")
    }
}
