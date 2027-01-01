import Foundation
import Testing
@testable import TulisCore

/// Source and selection as the editor holds them between keystrokes.
private struct EditorState: Equatable, CustomStringConvertible {
    var source: String
    var selection: NSRange
    var description: String { "\(source.debugDescription) @ \(selection)" }
}

private func caret(_ location: Int) -> NSRange { NSRange(location: location, length: 0) }

/// Runs a command the way `MarkdownEditor.perform` and Tab/Shift+Tab do: a nil transaction leaves the text alone.
private func run(_ command: MarkdownCommand, _ source: String, _ selection: NSRange) throws -> EditorState {
    guard let transaction = MarkdownEditing.command(command, source: source, selection: selection) else {
        return EditorState(source: source, selection: selection)
    }
    let result = try #require(transaction.apply(to: source))
    return EditorState(source: result.source, selection: result.selection)
}

/// Enter as `MarkdownEditor.handleCommand` handles it: without a list transaction the view inserts a plain "\n".
private func pressEnter(_ state: EditorState) throws -> EditorState {
    if let transaction = MarkdownEditing.command(.newline, source: state.source, selection: state.selection) {
        let result = try #require(transaction.apply(to: state.source))
        return EditorState(source: result.source, selection: result.selection)
    }
    let source = (state.source as NSString).replacingCharacters(in: state.selection, with: "\n")
    return EditorState(source: source, selection: caret(state.selection.location + 1))
}

private func end(_ source: String) -> NSRange { caret((source as NSString).length) }

struct HardeningCommandCase: Sendable, CustomTestStringConvertible {
    let name: String
    let source: String
    let expected: String
    var testDescription: String { name }
}

@Suite("Hardening: list and line commands")
struct HardeningListCommandTests {

    // MARK: H05a

    @Test("H05a: Shift+Tab with the caret at the start of a nested line keeps the caret there")
    func outdentCaretAtLineStart() throws {
        let result = try run(.outdent, "- a\n  - b", caret(4))
        try #require(result.source == "- a\n- b")
        withKnownIssue("H05a") {
            #expect(result.selection == caret(4))
        }
    }

    @Test("H05a: Shift+Tab with the caret inside the indentation moves it to the start of that line")
    func outdentCaretInsideIndentation() throws {
        let result = try run(.outdent, "- a\n  - b", caret(5))
        try #require(result.source == "- a\n- b")
        withKnownIssue("H05a") {
            #expect(result.selection == caret(4))
        }
    }

    @Test("H05a: Shift+Tab on a selected nested line keeps exactly that line selected")
    func outdentWholeLineSelection() throws {
        let result = try run(.outdent, "- a\n  - b", NSRange(location: 4, length: 5))
        try #require(result.source == "- a\n- b")
        withKnownIssue("H05a") {
            #expect(result.selection == NSRange(location: 4, length: 3))
        }
    }

    @Test("H05a: Shift+Tab at the start of a nested ordered line keeps the caret there")
    func outdentOrderedCaretAtLineStart() throws {
        let result = try run(.outdent, "1. a\n   1. b", caret(5))
        try #require(result.source == "1. a\n2. b")
        withKnownIssue("H05a") {
            #expect(result.selection == caret(5))
        }
    }

    @Test("H05a: Shift+Tab with the caret in the item text keeps it before the same character")
    func outdentCaretInItemText() throws {
        let result = try run(.outdent, "- a\n  - b", caret(8))
        #expect(result == EditorState(source: "- a\n- b", selection: caret(6)))
    }

    @Test("H05a: Tab with the caret at the start of a line keeps it before the marker")
    func indentCaretAtLineStart() throws {
        let result = try run(.indent, "- a\n- b", caret(4))
        #expect(result == EditorState(source: "- a\n  - b", selection: caret(6)))
    }

    // MARK: H05b

    static let leaveListThenEnter: [HardeningCommandCase] = [
        HardeningCommandCase(name: "bullet", source: "- satu\n- dua", expected: "- satu\n- dua\n\n"),
        HardeningCommandCase(name: "ordered", source: "1. satu\n2. dua", expected: "1. satu\n2. dua\n\n"),
        HardeningCommandCase(name: "task", source: "- [ ] satu\n- [ ] dua", expected: "- [ ] satu\n- [ ] dua\n\n"),
    ]

    @Test("H05b: Enter on the blank line left after leaving a list inserts a plain newline", arguments: leaveListThenEnter)
    func enterAfterLeavingListIsPlain(_ list: HardeningCommandCase) throws {
        let continued = try pressEnter(EditorState(source: list.source, selection: end(list.source)))
        let left = try pressEnter(continued)
        try #require(left == EditorState(source: list.source + "\n", selection: end(list.source + "\n")))
        let result = try pressEnter(left)
        withKnownIssue("H05b") {
            #expect(result == EditorState(source: list.expected, selection: end(list.expected)))
        }
    }

    static let blankLineBelowList: [HardeningCommandCase] = [
        HardeningCommandCase(name: "bullet", source: "- satu\n- dua\n", expected: "- satu\n- dua\n"),
        HardeningCommandCase(name: "ordered", source: "1. satu\n2. dua\n", expected: "1. satu\n2. dua\n"),
        HardeningCommandCase(name: "task", source: "- [ ] satu\n- [ ] dua\n", expected: "- [ ] satu\n- [ ] dua\n"),
    ]

    @Test("H05b: Tab on the blank line below a list leaves the item above alone", arguments: blankLineBelowList)
    func tabBelowListLeavesItemAlone(_ list: HardeningCommandCase) throws {
        let result = try run(.indent, list.source, end(list.source))
        withKnownIssue("H05b") {
            #expect(result.source == list.expected)
        }
    }

    static let blankLineBelowNestedList: [HardeningCommandCase] = [
        HardeningCommandCase(name: "bullet", source: "- satu\n  - dua\n", expected: "- satu\n  - dua\n"),
        HardeningCommandCase(name: "ordered", source: "1. satu\n   1. dua\n", expected: "1. satu\n   1. dua\n"),
        HardeningCommandCase(name: "task", source: "- [ ] satu\n  - [ ] dua\n", expected: "- [ ] satu\n  - [ ] dua\n"),
    ]

    @Test("H05b: Shift+Tab on the blank line below a nested list leaves the item above alone", arguments: blankLineBelowNestedList)
    func shiftTabBelowListLeavesItemAlone(_ list: HardeningCommandCase) throws {
        let result = try run(.outdent, list.source, end(list.source))
        withKnownIssue("H05b") {
            #expect(result.source == list.expected)
        }
    }

    static let enterAtEndOfLastItem: [HardeningCommandCase] = [
        HardeningCommandCase(name: "bullet", source: "- satu\n- dua", expected: "- satu\n- dua\n- "),
        HardeningCommandCase(name: "ordered", source: "1. satu\n2. dua", expected: "1. satu\n2. dua\n3. "),
        HardeningCommandCase(name: "task", source: "- [ ] satu\n- [ ] dua", expected: "- [ ] satu\n- [ ] dua\n- [ ] "),
    ]

    @Test("H05b: Enter at the end of the last item, at the end of the file, continues the list", arguments: enterAtEndOfLastItem)
    func enterAtEndOfFileContinuesList(_ list: HardeningCommandCase) throws {
        let result = try pressEnter(EditorState(source: list.source, selection: end(list.source)))
        #expect(result == EditorState(source: list.expected, selection: end(list.expected)))
    }

    static let enterOnEmptyLastItem: [HardeningCommandCase] = [
        HardeningCommandCase(name: "bullet", source: "- satu\n- dua\n- ", expected: "- satu\n- dua\n"),
        HardeningCommandCase(name: "ordered", source: "1. satu\n2. dua\n3. ", expected: "1. satu\n2. dua\n"),
        HardeningCommandCase(name: "task", source: "- [ ] satu\n- [ ] dua\n- [ ] ", expected: "- [ ] satu\n- [ ] dua\n"),
    ]

    @Test("H05b: Enter on an empty last item leaves the list", arguments: enterOnEmptyLastItem)
    func enterOnEmptyItemLeavesList(_ list: HardeningCommandCase) throws {
        let result = try pressEnter(EditorState(source: list.source, selection: end(list.source)))
        #expect(result == EditorState(source: list.expected, selection: end(list.expected)))
    }

    @Test("H05b: Tab at the end of the last item, at the end of the file, still indents it")
    func tabAtEndOfFileIndentsLastItem() throws {
        #expect(try run(.indent, "- satu\n- dua", caret(12)).source == "- satu\n  - dua")
    }

    @Test("H05b: Tab at the end of the last item's text, before the final newline, still indents it")
    func tabBeforeFinalNewlineIndentsLastItem() throws {
        #expect(try run(.indent, "- satu\n- dua\n", caret(12)).source == "- satu\n  - dua\n")
    }

    @Test("H05b: Shift+Tab at the end of a nested last item, at the end of the file, still outdents it")
    func shiftTabAtEndOfFileOutdentsLastItem() throws {
        #expect(try run(.outdent, "- satu\n  - dua", caret(14)).source == "- satu\n- dua")
    }

    // MARK: H05c

    @Test("H05c: Heading on the empty last line changes only that line")
    func headingOnEmptyLastLine() throws {
        let result = try run(.heading(1), "hello\n", caret(6))
        withKnownIssue("H05c") {
            #expect(result.source == "hello\n# ")
        }
    }

    @Test("H05c: Heading on the empty last line puts the caret after the new marker")
    func headingOnEmptyLastLineCaret() throws {
        let result = try run(.heading(1), "hello\n", caret(6))
        withKnownIssue("H05c") {
            #expect(result.selection == caret(8))
        }
    }

    @Test("H05c: Paragraph on the empty last line keeps the heading above")
    func paragraphOnEmptyLastLine() throws {
        let result = try run(.paragraph, "# Title\n", caret(8))
        withKnownIssue("H05c") {
            #expect(result.source == "# Title\n")
        }
    }

    @Test("H05c: Heading with the caret inside a line changes that line")
    func headingInsideLine() throws {
        #expect(try run(.heading(1), "hello\n", caret(2)) == EditorState(source: "# hello\n", selection: caret(4)))
    }

    @Test("H05c: Heading with the caret at the end of the last line, without a final newline, changes that line")
    func headingAtEndOfFileWithoutNewline() throws {
        #expect(try run(.heading(1), "hello", caret(5)) == EditorState(source: "# hello", selection: caret(7)))
    }

    @Test("H05c: Heading with the caret at the end of a line followed by a newline changes that line")
    func headingAtEndOfLineBeforeNewline() throws {
        #expect(try run(.heading(2), "intro\nhello\n", caret(11)).source == "intro\n## hello\n")
    }

    // MARK: H05d

    static let selectionsThatAreNotOneLink: [HardeningCommandCase] = [
        HardeningCommandCase(name: "link then parenthesised text",
                 source: "[satu](https://a.test) catatan penting (draft)",
                 expected: "[satu](https://a.test) catatan penting (draft)"),
        HardeningCommandCase(name: "two links",
                 source: "[a](https://a.test) dan [b](https://b.test)",
                 expected: "[a](https://a.test) dan [b](https://b.test)"),
    ]

    // Markdown does not allow a link inside a link, so wrapping these would show the brackets as literal text.
    @Test("H05d: The link command leaves a selection that contains a link and other text unchanged",
          arguments: selectionsThatAreNotOneLink)
    func linkCommandKeepsText(_ selection: HardeningCommandCase) throws {
        let result = try run(.link, selection.source, NSRange(location: 0, length: (selection.source as NSString).length))
        withKnownIssue("H05d") {
            #expect(result.source == selection.expected)
        }
    }

    @Test("H05d: The link command on exactly one link unwraps it to its label")
    func linkCommandUnwrapsSingleLink() throws {
        let source = "[satu](https://a.test)"
        #expect(try run(.link, source, NSRange(location: 0, length: 22)) == EditorState(source: "satu", selection: NSRange(location: 0, length: 4)))
    }

    @Test("H05d: The link command unwraps a link whose URL contains parentheses")
    func linkCommandUnwrapsLinkWithParentheses() throws {
        let source = "[x](https://e.test/a_(b))"
        #expect(try run(.link, source, NSRange(location: 0, length: (source as NSString).length)).source == "x")
    }

    @Test("H05d: The link command on plain text wraps it and selects the label")
    func linkCommandWrapsPlainText() throws {
        let source = "lihat catatan"
        let result = try run(.link, source, NSRange(location: 6, length: 7))
        #expect(result == EditorState(source: "lihat [catatan](url)", selection: NSRange(location: 7, length: 7)))
    }
}
