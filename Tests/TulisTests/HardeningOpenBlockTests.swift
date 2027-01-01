import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite("Hardening H01: blocks stay open while they are typed", .serialized)
struct HardeningOpenBlockTests {
    @Test("H01: Backspace after an unclosed fence in a list keeps the next block separate")
    func backspaceAfterListFenceKeepsNextBlock() throws {
        let source = "- a\n  ```\n  x\n\n```\ny\n```\n"
        let h = try HardeningEditor(source, caret: 0)
        #expect(h.view.string == "- a\n  ```\n  x\n\n\u{FFFC}\n", "\(h.state)")
        let attachment = try h.displayRange(of: "\u{FFFC}").location
        h.view.setSelectedRange(NSRange(location: attachment + 1, length: 0))
        h.command(#selector(NSResponder.deleteBackward(_:)))
        #expect(h.source == "- a\n  ```\n  x\n\n\n", "\(h.state)")
    }

    @Test("H01: a table typed row by row stays open until a blank line")
    func tableTypedRowByRow() throws {
        let h = try HardeningEditor("")
        h.type("| A | B |")
        #expect(h.source == "| A | B |", "\(h.state)")
        h.command(#selector(NSResponder.insertNewline(_:)))
        #expect(h.source == "| A | B |\n", "\(h.state)")
        h.type("| --- | --- |")
        #expect(h.source == "| A | B |\n| --- | --- |", "\(h.state)")
        #expect(h.view.string == h.source, "\(h.state)")

        h.command(#selector(NSResponder.insertNewline(_:)))
        #expect(h.source == "| A | B |\n| --- | --- |\n", "\(h.state)")
        #expect(h.view.string == h.source, "\(h.state)")
        #expect(h.coordinator.editingBlockRange != nil, "\(h.state)")

        h.type("| 1 | 2 |")
        #expect(h.source == "| A | B |\n| --- | --- |\n| 1 | 2 |", "\(h.state)")
        #expect(h.view.string == h.source, "\(h.state)")

        h.command(#selector(NSResponder.insertNewline(_:)))
        #expect(h.source == "| A | B |\n| --- | --- |\n| 1 | 2 |\n", "\(h.state)")
        #expect(h.view.string == h.source, "\(h.state)")

        h.command(#selector(NSResponder.insertNewline(_:)))
        #expect(h.source == "| A | B |\n| --- | --- |\n| 1 | 2 |\n\n", "\(h.state)")
        #expect(h.coordinator.editingBlockRange == nil, "\(h.state)")
    }

    @Test("H01: clicking into a table cell closes an automatically opened block")
    func tableCellClosesAutomaticBlock() throws {
        let h = try HardeningEditor("| A | B |\n| --- | --- |\n| 1 | 2 |\n\n", caret: 35)
        h.type("![a](1.png)")
        #expect(h.source == "| A | B |\n| --- | --- |\n| 1 | 2 |\n\n![a](1.png)", "\(h.state)")
        #expect(h.coordinator.editingBlockRange != nil, "\(h.state)")

        let cell = try h.openCell(row: 1, column: 0)
        #expect(h.source == "| A | B |\n| --- | --- |\n| 1 | 2 |\n\n![a](1.png)", "\(h.state)")
        #expect(h.coordinator.automaticBlock == nil, "\(h.state)")
        #expect(h.coordinator.editingBlockRange == nil, "\(h.state)")

        cell.textView.insertText("longer text", replacementRange: NSRange(location: 0, length: 1))
        #expect(h.source == "| A | B |\n| --- | --- |\n| longer text | 2 |\n\n![a](1.png)", "\(h.state)")
        #expect(h.coordinator.automaticBlock == nil, "\(h.state)")

        h.view.finishTableCellEditing()
        #expect(h.source == "| A | B |\n| --- | --- |\n| longer text | 2 |\n\n![a](1.png)", "\(h.state)")
        #expect(h.coordinator.automaticBlock == nil, "\(h.state)")
        #expect(h.coordinator.editingBlockRange == nil, "\(h.state)")
    }

    @Test("H01: importing an image does not open it while another block is open automatically")
    func imageImportDoesNotOpenAnotherBlock() throws {
        let folder = try HardeningFolder()
        defer { folder.remove() }
        let h = try HardeningEditor("Intro\n\nAfter", caret: 0, documentURL: folder.document)
        h.type("![a](1.png)")
        #expect(h.source == "![a](1.png)Intro\n\nAfter", "\(h.state)")
        #expect(h.coordinator.editingBlockRange != nil, "\(h.state)")

        h.coordinator.importImage(HardeningImages.png, ext: "png", at: NSRange(location: 20, length: 0))
        try #require(h.alerts.messages.isEmpty, "import failed: \(h.alerts.messages)")
        #expect(h.source == "![a](1.png)Intro\n\nAf![](note.assets/note-image.png)ter", "\(h.state)")
        #expect(h.coordinator.automaticBlock == nil, "\(h.state)")
        #expect(h.coordinator.editingBlockRange == nil, "\(h.state)")
    }

    @Test("H01: a source replacement that inserts a block does not open it while another block is open automatically")
    func sourceReplacementDoesNotOpenAnotherBlock() throws {
        let h = try HardeningEditor("Intro\n\nAfter", caret: 0)
        h.type("![a](1.png)")
        #expect(h.source == "![a](1.png)Intro\n\nAfter", "\(h.state)")
        #expect(h.coordinator.editingBlockRange != nil, "\(h.state)")

        h.coordinator.replaceSource(NSRange(location: 20, length: 3), "![b](2.png)", expectedRevision: h.coordinator.sourceRevision)
        #expect(h.source == "![a](1.png)Intro\n\nAf![b](2.png)", "\(h.state)")
        #expect(h.coordinator.automaticBlock == nil, "\(h.state)")
        #expect(h.coordinator.editingBlockRange == nil, "\(h.state)")
    }

    @Test("H01: typing after Return in an unclosed fence keeps the first bracket literal")
    func unclosedFenceKeepsBracketLiteral() throws {
        let h = try HardeningEditor("```\ncode", caret: 8)
        h.command(#selector(NSResponder.insertNewline(_:)))
        #expect(h.source == "```\ncode\n", "\(h.state)")
        #expect(h.coordinator.editingBlockRange == nil, "\(h.state)")
        h.type("(")
        #expect(h.source == "```\ncode\n(", "\(h.state)")
        h.type("x")
        #expect(h.source == "```\ncode\n(x", "\(h.state)")
        h.type(")")
        #expect(h.source == "```\ncode\n(x)", "\(h.state)")
    }

    @Test("H01: a bracket stays literal after leaving and re-entering an unclosed fence")
    func unclosedFenceReenteredKeepsBracketLiteral() throws {
        let source = "Intro\n\n```\ncode"
        let h = try HardeningEditor(source, caret: (source as NSString).length)
        h.view.setSelectedRange(NSRange(location: 6, length: 0))
        #expect(h.source == source, "\(h.state)")
        h.view.setSelectedRange(NSRange(location: (source as NSString).length, length: 0))
        #expect(h.source == source, "\(h.state)")
        h.type("(")
        #expect(h.source == "Intro\n\n```\ncode(", "\(h.state)")
        h.type("x")
        #expect(h.source == "Intro\n\n```\ncode(x", "\(h.state)")
        h.type(")")
        #expect(h.source == "Intro\n\n```\ncode(x)", "\(h.state)")
    }

    @Test("H01: arrow keys out of a typed fence and back leave one Backspace to delete one character")
    func arrowKeysOutAndBackThenBackspace() throws {
        let h = try HardeningEditor("Intro\n\n\n\nAfter", caret: 7)
        h.type("```")
        let fence = "Intro\n\n```\n\nAfter"
        #expect(h.source == fence, "\(h.state)")
        #expect(h.coordinator.editingBlockRange != nil, "\(h.state)")
        for _ in 0..<4 {
            h.command(#selector(NSResponder.moveLeft(_:)))
            #expect(h.source == fence, "\(h.state)")
        }
        #expect(h.coordinator.editingBlockRange == nil, "\(h.state)")
        for _ in 0..<4 {
            h.command(#selector(NSResponder.moveRight(_:)))
            #expect(h.source == fence, "\(h.state)")
        }
        h.command(#selector(NSResponder.deleteBackward(_:)))
        #expect(h.source == "Intro\n\n``\n\nAfter", "\(h.state)")
    }

    @Test("H01: Backspace between two paired characters in code deletes only the one before the caret",
          arguments: [("```\nfoo()\n", 8, "```\nfoo)\n"), ("Intro\n\n```\n\nAfter", 9, "Intro\n\n``\n\nAfter")])
    func backspaceInCodeDeletesOneCharacter(source: String, caret: Int, expected: String) throws {
        let h = try HardeningEditor(source, caret: caret)
        h.command(#selector(NSResponder.deleteBackward(_:)))
        #expect(h.source == expected, "\(h.state)")
    }

    @Test("H01: a list item after an unclosed fence still continues its list")
    func listItemAfterUnclosedFence() throws {
        let source = "- a\n  ```\n  x\n- b"
        let h = try HardeningEditor(source, caret: (source as NSString).length)
        h.command(#selector(NSResponder.insertNewline(_:)))
        #expect(h.source == source + "\n- ", "\(h.state)")
    }

    @Test("H01: a block typed while another one is open through Edit stays open",
          arguments: [("see ![alt](pic.png) done", 0, "see ![alt](pic.png) done"),
                      ("```\nf(x)\n```", 1, "```\nf(x)\n``"),
                      ("| A | B |\n| --- | --- |\n| 1 | 2 |", 2, "| A | B |\n| --- | --- |\n| 1 | 2")])
    func blockTypedDuringEditSession(typed: String, backspaces: Int, expected: String) throws {
        let start = "```\nq\n```\n\n"
        let h = try HardeningEditor(start, caret: 11)
        h.coordinator.beginBlockEditing(NSRange(location: 0, length: 9))
        try #require(h.view.string == start, "\(h.state)")
        h.view.setSelectedRange(NSRange(location: 11, length: 0))
        for key in typed {
            if key == "\n" { h.command(#selector(NSResponder.insertNewline(_:))) } else { h.type(String(key)) }
        }
        #expect(h.source == start + typed, "\(h.state)")
        for _ in 0..<backspaces { h.command(#selector(NSResponder.deleteBackward(_:))) }
        #expect(h.source == start + expected, "\(h.state)")
    }

    @Test("H01: a block opened through Edit stays open until Done when it is changed from outside")
    func editSessionSurvivesEditFromOutside() throws {
        let table = "| A | B |\n| --- | --- |\n| 1 | 2 |"
        let h = try HardeningEditor("Intro\n\n" + table + "\n\nAfter", caret: 0)
        h.coordinator.beginBlockEditing(NSRange(location: 7, length: (table as NSString).length))
        h.view.setSelectedRange(NSRange(location: 7 + (table as NSString).length + 1, length: 0))
        h.type("| 3 | 4 |")
        #expect(h.source == "Intro\n\n" + table + "\n| 3 | 4 |\nAfter", "\(h.state)")
        h.view.setSelectedRange(NSRange(location: 2, length: 0))
        #expect(h.coordinator.editingBlockRange != nil, "\(h.state)")
        #expect(h.view.string == h.source, "\(h.state)")
    }

    @Test("H01: an image typed on a new line below a block that is open through Edit keeps its text",
          arguments: ["", "\n\nAfter"])
    func imageBelowEditSession(rest: String) throws {
        let code = "```\nq\n```"
        let h = try HardeningEditor(code + rest, caret: 0)
        h.coordinator.beginBlockEditing(NSRange(location: 0, length: 9))
        h.view.setSelectedRange(NSRange(location: 9, length: 0))
        h.command(#selector(NSResponder.insertNewline(_:)))
        h.type("see ![alt](pic.png) done")
        #expect(h.source == code + "\nsee ![alt](pic.png) done" + rest, "\(h.state)")
    }

    @Test("H01: a fence typed above a block that is open through Edit keeps the caret in place")
    func fenceAboveEditSession() throws {
        let h = try HardeningEditor("\n\n```\nq\n```\n", caret: 0)
        h.coordinator.beginBlockEditing(NSRange(location: 2, length: 9))
        h.view.setSelectedRange(NSRange(location: 0, length: 0))
        h.type("```js")
        #expect(h.source == "```js\n\n```\nq\n```\n", "\(h.state)")
        #expect(h.coordinator.sourceSelection == NSRange(location: 5, length: 0), "\(h.state)")
    }

    @Test("H01: Undo and Redo of each step of a typed fence")
    func undoRedoStepsOfTypedFence() throws {
        let h = try HardeningEditor("Intro\n\n\n\nAfter", caret: 7)
        h.undoManager.groupsByEvent = true
        h.event { h.type("`") }
        #expect(h.source == "Intro\n\n``\n\nAfter", "\(h.state)")
        h.event { h.type("`") }
        #expect(h.source == "Intro\n\n``\n\nAfter", "\(h.state)")
        h.event { h.type("`") }
        let fence = "Intro\n\n```\n\nAfter"
        #expect(h.source == fence, "\(h.state)")
        #expect(h.coordinator.editingBlockRange == NSRange(location: 7, length: 10), "\(h.state)")

        let start = "Intro\n\n\n\nAfter"
        h.undoManager.undo()
        #expect(h.source == start, "\(h.state)")
        #expect(h.coordinator.editingBlockRange == nil, "\(h.state)")
        h.undoManager.redo()
        #expect(h.source == fence, "\(h.state)")
        #expect(h.coordinator.editingBlockRange == NSRange(location: 7, length: 10), "\(h.state)")

        h.undoManager.undo()
        #expect(h.source == start, "\(h.state)")
        h.undoManager.undo()
        #expect(h.source == start, "\(h.state)")
        h.undoManager.redo()
        #expect(h.source == fence, "\(h.state)")
        h.undoManager.redo()
        #expect(h.source == fence, "\(h.state)")
        #expect(h.coordinator.editingBlockRange == NSRange(location: 7, length: 10), "\(h.state)")
    }

    @Test("H01: one Backspace after a pasted closed block deletes one backtick")
    func pastedClosedBlockBackspace() throws {
        let h = try HardeningEditor("Intro\n\n\n\nAfter", caret: 7)
        h.paste("```swift\nlet x = 1\n```")
        #expect(h.source == "Intro\n\n```swift\nlet x = 1\n```\n\nAfter", "\(h.state)")
        #expect(h.coordinator.editingBlockRange != nil, "\(h.state)")
        h.command(#selector(NSResponder.deleteBackward(_:)))
        #expect(h.source == "Intro\n\n```swift\nlet x = 1\n``\n\nAfter", "\(h.state)")
    }
}
