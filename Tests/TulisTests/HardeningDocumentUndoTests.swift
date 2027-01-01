import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite("Hardening H16: Undo together with the Undo of the SwiftUI document", .serialized)
struct HardeningDocumentUndoTests {
    /// One user event, followed by the view update that SwiftUI makes after a change.
    private func turn(_ h: HardeningEditor, _ body: () -> Void) {
        h.event(body)
        h.event { h.coordinator.synchronize(source: h.box.value, documentURL: nil) }
    }

    private func states(_ h: HardeningEditor, undo: Bool) -> [String] {
        var states = [h.source]
        while undo ? h.undoManager.canUndo : h.undoManager.canRedo, states.count < 50 {
            turn(h) { undo ? h.undoManager.undo() : h.undoManager.redo() }
            states.append(h.source)
        }
        return states
    }

    @Test("H16: Undo and Redo of typing reach both ends")
    func typing() throws {
        let h = try HardeningEditor("Note ", caret: 5)
        h.undoManager.groupsByEvent = true
        h.event {}
        for key in "abc de" { turn(h) { h.type(String(key)) } }
        #expect(states(h, undo: true) == ["Note abc de", "Note abc ", "Note "], "\(h.state)")
        #expect(states(h, undo: false) == ["Note ", "Note abc ", "Note abc de"], "\(h.state)")
    }

    @Test("H16: Undo and Redo of a paste, typing, Return and Backspace reach both ends")
    func mixedEdits() throws {
        let h = try HardeningEditor("Note ", caret: 5)
        h.undoManager.groupsByEvent = true
        h.event {}
        turn(h) { _ = h.coordinator.handleInsert("old ", replacementRange: HardeningEditor.noReplacement) }
        for key in "ab" { turn(h) { h.type(String(key)) } }
        turn(h) { h.command(#selector(NSResponder.insertNewline(_:))) }
        for key in "cd" { turn(h) { h.type(String(key)) } }
        turn(h) { h.command(#selector(NSResponder.deleteBackward(_:))) }
        let all = ["Note old ab\nc", "Note old ab\ncd", "Note old ab\n", "Note old ab", "Note old ", "Note "]
        #expect(states(h, undo: true) == all, "\(h.state)")
        #expect(states(h, undo: false) == all.reversed(), "\(h.state)")
    }

    @Test("H16: Undo of a table cell restores it in one step, and Redo brings the text back")
    func tableCell() throws {
        let table = "| A |\n| --- |\n| 1 |"
        let h = try HardeningEditor(table)
        h.undoManager.groupsByEvent = true
        h.event {}
        let cell = try h.openCell(row: 1, column: 0)
        for key in "abc" { turn(h) { h.typeAtEnd(of: cell, String(key)) } }
        let typed = "| A |\n| --- |\n| 1abc |"
        #expect(states(h, undo: true) == [typed, table], "\(h.state)")
        #expect(states(h, undo: false) == [table, typed], "\(h.state)")
    }

    /// Saves by clearing the change count, types, and then checks after every Undo and Redo whether the document
    /// counts as edited exactly when its text differs from the saved text.
    private func checkEditedState(_ h: HardeningEditor, type: (HardeningEditor, String) throws -> Void, before: String, after: String) throws {
        let document = NSDocument()
        let controller = NSWindowController(window: h.window)
        document.addWindowController(controller)
        defer { document.removeWindowController(controller) }
        try #require(h.undoManager === document.undoManager, "the editor does not use the document's undo manager")
        h.undoManager.groupsByEvent = true
        h.event {}
        for key in before { try type(h, String(key)) }
        document.updateChangeCount(.changeCleared)
        let saved = h.source
        for key in after { try type(h, String(key)) }
        #expect(document.isDocumentEdited, "\(h.state)")
        for _ in 0..<2 {
            while h.undoManager.canUndo {
                turn(h) { h.undoManager.undo() }
                #expect(document.isDocumentEdited == (h.source != saved), "after Undo: \(h.state)")
            }
            while h.undoManager.canRedo {
                turn(h) { h.undoManager.redo() }
                #expect(document.isDocumentEdited == (h.source != saved), "after Redo: \(h.state)")
            }
        }
    }

    @Test("H16: Undo and Redo around a save keep the document's edited state correct",
          arguments: [("ab", "cd"), ("ab cd", "efg hi"), ("a", "bcdef"), ("", "abc")])
    func editedStateWhileTyping(before: String, after: String) throws {
        let h = try HardeningEditor("")
        try checkEditedState(h, type: { h, key in turn(h) { h.type(key) } }, before: before, after: after)
    }

    @Test("H16: Undo and Redo of a table cell around a save keep the document's edited state correct",
          arguments: [("a", "b"), ("abc", "de"), ("", "abc")])
    func editedStateInTableCell(before: String, after: String) throws {
        let h = try HardeningEditor("| A |\n| --- |\n| 1 |")
        let cell = try h.openCell(row: 1, column: 0)
        try checkEditedState(h, type: { h, key in turn(h) { h.typeAtEnd(of: cell, key) } }, before: before, after: after)
    }
}
