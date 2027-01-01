import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
private extension HardeningEditor {
    static func keyboard(_ source: String = "", caret: Int = 0) throws -> HardeningEditor {
        let editor = try HardeningEditor(source, caret: caret)
        editor.undoManager.groupsByEvent = true
        editor.event {}
        return editor
    }

    func press(_ text: String) {
        for character in text { event { type(String(character)) } }
    }

    func moveCaret(to location: Int) {
        event { view.setSelectedRange(NSRange(location: location, length: 0)) }
    }

    /// The source before the first Undo and after each one. Capped so a broken history cannot hang the run.
    func undoStates() -> [String] {
        var states = [source]
        while undoManager.canUndo && states.count < 200 {
            undoManager.undo()
            states.append(source)
        }
        return states
    }

    func redoStates() -> [String] {
        var states = [source]
        while undoManager.canRedo && states.count < 200 {
            undoManager.redo()
            states.append(source)
        }
        return states
    }
}

/// Something other than typing that happens between two bursts of typing in the same word.
enum TypingInterruption: String, CaseIterable, Sendable {
    case enter, backspace, paste, heading, checkbox, undo, redo, caretRoundTrip, drop, replaceAll, composition
}

/// Edits that already form exactly one undo step and must stay that way.
enum SingleStepEdit: String, CaseIterable, Sendable {
    case backspace, enter, paste, bold
}

@Suite("Hardening: undo per word", .serialized)
@MainActor
struct HardeningUndoTests {
    @Test("H16: typing two words undoes one word at a time")
    func typingUndoesPerWord() throws {
        let h = try HardeningEditor.keyboard()
        h.press("one two")
        try #require(h.source == "one two", "\(h.state)")
        let states = h.undoStates()
        withKnownIssue("H16") {
            #expect(states == ["one two", "one ", ""])
        }
    }

    @Test("H16: redo replays typing one word at a time")
    func redoReplaysPerWord() throws {
        let h = try HardeningEditor.keyboard()
        h.press("one two")
        try #require(h.source == "one two", "\(h.state)")
        try #require(h.undoStates().last == "", "\(h.state)")
        let states = h.redoStates()
        withKnownIssue("H16") {
            #expect(states == ["", "one ", "one two"])
        }
    }

    @Test("H16: undoing all typing returns to the empty document and redo restores it")
    func undoAndRedoOfTypingReachBothEnds() throws {
        let h = try HardeningEditor.keyboard()
        h.press("one two")
        try #require(h.source == "one two", "\(h.state)")
        #expect(h.undoStates().last == "")
        #expect(h.redoStates().last == "one two")
        #expect(h.view.string == "one two")
    }

    @Test("H16: undo restores the caret to where the step's first character was typed")
    func undoRestoresCaretBeforeTheStep() throws {
        let h = try HardeningEditor.keyboard("alpha beta", caret: 6)
        h.press("new ")
        try #require(h.source == "alpha new beta", "\(h.state)")
        h.undoManager.undo()
        let source = h.source
        let selection = h.coordinator.sourceSelection
        withKnownIssue("H16") {
            #expect(source == "alpha beta")
        }
        withKnownIssue("H16") {
            #expect(selection == NSRange(location: 6, length: 0))
        }
    }

    @Test("H16: undoing one typed character restores the caret before it")
    func undoOfOneCharacterRestoresCaret() throws {
        let h = try HardeningEditor.keyboard("alpha beta", caret: 5)
        h.press("!")
        try #require(h.source == "alpha! beta", "\(h.state)")
        h.undoManager.undo()
        #expect(h.source == "alpha beta")
        #expect(h.coordinator.sourceSelection == NSRange(location: 5, length: 0))
    }

    @Test("H16: moving the caret ends the step, even in the middle of a word")
    func caretMoveEndsTheStep() throws {
        let h = try HardeningEditor.keyboard()
        h.press("abc")
        h.moveCaret(to: 1)
        h.press("X")
        try #require(h.source == "aXbc", "\(h.state)")
        h.undoManager.undo()
        // A fix that merged the new typing into the earlier word would remove "abc" too.
        #expect(h.source == "abc")
        let rest = h.undoStates()
        withKnownIssue("H16") {
            #expect(rest == ["abc", ""])
        }
    }

    @Test("H16: changing the selection ends the step")
    func selectionChangeEndsTheStep() throws {
        let h = try HardeningEditor.keyboard()
        h.press("ab")
        h.event { h.view.setSelectedRange(NSRange(location: 0, length: 1)) }
        h.moveCaret(to: 2)
        h.press("cd")
        try #require(h.source == "abcd", "\(h.state)")
        let states = h.undoStates()
        withKnownIssue("H16") {
            #expect(states == ["abcd", "ab", ""])
        }
    }

    @Test("H16: changing the selection alone adds no undo step")
    func selectionChangeAddsNoStep() throws {
        let h = try HardeningEditor.keyboard("ab", caret: 2)
        h.event { h.view.setSelectedRange(NSRange(location: 0, length: 1)) }
        h.moveCaret(to: 2)
        #expect(h.source == "ab")
        #expect(!h.undoManager.canUndo)
    }

    @Test("H16: typing after another edit starts a new step, even in the middle of a word", arguments: TypingInterruption.allCases)
    func typingAfterAnInterruptionStartsANewStep(_ interruption: TypingInterruption) throws {
        let start = interruption == .checkbox ? "\n\n- [ ] task" : ""
        let h = try HardeningEditor.keyboard(start)
        let afterInterruption: String
        switch interruption {
        case .enter:
            h.press("ab")
            h.event { h.command(#selector(NSResponder.insertNewline(_:))) }
            afterInterruption = "ab\n"
        case .backspace:
            h.press("abx")
            h.event { h.command(#selector(NSResponder.deleteBackward(_:))) }
            afterInterruption = "ab"
        case .paste:
            h.press("ab")
            h.event { h.paste("XY") }
            afterInterruption = "abXY"
        case .heading:
            h.press("ab")
            let item = NSMenuItem()
            item.tag = 1
            h.event { h.view.setParagraphHeading(item) }
            afterInterruption = "# ab"
        case .checkbox:
            h.press("ab")
            let checkbox = try #require(MarkdownAnalysis(source: h.source).listItems.first?.checkboxRange, "\(h.state)")
            h.event { h.coordinator.replaceSource(checkbox, "[x]", expectedRevision: h.coordinator.sourceRevision) }
            afterInterruption = "ab\n\n- [x] task"
        case .undo:
            // The paste gives Undo something to undo that is the same single step before and after the fix.
            h.press("ab")
            h.event { h.paste("XY") }
            h.undoManager.undo()
            afterInterruption = "ab"
        case .redo:
            h.press("ab")
            h.undoManager.undo()
            h.undoManager.redo()
            afterInterruption = "ab"
        case .caretRoundTrip:
            h.press("ab")
            h.moveCaret(to: 0)
            h.moveCaret(to: 2)
            afterInterruption = "ab"
        case .drop:
            h.press("ab")
            h.event { _ = h.view.shouldChangeText(in: NSRange(location: 2, length: 0), replacementString: "XY") }
            afterInterruption = "abXY"
        case .replaceAll:
            h.press("ab")
            h.event {
                h.coordinator.beginFindReplacement()
                h.view.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 1), with: "x")
                h.view.setSelectedRange(NSRange(location: 2, length: 0))
                h.coordinator.endFindReplacement()
            }
            afterInterruption = "xb"
        case .composition:
            h.press("ab")
            h.event {
                h.view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: HardeningEditor.noReplacement)
                h.view.unmarkText()
            }
            afterInterruption = "ab日本"
        }
        try #require(h.source == afterInterruption, "\(interruption): \(h.state)")
        h.press("cd")
        let typed = interruption == .checkbox ? "abcd\n\n- [x] task" : afterInterruption + "cd"
        try #require(h.source == typed, "\(interruption): \(h.state)")

        h.undoManager.undo()
        let afterOneUndo = h.source
        withKnownIssue("H16") {
            #expect(afterOneUndo == afterInterruption, "\(interruption)")
        }
        #expect(h.undoStates().last == start, "\(interruption)")
    }

    @Test("H16: typing after the file changed outside the app undoes back to the new text")
    func typingAfterAnExternalChangeIsANewStep() throws {
        let h = try HardeningEditor.keyboard()
        h.press("ab")
        h.event {
            h.box.value = "abZ"
            h.coordinator.synchronize(source: "abZ", documentURL: nil)
        }
        try #require(h.coordinator.sourceSelection == NSRange(location: 2, length: 0), "\(h.state)")
        h.press("cd")
        try #require(h.source == "abcdZ", "\(h.state)")
        let states = h.undoStates()
        #expect(states.last == "abZ")
        withKnownIssue("H16") {
            #expect(states == ["abcdZ", "abZ"])
        }
    }

    // NSDocument counts undo registrations to know about unsaved changes, so a step must not grow across a save.
    @Test("H16: typing after a save is a new step and marks the document as edited")
    func typingAfterASaveIsANewStep() throws {
        let h = try HardeningEditor.keyboard()
        let document = NSDocument()
        let controller = NSWindowController(window: h.window)
        document.addWindowController(controller)
        defer { document.removeWindowController(controller) }
        try #require(h.undoManager === document.undoManager, "the editor does not use the document's undo manager")
        h.press("ab")
        try #require(document.isDocumentEdited)
        document.updateChangeCount(.changeCleared)
        h.press("c")
        #expect(document.isDocumentEdited)
        h.press("d")
        let states = h.undoStates()
        withKnownIssue("H16") {
            #expect(states == ["abcd", "ab", ""])
        }
    }

    @Test("H16: auto-paired characters belong to the word they are typed in",
          arguments: [("(a) b", "(a) "), ("**bold** x", "**bold** ")])
    func autoPairsUndoPerWord(typed: String, firstWord: String) throws {
        let h = try HardeningEditor.keyboard()
        h.press(typed)
        try #require(h.source == typed, "\(h.state)")
        let undone = h.undoStates()
        withKnownIssue("H16") {
            #expect(undone == [typed, firstWord, ""])
        }
        let redone = h.redoStates()
        withKnownIssue("H16") {
            #expect(redone == ["", firstWord, typed])
        }
    }

    @Test("H16: typing over text that a bracket just wrapped is a new step")
    func typingAfterWrappingASelection() throws {
        let h = try HardeningEditor.keyboard("alpha beta gamma")
        try h.event { try h.select(displayed: "beta") }
        h.press("(x")
        try #require(h.source == "alpha (x) gamma", "\(h.state)")
        #expect(h.undoStates() == ["alpha (x) gamma", "alpha (beta) gamma", "alpha beta gamma"])
    }

    @Test("H16: typing in an open code block undoes per word")
    func codeBlockTypingUndoesPerWord() throws {
        let start = "```\nx\n```\n\nend"
        let h = try HardeningEditor.keyboard(start, caret: 14)
        h.event { h.coordinator.beginBlockEditing(NSRange(location: 0, length: 9)) }
        h.moveCaret(to: 5)
        h.press("a b")
        try #require(h.source == "```\nxa b\n```\n\nend", "\(h.state)")
        let states = h.undoStates()
        withKnownIssue("H16") {
            #expect(states == ["```\nxa b\n```\n\nend", "```\nxa \n```\n\nend", start])
        }
    }

    // Dictation and text services insert several characters at once.
    @Test("H16: text inserted in one call is its own step")
    func multiCharacterInsertionIsItsOwnStep() throws {
        let h = try HardeningEditor.keyboard()
        h.press("ab")
        h.event { h.insert(" brave new") }
        h.press("cd")
        try #require(h.source == "ab brave newcd", "\(h.state)")
        let states = h.undoStates()
        withKnownIssue("H16") {
            #expect(states == ["ab brave newcd", "ab brave new", "ab", ""])
        }
    }

    @Test("H16: a table cell session after typing is its own step, and the typing before it is one step")
    func tableCellSessionAfterTyping() throws {
        let table = "| a | b |\n| --- | --- |\n| 1 | 2 |"
        let h = try HardeningEditor.keyboard("\n\n" + table)
        h.press("ab")
        let typed = "ab\n\n" + table
        try #require(h.source == typed, "\(h.state)")
        let range = try #require(MarkdownAnalysis(source: h.source).tables.first?.range, "\(h.state)")
        try #require(h.coordinator.beginTableCellEditing(range))
        h.event { h.coordinator.publishTableCell("| a | b |\n| --- | --- |\n| 1x | 2 |") }
        h.coordinator.finishTableCellEditing()
        try #require(h.source == "ab\n\n| a | b |\n| --- | --- |\n| 1x | 2 |", "\(h.state)")

        h.undoManager.undo()
        #expect(h.source == typed)
        h.undoManager.undo()
        let afterSecondUndo = h.source
        withKnownIssue("H16") {
            #expect(afterSecondUndo == "\n\n" + table)
        }
    }

    @Test("H16: typing over a selection is part of the step it starts")
    func typingOverASelectionUndoesWithIt() throws {
        let original = "alpha beta gamma"
        let h = try HardeningEditor.keyboard(original)
        try h.event { try h.select(displayed: "beta") }
        h.press("delta")
        try #require(h.source == "alpha delta gamma", "\(h.state)")
        h.undoManager.undo()
        let source = h.source
        let selection = h.coordinator.sourceSelection
        withKnownIssue("H16") {
            #expect(source == original)
        }
        withKnownIssue("H16") {
            #expect(selection == NSRange(location: 6, length: 4))
        }
        #expect(h.undoStates().last == original)
    }

    @Test("H16: Backspace, Enter, paste and formatting commands each stay one step", arguments: SingleStepEdit.allCases)
    func singleStepEditsStaySingle(_ edit: SingleStepEdit) throws {
        let (start, caret, expected): (String, Int, String) = switch edit {
        case .backspace: ("abc", 3, "ab")
        case .enter: ("- one", 5, "- one\n- ")
        case .paste: ("ab", 2, "abcd ef gh")
        case .bold: ("ab cd", 5, "ab **cd**")
        }
        let h = try HardeningEditor.keyboard(start, caret: caret)
        switch edit {
        case .backspace: h.event { h.command(#selector(NSResponder.deleteBackward(_:))) }
        case .enter: h.event { h.command(#selector(NSResponder.insertNewline(_:))) }
        case .paste: h.event { h.paste("cd ef gh") }
        case .bold:
            try h.select(displayed: "cd")
            h.event { h.view.toggleBold(nil) }
        }
        try #require(h.source == expected, "\(edit): \(h.state)")
        h.undoManager.undo()
        #expect(h.source == start, "\(edit)")
        #expect(!h.undoManager.canUndo, "\(edit)")
        h.undoManager.redo()
        #expect(h.source == expected, "\(edit)")
    }

    @Test("H16: each Backspace press stays its own step")
    func backspacesAreNotMerged() throws {
        let h = try HardeningEditor.keyboard("abc", caret: 3)
        h.event { h.command(#selector(NSResponder.deleteBackward(_:))) }
        h.event { h.command(#selector(NSResponder.deleteBackward(_:))) }
        try #require(h.source == "a", "\(h.state)")
        #expect(h.undoStates() == ["a", "ab", "abc"])
    }

    @Test("H16: emoji and CJK typing undoes per word without splitting a character")
    func emojiAndCJKUndoPerWord() throws {
        let typed = "🙂👨‍👩‍👧 日本語"
        let h = try HardeningEditor.keyboard()
        h.press(typed)
        try #require(h.source == typed, "\(h.state)")
        let undone = h.undoStates()
        // Every state must be a whole-character prefix; a split cluster would not compare equal as Characters.
        #expect(undone.allSatisfy { typed.starts(with: $0) }, "\(undone.map(\.debugDescription))")
        #expect(undone.last == "")
        withKnownIssue("H16") {
            #expect(undone == [typed, "🙂👨‍👩‍👧 ", ""])
        }
        let redone = h.redoStates()
        #expect(redone.last == typed)
        withKnownIssue("H16") {
            #expect(redone == ["", "🙂👨‍👩‍👧 ", typed])
        }
    }
}
