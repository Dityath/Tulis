import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite("Hardening H07: input methods and dead keys", .serialized)
struct HardeningCompositionTests {
    private static let none = HardeningEditor.noReplacement
    private static let blocks = "**bold** and\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\nend"

    private func clearedComposition() throws -> HardeningEditor {
        let h = try HardeningEditor("hello world", caret: 11)
        h.view.setMarkedText("k", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.none)
        try #require(h.coordinator.isMarkedTextActive, "\(h.state)")
        h.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.none)
        return h
    }

    @Test("H07a: clearing the marked text ends the composition")
    func emptyMarkedTextEndsComposition() throws {
        let h = try clearedComposition()
        withKnownIssue("H07a") {
            #expect(!h.coordinator.isMarkedTextActive, "\(h.state)")
        }
    }

    @Test("H07a: Backspace after clearing the marked text deletes from the source")
    func backspaceAfterEmptyMarkedTextEditsSource() throws {
        let h = try clearedComposition()
        h.command(#selector(NSResponder.deleteBackward(_:)))
        withKnownIssue("H07a") {
            #expect(h.source == "hello worl", "\(h.state)")
        }
    }

    @Test("H07a: Backspace after clearing the marked text leaves the screen equal to the source")
    func screenMatchesSourceAfterEmptyMarkedText() throws {
        let h = try clearedComposition()
        h.command(#selector(NSResponder.deleteBackward(_:)))
        withKnownIssue("H07a") {
            #expect(h.view.string == h.source, "\(h.state)")
        }
    }

    @Test("H07a: a composition committed with unmarkText can be deleted with Backspace")
    func unmarkedCompositionCanBeDeleted() throws {
        let h = try HardeningEditor("hello world", caret: 11)
        h.view.setMarkedText("k", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.none)
        h.view.unmarkText()
        try #require(h.source == "hello worldk", "\(h.state)")
        h.command(#selector(NSResponder.deleteBackward(_:)))
        #expect(h.source == "hello world", "\(h.state)")
        #expect(h.view.string == "hello world", "\(h.state)")
    }

    @Test("H07b: committing a CJK composition through insertText ends the marked state")
    func insertTextCommitEndsMarkedState() throws {
        let h = try HardeningEditor("hello ", caret: 6)
        h.view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
        h.view.insertText("日本", replacementRange: Self.none)
        #expect(h.source == "hello 日本", "\(h.state)")
        withKnownIssue("H07b") {
            #expect(!h.view.hasMarkedText(), "\(h.state)")
        }
    }

    @Test("H07b: characters typed after a CJK commit through insertText are kept")
    func typingAfterInsertTextCommitIsKept() throws {
        let h = try HardeningEditor("hello ", caret: 6)
        h.view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
        h.view.insertText("日本", replacementRange: Self.none)
        h.insert("!")
        h.insert("?")
        withKnownIssue("H07b") {
            #expect(h.source == "hello 日本!?", "\(h.state)")
        }
    }

    @Test("H07b: a dead-key accent followed by more typing keeps the letters in order")
    func deadKeyAccentKeepsOrder() throws {
        let h = try HardeningEditor("caf", caret: 3)
        h.view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.none)
        h.view.insertText("é", replacementRange: Self.none)
        h.insert("s")
        withKnownIssue("H07b") {
            #expect(h.source == "cafés", "\(h.state)")
        }
    }

    @Test("H07b: a composition committed with unmarkText is not doubled by AppKit's echo and typing continues")
    func unmarkCommitIsNotDoubledAndTypingContinues() throws {
        let h = try HardeningEditor("before after", caret: 7)
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
        h.view.unmarkText()
        h.view.insertText("かな", replacementRange: Self.none)
        #expect(h.source == "before かなafter", "\(h.state)")
        h.insert("!")
        #expect(h.source == "before かな!after", "\(h.state)")
    }

    @Test("H07c: Find and Replace during a composition leaves tables and formatting in the source")
    func replaceDuringCompositionKeepsSource() throws {
        let h = try HardeningEditor(Self.blocks, caret: (Self.blocks as NSString).length)
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
        try #require(h.view.hasMarkedText(), "\(h.state)")
        h.coordinator.beginFindReplacement()
        h.coordinator.endFindReplacement()
        withKnownIssue("H07c") {
            #expect(h.source == Self.blocks, "\(h.state)")
        }
    }

    @Test("H07c: Find and Replace without a composition replaces the match and keeps tables and formatting")
    func replaceWithoutCompositionKeepsBlocks() throws {
        let h = try HardeningEditor(Self.blocks, caret: (Self.blocks as NSString).length)
        h.coordinator.beginFindReplacement()
        try #require(h.view.string == Self.blocks, "Find must show the raw source; \(h.state)")
        let match = try h.displayRange(of: "end")
        // NSTextFinder edits the text storage directly; the batch is committed at the end.
        #expect(h.view.shouldChangeText(in: match, replacementString: "fin"))
        h.view.textStorage?.replaceCharacters(in: match, with: "fin")
        h.view.didChangeText()
        h.coordinator.endFindReplacement()
        #expect(h.source == "**bold** and\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\nfin", "\(h.state)")
    }
}
