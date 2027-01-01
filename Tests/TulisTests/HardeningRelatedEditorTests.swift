import AppKit
import Testing
import TulisCore
@testable import Tulis

// Cases that a shallow fix would miss: each one shares its cause with a test in the other Hardening files.

struct HardeningKeyCase: Sendable, CustomTestStringConvertible {
    enum Key: Sendable {
        case type(String), paste(String), enter, tab, backspace
    }

    let name: String
    let source: String
    let caret: Int
    let keys: [Key]
    let expected: String
    var testDescription: String { name }
}

extension HardeningEditor {
    func press(_ keys: [HardeningKeyCase.Key]) {
        for key in keys {
            switch key {
            case .type(let text): type(text)
            case .paste(let text): paste(text)
            case .enter: command(#selector(NSResponder.insertNewline(_:)))
            case .tab: command(#selector(NSResponder.insertTab(_:)))
            case .backspace: command(#selector(NSResponder.deleteBackward(_:)))
            }
        }
    }

    /// Undoes everything; the cap keeps a broken history from hanging the run.
    func undoAll() {
        var count = 0
        while undoManager.canUndo, count < 200 { undoManager.undo(); count += 1 }
    }
}

@MainActor
@Suite("Hardening H01: related cases", .serialized)
struct HardeningRelatedFenceTests {
    private nonisolated static let notes = "Intro\n\n\n\nAfter one\n\nAfter two"
    private static let notesWithFence = "Intro\n\n```\n\nAfter one\n\nAfter two"
    private nonisolated static let withLaterBlock = "Intro\n\n\n\nMiddle\n\n```swift\nlet x = 1\n```\n\nAfter"

    nonisolated static let blocksWhileTyping: [HardeningKeyCase] = [
        // The later block's closing fence closes the new one, so checking for unclosed fences is not enough.
        HardeningKeyCase(name: "Backspace, closed block further down", source: withLaterBlock, caret: 7,
                         keys: [.type("```"), .backspace],
                         expected: "Intro\n\n``\n\nMiddle\n\n```swift\nlet x = 1\n```\n\nAfter"),
        HardeningKeyCase(name: "language, closed block further down", source: withLaterBlock, caret: 7,
                         keys: [.type("```js")],
                         expected: "Intro\n\n```js\n\nMiddle\n\n```swift\nlet x = 1\n```\n\nAfter"),
        HardeningKeyCase(name: "Backspace right after typing the closing fence", source: "", caret: 0,
                         keys: [.type("```"), .enter, .type("x"), .enter, .type("```"), .backspace],
                         expected: "```\nx\n``"),
        HardeningKeyCase(name: "brackets in indented code", source: "Intro\n\n", caret: 7,
                         keys: [.tab, .type("f(x)")], expected: "Intro\n\n\tf(x)"),
        HardeningKeyCase(name: "Backspace in indented code", source: "Intro\n\n", caret: 7,
                         keys: [.tab, .type("hello"), .backspace], expected: "Intro\n\n\thell"),
        HardeningKeyCase(name: "path typed into an existing empty image", source: "![alt]()", caret: 7,
                         keys: [.type("abc.png")], expected: "![alt](abc.png)"),
        HardeningKeyCase(name: "header cell of a table without outer pipes", source: "Intro\n\nA | B\n--- | ---\n1 | 2\n\nAfter", caret: 7,
                         keys: [.type("xy")], expected: "Intro\n\nxyA | B\n--- | ---\n1 | 2\n\nAfter"),
        HardeningKeyCase(name: "tilde fence", source: notes, caret: 7,
                         keys: [.type("~~~"), .backspace], expected: "Intro\n\n~~\n\nAfter one\n\nAfter two"),
        HardeningKeyCase(name: "fence in a list item", source: "- a\n  \n\nAfter one\n\nAfter two", caret: 6,
                         keys: [.type("```"), .backspace], expected: "- a\n  ``\n\nAfter one\n\nAfter two"),
        HardeningKeyCase(name: "fence in a quote", source: "> \n> b\n\nAfter", caret: 2,
                         keys: [.type("```"), .backspace], expected: "> ``\n> b\n\nAfter"),
        HardeningKeyCase(name: "pasted unclosed fence", source: notes, caret: 7,
                         keys: [.paste("```swift\nlet x = 1"), .backspace],
                         expected: "Intro\n\n```swift\nlet x = \n\nAfter one\n\nAfter two"),
    ]

    @Test("H01: a block that is being typed takes each key where the caret is", arguments: blocksWhileTyping)
    func blockBeingTyped(_ sample: HardeningKeyCase) throws {
        let h = try HardeningEditor(sample.source, caret: sample.caret)
        h.press(sample.keys)
        withKnownIssue("H01") {
            #expect(h.source == sample.expected, "\(h.state)")
        }
    }

    @Test("H01: Backspace at the end of a note with an unclosed fence deletes one character")
    func backspaceInLoadedUnclosedFence() throws {
        let h = try HardeningEditor(Self.notesWithFence, caret: (Self.notesWithFence as NSString).length)
        h.command(#selector(NSResponder.deleteBackward(_:)))
        withKnownIssue("H01") {
            #expect(h.source == "Intro\n\n```\n\nAfter one\n\nAfter tw", "\(h.state)")
        }
    }

    @Test("H01: an unclosed fence in an opened note stays visible, including the fence line")
    func loadedUnclosedFenceIsVisible() throws {
        let h = try HardeningEditor(Self.notesWithFence, caret: 0)
        withKnownIssue("H01") {
            #expect(h.view.string == Self.notesWithFence, "\(h.state)")
        }
    }

    nonisolated static let closedBlocks: [HardeningDisplayPair] = [
        HardeningDisplayPair(source: "> ```\n> code\n> ```\n\nAfter", expected: "\u{FFFC}\n\nAfter"),
        HardeningDisplayPair(source: "- a\n  ```\n  code\n  ```\n\nAfter", expected: "- a\n  \u{FFFC}\n\nAfter"),
        HardeningDisplayPair(source: "    code\n\nAfter", expected: "    \u{FFFC}\nAfter"),
    ]

    @Test("H01: closed blocks in quotes and lists, and indented code, are still folded", arguments: closedBlocks)
    func closedBlocksAreFolded(_ sample: HardeningDisplayPair) throws {
        let h = try HardeningEditor(sample.source, caret: (sample.source as NSString).length)
        #expect(h.view.string == sample.expected, "\(h.state)")
    }

    @Test("H01c: an image reference typed by hand renders as one image block once the caret leaves it")
    func typedImageRendersAfterCaretLeaves() throws {
        let h = try HardeningEditor("\n\nnext")
        h.type("![alt](abc.png)")
        h.view.setSelectedRange(NSRange(location: h.view.string.utf16.count, length: 0))
        withKnownIssue("H01c") {
            #expect(h.view.string == "\u{FFFC}\n\nnext", "\(h.state)")
        }
    }
}

struct HardeningDisplayPair: Sendable, CustomTestStringConvertible {
    let source: String
    let expected: String
    var testDescription: String { source.debugDescription }
}

@MainActor
@Suite("Hardening H02 to H10: related cases", .serialized)
struct HardeningRelatedEditorTests {
    private static let none = HardeningEditor.noReplacement
    private static let namedTable = "Intro\n\n| Name | Value |\n| --- | --- |\n| old | data |\n\nAfter\n"
    private static let blocks = "**bold** and\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\nend"

    // MARK: H02

    @Test("H02: Underline and Align Center add no undo step")
    func attributeCommandsAddNoUndoStep() throws {
        let h = try HardeningEditor("Keep **this** sentence.")
        try h.select(displayed: "Keep")
        h.view.underline(nil)
        h.view.alignCenter(nil)
        withKnownIssue("H02") {
            #expect(!h.undoManager.canUndo, "\(h.state)")
        }
    }

    // MARK: H03

    // Below the table, positions computed before the cell was typed into are off by the length of that typing.
    @Test("H03: text inserted below the table while a cell has unsaved typing lands where it was dropped")
    func textInsertionBelowTable() throws {
        let h = try HardeningEditor(Self.namedTable)
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.insertText("longer", replacementRange: NSRange(location: 0, length: 3))
        let target = NSRange(location: try h.displayRange(of: "After").location, length: 0)
        _ = h.view.shouldChangeText(in: target, replacementString: "HEADER ")
        withKnownIssue("H03") {
            try h.typeInCell(row: 1, column: 0, "!")
            #expect(h.source == "Intro\n\n| Name | Value |\n| --- | --- |\n| longer! | data |\n\nHEADER After\n", "\(h.state)")
        }
    }

    @Test("H03: an image imported below the table while a cell has unsaved typing lands where it was dropped")
    func imageImportBelowTable() throws {
        let folder = try HardeningFolder()
        defer { folder.remove() }
        let h = try HardeningEditor(Self.namedTable, documentURL: folder.document)
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.insertText("longer", replacementRange: NSRange(location: 0, length: 3))
        let target = NSRange(location: try h.displayRange(of: "After").location, length: 0)
        h.coordinator.importImage(HardeningImages.png, ext: "png", at: target)
        try #require(h.alerts.messages.isEmpty, "import failed: \(h.alerts.messages)")
        withKnownIssue("H03") {
            try h.typeInCell(row: 1, column: 0, "!")
            #expect(h.source == "Intro\n\n| Name | Value |\n| --- | --- |\n| longer! | data |\n\n![](note.assets/note-image.png)After\n", "\(h.state)")
        }
    }

    // MARK: H04

    @Test("H04: typing over text after a bold word, selected from outside its paragraph, keeps the bold marker")
    func replacingAfterBoldKeepsMarker() throws {
        let h = try HardeningEditor("**bold** text\n\nelsewhere", caret: 15)
        try h.select(displayed: " text")
        h.insert("!")
        withKnownIssue("H04") {
            #expect(h.source == "**bold**!\n\nelsewhere", "\(h.state)")
        }
    }

    @Test("H04: Backspace on a selected line break above a heading keeps the heading marker")
    func deletingLineBreakKeepsHeadingMarker() throws {
        let h = try HardeningEditor("Intro\n\n## Heading")
        h.view.setSelectedRange(NSRange(location: 6, length: 1))
        h.command(#selector(NSResponder.deleteBackward(_:)))
        withKnownIssue("H04") {
            #expect(h.source == "Intro\n## Heading", "\(h.state)")
        }
    }

    @Test("H04: forward delete removes a whole emoji")
    func forwardDeleteRemovesWholeEmoji() throws {
        let h = try HardeningEditor("a🙂b", caret: 1)
        h.command(#selector(NSResponder.deleteForward(_:)))
        #expect(h.source == "ab", "\(h.state)")
    }

    // MARK: H07

    // AppKit keeps its own undo entry for the marked text. Undoing it raises an exception that ends the process,
    // so this runs in a child process.
    @Test("H07b: undoing a CJK commit and the typing after it restores the note without an exception")
    func undoAfterInsertTextCommit() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                let h = try HardeningEditor("hello ", caret: 6)
                h.view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: HardeningEditor.noReplacement)
                h.view.insertText("日本", replacementRange: HardeningEditor.noReplacement)
                h.insert("!")
                h.undoAll()
                try #require(h.source == "hello ", "\(h.state)")
            }
        }
    }

    @Test("H07b: a CJK commit through unmarkText and the typing after it can be undone")
    func undoAfterUnmarkCommit() throws {
        let h = try HardeningEditor("hello ", caret: 6)
        h.view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
        h.view.unmarkText()
        try #require(h.source == "hello 日本", "\(h.state)")
        h.insert("!")
        h.undoAll()
        #expect(h.source == "hello ", "\(h.state)")
    }

    @Test("H07b: the steps before a composition can still be undone after it", arguments: [true, false])
    func compositionKeepsEarlierUndoSteps(commits: Bool) throws {
        let h = try HardeningEditor("hello ", caret: 6)
        h.undoManager.groupsByEvent = true
        h.event { h.paste("big ") }
        h.event {
            h.view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
            if commits { h.view.insertText("日本", replacementRange: Self.none) } else { h.view.cancelOperation(nil) }
        }
        try #require(h.source == (commits ? "hello big 日本" : "hello big "), "\(h.state)")
        if commits {
            h.undoManager.undo()
            #expect(h.source == "hello big ", "\(h.state)")
        }
        h.undoManager.undo()
        #expect(h.source == "hello ", "\(h.state)")
    }

    @Test("H07b: the same character typed twice right after a commit is inserted twice")
    func repeatedCharacterAfterCommit() throws {
        let h = try HardeningEditor("caf", caret: 3)
        h.view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.none)
        h.view.insertText("é", replacementRange: Self.none)
        h.insert("é")
        h.insert("é")
        #expect(h.source == "cafééé", "\(h.state)")
    }

    @Test("H07a: clearing marked text that replaced a selection brings the selected text back")
    func clearedCompositionRestoresSelection() throws {
        let h = try HardeningEditor("hello world")
        try h.select(displayed: "world")
        h.view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.none)
        h.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.none)
        #expect(h.source == "hello world", "\(h.state)")
        #expect(h.view.string == "hello world", "\(h.state)")
        #expect(!h.view.hasMarkedText(), "\(h.state)")
    }

    @Test("H07a: clearing marked text without a composition keeps the selected text")
    func emptyMarkedTextKeepsSelection() throws {
        let h = try HardeningEditor("hello world")
        try h.select(displayed: "world")
        h.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.none)
        #expect(h.source == "hello world", "\(h.state)")
        #expect(!h.coordinator.isMarkedTextActive, "\(h.state)")
    }

    @Test("H07b: a commit that leaves the source unchanged refreshes the screen", arguments: ["hello world", "world"])
    func unchangedCommitRefreshesScreen(selected: String) throws {
        let h = try HardeningEditor("hello world")
        try h.select(displayed: selected)
        h.view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.none)
        h.view.insertText(selected, replacementRange: Self.none)
        #expect(h.source == "hello world", "\(h.state)")
        #expect(h.view.string == "hello world", "\(h.state)")
        #expect(h.view.selectedRange() == NSRange(location: 11, length: 0), "\(h.state)")
    }

    @Test("H07: Undo during a composition keeps the caret position for Redo")
    func redoAfterUndoDuringComposition() throws {
        let h = try HardeningEditor("hello", caret: 5)
        h.undoManager.groupsByEvent = true
        h.event { h.paste(" world") }
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
        h.undoManager.undo()
        try #require(h.source == "hello", "\(h.state)")
        h.undoManager.redo()
        #expect(h.source == "hello world", "\(h.state)")
        #expect(h.coordinator.sourceSelection == NSRange(location: 11, length: 0), "\(h.state)")
    }

    @Test("H07: a composition that starts while a cell has unsaved typing lands at the caret")
    func compositionAfterCellTyping() throws {
        let h = try HardeningEditor(Self.namedTable)
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.insertText("longer", replacementRange: NSRange(location: 0, length: 3))
        let target = NSRange(location: try h.displayRange(of: "After").location, length: 0)
        h.view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: target)
        h.view.insertText("日本", replacementRange: Self.none)
        #expect(h.source == "Intro\n\n| Name | Value |\n| --- | --- |\n| longer | data |\n\n日本After\n", "\(h.state)")
    }

    @Test("H07c: after Replace is refused during a composition, the editor is not left in Replace mode")
    func refusedReplaceLeavesEditorUsable() throws {
        let h = try HardeningEditor(Self.blocks, caret: (Self.blocks as NSString).length)
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
        try #require(h.view.hasMarkedText(), "\(h.state)")
        h.coordinator.beginFindReplacement()
        h.coordinator.endFindReplacement()
        #expect(!h.coordinator.isFindReplacementBatch)
        #expect(h.view.allowsUndo)
        h.view.unmarkText()
        #expect(h.source == Self.blocks + "かな", "\(h.state)")
    }

    // MARK: H10c

    nonisolated static let crlfKeys: [HardeningKeyCase] = [
        HardeningKeyCase(name: "typing after Enter", source: "one\r\ntwo", caret: 3, keys: [.enter, .type("x")], expected: "one\r\nx\r\ntwo"),
        HardeningKeyCase(name: "Enter at the end", source: "one\r\ntwo", caret: 8, keys: [.enter], expected: "one\r\ntwo\r\n"),
    ]

    @Test("H10c: Enter in the last item of a CRLF list continues the list with CRLF")
    func enterInLastCRLFListItem() throws {
        let h = try HardeningEditor("- a\r\n- b", caret: 8)
        h.press([.enter])
        #expect(h.source == "- a\r\n- b\r\n- ", "\(h.state)")
    }

    @Test("H10c: Enter in a CRLF note keeps CRLF and puts the caret after the whole line break", arguments: crlfKeys)
    func enterInCRLFNote(_ sample: HardeningKeyCase) throws {
        let h = try HardeningEditor(sample.source, caret: sample.caret)
        h.press(sample.keys)
        withKnownIssue("H10c") {
            #expect(h.source == sample.expected, "\(h.state)")
        }
    }
}

extension HardeningEditor {
    /// Types at the end of a cell, in the open cell editor if there is one, and closes it.
    func typeInCell(row: Int, column: Int, _ text: String) throws {
        let cell = try view.activeTableCell ?? openCell(row: row, column: column)
        typeAtEnd(of: cell, text)
        view.finishTableCellEditing()
    }
}
