import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

@MainActor
private final class CellDocumentBox {
    var document: MarkdownDocument
    var changeCount = 0
    init(_ source: String) { document = MarkdownDocument(text: source) }
    var binding: Binding<String> {
        Binding(get: { self.document.text }, set: {
            self.document.text = $0
            self.changeCount += 1
        })
    }
}

@MainActor
private struct CellSaveHarness {
    static let source = "| Name | Value |\n| --- | --- |\n| old | data |\n\nAfter\n"
    let box: CellDocumentBox
    let view = EditorTextView(usingTextLayoutManager: true)
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow
    let field: NSTextField
    let host: NSView
    let attachment: MarkdownTableAttachment

    init(source: String = CellSaveHarness.source, cellValue: String = "old") throws {
        box = CellDocumentBox(source)
        _ = NSApplication.shared
        view.isRichText = true
        view.allowsUndo = true
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: nil)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 480))
        window.contentView?.addSubview(view)
        TestWindowRetainer.retain(view)
        coordinator.refresh(preserving: NSRange(location: source.utf16.count, length: 0))
        var table: MarkdownTableAttachment?
        view.textStorage?.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.string.utf16.count)) { value, _, _ in
            if let value = value as? MarkdownTableAttachment { table = value }
        }
        attachment = try #require(table)
        host = attachment.makeHostView()
        window.contentView?.addSubview(host)
        func find(_ parent: NSView) -> NSTextField? {
            if let field = parent as? NSTextField, field.stringValue == cellValue { return field }
            return parent.subviews.lazy.compactMap(find).first
        }
        field = try #require(find(host))
        #expect(window.makeFirstResponder(field))
    }

    func type(_ value: String) throws {
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText(value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }
}

@Suite(.serialized)
@MainActor
struct TableCellSaveTests {
    @Test func activeCellPublishesBeforeSaveAndEscapesPipe() throws {
        let h = try CellSaveHarness()
        let storage = try #require(h.view.textStorage)
        let projectionBefore = NSAttributedString(attributedString: storage)
        try h.type("latest | text")
        let editor = try #require(h.field.currentEditor())
        let caret = editor.selectedRange
        #expect(h.box.document.text.contains("latest \\| text"))
        #expect(h.coordinator.source == h.box.document.text)
        // This is the value snapshot FileDocument gives its background writer.
        let snapshot = h.box.document
        #expect(snapshot.text == h.coordinator.source)
        #expect(snapshot.text.contains("latest \\| text"))
        // A save URL update must not render/rebuild the cell either.
        h.coordinator.synchronize(source: h.box.document.text, documentURL: URL(fileURLWithPath: "/tmp/table.md"))
        #expect(h.field.currentEditor() === editor)
        #expect(editor.selectedRange == caret)
        #expect(storage.isEqual(to: projectionBefore))
    }

    @Test func firstKeystrokeChangesDocumentBeforeEndEditing() throws {
        let h = try CellSaveHarness()
        #expect(h.box.changeCount == 0)
        try h.type("x")
        #expect(h.box.changeCount > 0)
        #expect(h.box.document.text != CellSaveHarness.source)
        #expect(h.field.currentEditor() != nil)
        try h.type("xy")
        let snapshot = h.box.document
        #expect(snapshot.text.contains("xy"))
        #expect(!snapshot.text.contains("| old |"))
    }

    @Test func repeatedSavesStillHaveOneDocumentUndoPerCellSession() throws {
        let h = try CellSaveHarness()
        let undo = try #require(h.view.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try h.type("one")
        undo.endUndoGrouping()
        let firstSnapshot = h.box.document
        try h.type("two | three")
        #expect(firstSnapshot.text.contains("one"))
        let finalSource = h.box.document.text
        // Real focus transition, never invoke controlTextDidEndEditing manually.
        #expect(h.window.makeFirstResponder(h.view))
        undo.undo()
        #expect(h.box.document.text == CellSaveHarness.source)
        #expect(!undo.canUndo)
        undo.redo()
        #expect(h.box.document.text == finalSource)
    }

    @Test func subsequentCellSessionUsesCurrentSourceRangeAndOwnUndo() throws {
        let h = try CellSaveHarness()
        let undo = try #require(h.view.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try h.type("a much longer first value")
        undo.endUndoGrouping()
        #expect(h.window.makeFirstResponder(h.view))
        let firstSource = h.box.document.text
        #expect(h.window.makeFirstResponder(h.field))
        undo.beginUndoGrouping()
        try h.type("second")
        undo.endUndoGrouping()
        #expect(h.box.document.text.contains("| second | data |"))
        #expect(h.box.document.text.hasSuffix("\nAfter\n"))
        #expect(h.window.makeFirstResponder(h.view))
        undo.undo()
        #expect(h.box.document.text == firstSource)
        undo.undo()
        #expect(h.box.document.text == CellSaveHarness.source)
        #expect(!undo.canUndo)
    }

    @Test func menuCommandDuringCellEditKeepsSourceAndProjectionConsistent() throws {
        let source = "Intro\n\n| Name | Value |\n| --- | --- |\n| old | data |\n\nAfter\n"
        let expected = "# Intro\n\n| Name | Value |\n| --- | --- |\n| BBB | data |\n\nAfter\n"
        let h = try CellSaveHarness(source: source)
        h.view.setSelectedRange(NSRange(location: 0, length: 0))
        try h.type("AAA")

        h.coordinator.perform(.heading(1))
        try h.type("BBB")

        #expect(h.coordinator.source == expected)
        #expect(h.box.document.text == expected)
        #expect(h.view.string.contains("# Intro"))
        #expect(!h.view.string.contains("BBB"))
    }

    @Test func detachingAndReattachingEditorDoesNotFreezeRendering() throws {
        let source = "Intro\n\n| Name | Value |\n| --- | --- |\n| old | data |\n\nAfter\n"
        let expected = "# Intro\n\n| Name | Value |\n| --- | --- |\n| AAA | data |\n\nAfter\n"
        let h = try CellSaveHarness(source: source)
        h.view.setSelectedRange(NSRange(location: 0, length: 0))
        try h.type("AAA")

        h.view.removeFromSuperview()
        h.window.contentView?.addSubview(h.view)
        h.view.setSelectedRange(NSRange(location: 0, length: 0))
        h.coordinator.perform(.heading(1))

        #expect(h.coordinator.source == expected)
        #expect(h.box.document.text == expected)
        #expect(h.view.string.contains("# Intro"))
    }

    @Test func undoDuringCellEditRestoresSourceFocusAndCaret() throws {
        let h = try CellSaveHarness()
        let undo = try #require(h.view.undoManager)
        try h.type("AAA")
        let editor = try #require(h.field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 2, length: 0))

        undo.undo()

        #expect(h.box.document.text == CellSaveHarness.source)
        let restored = try #require(h.window.firstResponder as? NSTextView)
        #expect(restored !== h.view)
        #expect(restored.selectedRange() == NSRange(location: 2, length: 0))
        restored.insertText("B", replacementRange: restored.selectedRange())
        #expect(h.box.document.text.contains("| olBd | data |"))
    }

}
