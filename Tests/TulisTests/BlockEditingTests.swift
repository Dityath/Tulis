import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

@MainActor
private final class BlockDocumentBox {
    var document: MarkdownDocument
    var changeCount = 0
    init(_ source: String) { document = MarkdownDocument(text: source) }
    var binding: Binding<String> {
        Binding(get: { self.document.text }, set: { self.document.text = $0; self.changeCount += 1 })
    }
}

@MainActor
private struct BlockHarness {
    static let source = "| Name | Value |\n| --- | --- |\n| old | data |\n\nAfter\n"
    let box: BlockDocumentBox
    let view = EditorTextView(usingTextLayoutManager: true)
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow

    init(_ source: String = BlockHarness.source) {
        _ = NSApplication.shared
        box = BlockDocumentBox(source)
        view.isRichText = true
        view.allowsUndo = true
        view.frame = NSRect(x: 0, y: 0, width: 720, height: 600)
        view.textContainer?.size = NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude)
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: nil)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: view.frame)
        window.contentView?.addSubview(view)
        TestWindowRetainer.retain(view)
        coordinator.refresh(preserving: NSRange(location: 0, length: 0))
    }

    func editTable() throws {
        let table = try #require(attachments().compactMap { $0 as? MarkdownTableAttachment }.first)
        let host = table.makeHostView()
        func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons) }
        let edit = try #require(buttons(host).first { $0.title == "Edit" })
        edit.performClick(nil)
    }
    func clickCell(row: Int = 1, column: Int = 0) throws -> TableCellEditor {
        view.textLayoutManager?.ensureLayout(for: view.textLayoutManager!.documentRange)
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        let toolbar = try #require(view.subviews.compactMap { $0 as? EditorBlockToolbar }.first { $0.preview.cells.first?.first?.string == "Name" })
        let rect = try #require(toolbar.preview.cellRect(row: row, column: column, width: toolbar.bounds.width))
        let point = toolbar.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let hit = view.hitTest(view.superview!.convert(point, from: nil))
        #expect(hit === toolbar)
        toolbar.mouseDown(with: event)
        return try #require(view.activeTableCell)
    }

    func replace(_ old: String, with new: String) throws {
        let range = (view.string as NSString).range(of: old)
        #expect(range.location != NSNotFound)
        guard range.location != NSNotFound else { return }
        view.insertText(new, replacementRange: range)
    }
    func attachments() -> [NSTextAttachment] {
        var values: [NSTextAttachment] = []
        view.textStorage?.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.string.utf16.count)) { value, _, _ in
            if let value = value as? NSTextAttachment { values.append(value) }
        }
        return values
    }
}

@Suite("Explicit block editing and save safety", .serialized)
@MainActor
struct BlockEditingTests {
    @Test func clickingRenderedCellEditsAndPublishesBeforeBlurOrSave() throws {
        let h = BlockHarness()
        let cell = try h.clickCell()
        #expect(h.window.firstResponder === cell.textView)
        #expect(h.coordinator.editingBlockRange == nil)
        cell.textView.insertText("latest | text 🙂", replacementRange: NSRange(location: 0, length: cell.textView.string.utf16.count))
        #expect(h.box.document.text.contains("| latest \\| text 🙂 | data |"))
        #expect(h.box.document.text.hasSuffix("\nAfter\n"))
        #expect(!h.view.string.contains("latest"), "only the active native cell is edited; the table stays rendered")
        let selection = cell.textView.selectedRange()
        let snapshot = h.box.document
        h.coordinator.synchronize(source: snapshot.text, documentURL: URL(fileURLWithPath: "/tmp/cell.md"))
        #expect(h.view.activeTableCell === cell)
        #expect(cell.textView.selectedRange() == selection)
        h.view.finishTableCellEditing()
        let table = try #require(h.attachments().compactMap { $0 as? MarkdownTableAttachment }.first)
        #expect(table.preview.cells[1][0].string == "latest | text 🙂")
    }

    @Test func directCellUndoRedoKeepsFocusAndCaret() throws {
        let h = BlockHarness()
        let cell = try h.clickCell()
        let undo = try #require(h.view.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        cell.textView.insertText("longer", replacementRange: NSRange(location: 0, length: 3))
        undo.endUndoGrouping()
        cell.textView.insertText(" value", replacementRange: NSRange(location: 6, length: 0))
        let edited = h.box.document.text
        cell.textView.setSelectedRange(NSRange(location: 2, length: 0))
        let menuItem = NSMenuItem(title: "Undo", action: #selector(TableCellTextView.undo(_:)), keyEquivalent: "z")
        #expect(cell.textView.validateUserInterfaceItem(menuItem))
        cell.textView.undo(nil)
        #expect(h.box.document.text == BlockHarness.source)
        #expect(!undo.canUndo)
        let restored = try #require(h.view.activeTableCell)
        #expect(h.window.firstResponder === restored.textView)
        #expect(restored.textView.selectedRange() == NSRange(location: 2, length: 0))
        restored.textView.redo(nil)
        #expect(h.box.document.text == edited)
        #expect(h.window.firstResponder === h.view.activeTableCell?.textView)
    }

    @Test func tabMovesBetweenCellsAndEachSessionHasItsOwnUndo() throws {
        let h = BlockHarness()
        let first = try h.clickCell()
        let undo = try #require(h.view.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        first.textView.insertText("first", replacementRange: NSRange(location: 0, length: 3))
        undo.endUndoGrouping()
        first.textView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        let second = try #require(h.view.activeTableCell)
        #expect(second.column == 1)
        #expect(h.box.document.text.contains("| first | data |"))
        undo.beginUndoGrouping()
        second.textView.insertText("second", replacementRange: NSRange(location: 0, length: 4))
        undo.endUndoGrouping()
        second.textView.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        #expect(h.view.activeTableCell?.column == 0)
        h.view.finishTableCellEditing()
        undo.undo()
        #expect(h.box.document.text.contains("| first | data |"))
        undo.undo()
        #expect(h.box.document.text == BlockHarness.source)
    }

    @Test func markdownIconFinishesActiveCellAndOpensLatestSource() throws {
        let h = BlockHarness()
        let cell = try h.clickCell()
        cell.textView.insertText("a much longer cell", replacementRange: NSRange(location: 0, length: 3))
        let toolbar = try #require(h.view.subviews.compactMap { $0 as? EditorBlockToolbar }.first)
        let button = try #require(toolbar.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Edit" })
        #expect(button.image != nil)
        #expect(button.imagePosition == .imageOnly)
        button.performClick(nil)
        #expect(h.view.activeTableCell == nil)
        #expect(h.coordinator.editingBlockRange != nil)
        #expect(h.view.string.contains("| a much longer cell | data |"))
    }

    @Test func directCellIMECommitsAndExternalReplacementEndsEditor() throws {
        let h = BlockHarness()
        let cell = try h.clickCell()
        cell.textView.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 3))
        #expect(h.box.document.text == BlockHarness.source)
        cell.textView.unmarkText()
        #expect(h.box.document.text.contains("| 日本 | data |"))
        h.coordinator.synchronize(source: "External replacement", documentURL: nil)
        #expect(h.view.activeTableCell == nil)
        #expect(h.view.string == "External replacement")
        #expect(h.coordinator.source == "External replacement")
    }

    @Test func switchingTablesUsesUpdatedRangeAfterLongCellEdit() throws {
        let source = BlockHarness.source + "\n| Other | Value |\n| --- | --- |\n| second | row |\n"
        let h = BlockHarness(source)
        let first = try h.clickCell()
        first.textView.insertText("a much longer first cell", replacementRange: NSRange(location: 0, length: 3))
        let toolbar = try #require(h.view.subviews.compactMap { $0 as? EditorBlockToolbar }.first { $0.preview.cells.first?.first?.string == "Other" })
        toolbar.onCellClick?(1, 0, NSPoint(x: 10, y: 10))
        let second = try #require(h.view.activeTableCell)
        #expect(second.textView.string == "second")
        second.textView.insertText("changed second", replacementRange: NSRange(location: 0, length: 6))
        h.view.finishTableCellEditing()
        #expect(h.box.document.text.contains("| a much longer first cell | data |"))
        #expect(h.box.document.text.contains("| changed second | row |"))
    }

    @Test func hoverIconRemainsAvailableForKeyboardFocus() throws {
        let preview = MarkdownBlockPreview(content: .code("x", language: nil), onEdit: {})
        let toolbar = EditorBlockToolbar(preview: preview)
        let button = try #require(toolbar.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Edit" })
        #expect(button.alphaValue == 0)
        toolbar.setHovered(true)
        #expect(button.alphaValue == 1)
        toolbar.setHovered(false)
        #expect(button.alphaValue == 0)
        toolbar.setSelected(true)
        #expect(button.alphaValue == 1)
        #expect(button.accessibilityLabel()?.contains("Markdown") == true)
    }

    @Test func activeMarkdownPublishesBeforeDoneAndSaveURLChange() throws {
        let h = BlockHarness()
        try h.editTable()
        try h.replace("old", with: "latest \\| text 🙂")
        let expected = BlockHarness.source.replacingOccurrences(of: "old", with: "latest \\| text 🙂")
        #expect(h.box.document.text == expected)
        #expect(h.coordinator.source == expected)
        let selection = h.view.selectedRange()
        let snapshot = h.box.document
        #expect(snapshot.text == expected)
        h.coordinator.synchronize(source: expected, documentURL: URL(fileURLWithPath: "/tmp/table.md"))
        #expect(h.view.selectedRange() == selection)
        #expect(h.view.string.contains("latest \\| text 🙂"))
        #expect(h.coordinator.editingBlockRange != nil)
        h.coordinator.finishBlockEditing()
        #expect(h.attachments().contains { $0 is MarkdownTableAttachment })
        #expect(h.box.document.text == expected)
    }

    @Test func eachKeystrokeChangesDocumentAndUndoRedoPreserveMode() throws {
        let h = BlockHarness()
        try h.editTable()
        let undo = try #require(h.view.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try h.replace("old", with: "x")
        undo.endUndoGrouping()
        let first = h.box.document.text
        #expect(h.box.changeCount > 0)
        undo.beginUndoGrouping()
        try h.replace("| x |", with: "| xy |")
        undo.endUndoGrouping()
        let second = h.box.document.text
        undo.undo()
        #expect(h.box.document.text == first)
        #expect(h.view.string.contains("| x |"))
        undo.undo()
        #expect(h.box.document.text == BlockHarness.source)
        #expect(h.coordinator.editingBlockRange != nil)
        undo.redo()
        undo.redo()
        #expect(h.box.document.text == second)
        #expect(h.window.firstResponder === h.view)
    }

    @Test func invalidTableStaysRawUntilDoneAndPreservesSurroundingText() throws {
        let h = BlockHarness("Intro\n\n" + BlockHarness.source)
        try h.editTable()
        try h.replace("| --- | --- |", with: "not a separator")
        #expect(h.view.string.contains("not a separator"))
        #expect(h.coordinator.editingBlockRange != nil)
        #expect(h.box.document.text.hasPrefix("Intro\n\n"))
        #expect(h.box.document.text.hasSuffix("\nAfter\n"))
        try h.replace("not a separator", with: "| --- | --- |")
        #expect(h.view.string.contains("| --- | --- |"))
        h.coordinator.finishBlockEditing()
        #expect(h.attachments().contains { $0 is MarkdownTableAttachment })
    }

    @Test func editingAboveOpenBlockRemapsItsRange() throws {
        let h = BlockHarness("Intro\n\n" + BlockHarness.source)
        try h.editTable()
        let previous = try #require(h.coordinator.editingBlockRange)
        try h.replace("Intro", with: "A much longer introduction")
        let current = try #require(h.coordinator.editingBlockRange)
        #expect(current.location == previous.location + "A much longer introduction".utf16.count - 5)
        #expect(current.length == previous.length)
        try h.replace("old", with: "new")
        h.coordinator.finishBlockEditing()
        #expect(h.box.document.text.contains("| new | data |"))
        #expect(h.attachments().contains { $0 is MarkdownTableAttachment })
    }

    @Test func codeAndUnavailableImageUseExplicitEditAndDone() throws {
        for source in ["```swift\nlet n = 1\n```\n\nAfter", "![Diagram](missing.png)\n\nAfter"] {
            let h = BlockHarness(source)
            let block = try #require(h.attachments().compactMap { $0 as? MarkdownBlockAttachment }.first)
            h.coordinator.refresh(preserving: NSRange(location: block.sourceRange.location + 2, length: 0))
            #expect(!h.view.string.contains("```"))
            #expect(!h.view.string.contains("!["))
            block.preview.onEdit()
            #expect(h.view.string == source)
            #expect(h.coordinator.editingBlockRange != nil)
            h.coordinator.finishBlockEditing()
            #expect(h.attachments().contains { $0 is MarkdownBlockAttachment })
            #expect(h.box.document.text == source)
        }
    }

    @Test func codeSourcePreservesLiteralPunctuationAndNewlines() throws {
        let source = "```text\nhello\n```\n\nAfter"
        let h = BlockHarness(source)
        let block = try #require(h.attachments().compactMap { $0 as? MarkdownBlockAttachment }.first)
        block.preview.onEdit()
        try h.replace("hello", with: "**literal** `code` 🙂")
        #expect(h.view.string.contains("**literal** `code` 🙂"))
        h.view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.box.document.text.contains("**literal** `code` 🙂\n\n```"))
        h.coordinator.finishBlockEditing()
        let preview = try #require(h.attachments().compactMap { $0 as? MarkdownBlockAttachment }.first?.preview.codeText)
        #expect(preview.string.contains("**literal** `code` 🙂"))
    }

    @Test func findAndExternalReplacementDoNotLeaveStaleDoneButton() throws {
        let h = BlockHarness()
        try h.editTable()
        h.coordinator.setFindVisible(true)
        #expect(h.view.string == h.box.document.text)
        #expect(h.view.subviews.compactMap { $0 as? NSButton }.allSatisfy { $0.isHidden })
        h.coordinator.setFindVisible(false)
        #expect(h.coordinator.editingBlockRange != nil)
        h.coordinator.synchronize(source: "Replacement", documentURL: nil)
        #expect(h.coordinator.editingBlockRange == nil)
        #expect(h.view.string == "Replacement")
        #expect(h.view.subviews.compactMap { $0 as? NSButton }.allSatisfy { $0.isHidden })
    }

    @Test func previewTableWrapsAndFormatsInlineContentWithoutControls() throws {
        let table = try #require(MarkdownTable(source: "| Item | Lokasi |\n| --- | --- |\n| **Container** `nats:2-alpine` with a long explanation | `compose.yml` and another long explanation |"))
        let preview = MarkdownBlockPreview(content: .table(table), onEdit: {})
        #expect(preview.cells[1][0].string == "Container nats:2-alpine with a long explanation")
        #expect(preview.height(width: 320) > preview.height(width: 720))
        let host = preview.makeView(width: 320)
        #expect(host.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.map(\.title) == ["Edit"])
        #expect(host.subviews.allSatisfy { !($0 is NSTextField) && !($0 is NSPopUpButton) })
    }

    @Test func markedTextStaysInRawModeAndPublishesOnCommit() throws {
        let h = BlockHarness()
        try h.editTable()
        let range = (h.view.string as NSString).range(of: "old")
        h.view.setSelectedRange(range)
        h.view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: range)
        h.coordinator.finishBlockEditing()
        #expect(h.coordinator.editingBlockRange != nil)
        h.view.unmarkText()
        #expect(h.box.document.text.contains("| 日本 | data |"))
        #expect(h.view.string.contains("| 日本 | data |"))
        h.coordinator.finishBlockEditing()
        #expect(h.attachments().contains { $0 is MarkdownTableAttachment })
    }

    @Test func rawCodeNewlinePreservesCRLF() throws {
        let h = BlockHarness("```text\r\nhello\r\n```\r\n\r\nAfter")
        let block = try #require(h.attachments().compactMap { $0 as? MarkdownBlockAttachment }.first)
        block.preview.onEdit()
        let location = NSMaxRange((h.view.string as NSString).range(of: "hello"))
        h.view.setSelectedRange(NSRange(location: location, length: 0))
        h.view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.box.document.text == "```text\r\nhello\r\n\r\n```\r\n\r\nAfter")
    }

    @Test func deletingWholeEditingBlockRemovesDoneWithoutTouchingSuffix() throws {
        let h = BlockHarness()
        try h.editTable()
        let range = try #require(h.coordinator.editingBlockRange)
        h.view.insertText("", replacementRange: range)
        #expect(h.coordinator.editingBlockRange == nil)
        #expect(h.box.document.text == (BlockHarness.source as NSString).replacingCharacters(in: range, with: ""))
        #expect(h.view.subviews.compactMap { $0 as? NSButton }.allSatisfy { $0.isHidden })
    }

    @Test func copyButtonCopiesOnlyCodeBody() throws {
        let preview = MarkdownBlockPreview(content: .code("let n = 1\n", language: "swift"), onEdit: {})
        let toolbar = EditorBlockToolbar(preview: preview)
        let copy = try #require(toolbar.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Salin" })
        copy.performClick(nil)
        #expect(NSPasteboard.general.string(forType: .string) == "let n = 1\n")
    }

    @Test func selectingAndCopyingCollapsedBlockKeepsFullMarkdown() throws {
        let h = BlockHarness()
        h.view.setSelectedRange(NSRange(location: 0, length: 1))
        #expect(h.attachments().contains { $0 is MarkdownTableAttachment })
        #expect(h.coordinator.copySelection().contains("| --- | --- |"))
        #expect(!h.coordinator.copySelection().contains("\u{FFFC}"))
    }
}
