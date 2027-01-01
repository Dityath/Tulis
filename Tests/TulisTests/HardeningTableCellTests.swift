import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite("Hardening H03: changes outside an open table cell", .serialized)
struct HardeningTableCellTests {
    private static let smallTable = "Intro\n\n| A | B |\n| --- | --- |\n| old | data |\n\nAfter\n"
    private static let namedTable = "Intro\n\n| Name | Value |\n| --- | --- |\n| old | data |\n\nAfter\n"

    @Test("H03: an image imported while a cell has unsaved typing keeps the image and all cell typing")
    func imageImportDuringCellEditKeepsBoth() throws {
        let folder = try HardeningFolder()
        defer { folder.remove() }
        let h = try HardeningEditor(Self.smallTable, documentURL: folder.document)
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.insertText("x", replacementRange: NSRange(location: 0, length: 3))
        try #require(h.source == "Intro\n\n| A | B |\n| --- | --- |\n| x | data |\n\nAfter\n", "\(h.state)")

        h.coordinator.importImage(HardeningImages.png, ext: "png", at: NSRange(location: 0, length: 0))
        try #require(h.alerts.messages.isEmpty, "import failed: \(h.alerts.messages)")
        try #require(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("note.assets/note-image.png").path))
        try #require(h.source.hasPrefix("![](note.assets/note-image.png)Intro\n\n"), "\(h.state)")

        try h.continueTyping(inCellRow: 1, column: 0, "y")
        #expect(h.source == "![](note.assets/note-image.png)Intro\n\n| A | B |\n| --- | --- |\n| xy | data |\n\nAfter\n", "\(h.state)")
    }

    @Test("H03: text inserted outside the table while a cell has unsaved typing keeps that text and all cell typing")
    func textInsertionDuringCellEditKeepsBoth() throws {
        let h = try HardeningEditor(Self.namedTable)
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.insertText("longer", replacementRange: NSRange(location: 0, length: 3))
        try #require(h.source == "Intro\n\n| Name | Value |\n| --- | --- |\n| longer | data |\n\nAfter\n", "\(h.state)")

        // A text drop asks the text view, not insertText; the view picks the delegate method that AppKit really uses.
        _ = h.view.shouldChangeText(in: NSRange(location: 0, length: 0), replacementString: "HEADER ")
        try #require(h.source.hasPrefix("HEADER Intro\n\n"), "\(h.state)")

        try h.continueTyping(inCellRow: 1, column: 0, "!")
        #expect(h.source == "HEADER Intro\n\n| Name | Value |\n| --- | --- |\n| longer! | data |\n\nAfter\n", "\(h.state)")
    }

    @Test("H03: undoing a text insertion made while a cell had unsaved typing restores the original note")
    func undoAfterInsertionDuringCellEdit() throws {
        let h = try HardeningEditor(Self.namedTable)
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.insertText("longer", replacementRange: NSRange(location: 0, length: 3))
        _ = h.view.shouldChangeText(in: NSRange(location: 0, length: 0), replacementString: "HEADER ")
        try h.continueTyping(inCellRow: 1, column: 0, "!")
        h.undoAll()
        #expect(h.source == Self.namedTable, "\(h.state)")
    }

    @Test("H03: ticking a checkbox below the table while a cell has unsaved typing changes only that checkbox")
    func checkboxDuringCellEdit() throws {
        let source = Self.namedTable + "\n- [ ] task\n"
        let h = try HardeningEditor(source)
        let revision = h.coordinator.sourceRevision
        let checkbox = (source as NSString).range(of: "[ ]")
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.insertText("longer", replacementRange: NSRange(location: 0, length: 3))
        h.coordinator.replaceSource(checkbox, "[x]", expectedRevision: revision)
        let expected = source.replacingOccurrences(of: "| old |", with: "| longer |").replacingOccurrences(of: "[ ]", with: "[x]")
        #expect(h.source == expected, "\(h.state)")
    }

    @Test("H03: a table rendered before the cell was typed into cannot overwrite that typing")
    func staleTableDuringCellEdit() throws {
        let h = try HardeningEditor(Self.namedTable)
        let revision = h.coordinator.sourceRevision
        let analysis = MarkdownAnalysis(source: Self.namedTable)
        let table = try #require(analysis.tables.first?.range)
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.insertText("longer", replacementRange: NSRange(location: 0, length: 3))
        h.coordinator.replaceSource(table, "| stale |\n| --- |", expectedRevision: revision)
        #expect(h.source == Self.namedTable.replacingOccurrences(of: "| old |", with: "| longer |"), "\(h.state)")
    }

    // The caret is in the first paragraph, so its syntax is visible. It must stay visible until the edit is mapped.
    nonisolated static let editsNextToVisibleSyntax: [(source: String, typed: String, target: String, new: String, expected: String)] = [
        ("**Intro**\n\n| A | B |\n| --- | --- |\n| old | data |\n\nAfter", "longer", "After", "Later",
         "**Intro**\n\n| A | B |\n| --- | --- |\n| longer | data |\n\nLater"),
        ("**Intro**\n\n| A | B |\n| --- | --- |\n| old | data |\n\nAfter", "longer", "Intro", "Start",
         "**Start**\n\n| A | B |\n| --- | --- |\n| longer | data |\n\nAfter"),
        ("[click](https://example.com)\n\n| A | B |\n| --- | --- |\n| old | 2 |\n\nEnd of note", "", "End", "Fin",
         "[click](https://example.com)\n\n| A | B |\n| --- | --- |\n| old | 2 |\n\nFin of note"),
        ("# Title\n\n| A | B |\n| --- | --- |\n| old | 2 |\n\nEnd", "x", "End", "Fin",
         "# Title\n\n| A | B |\n| --- | --- |\n| x | 2 |\n\nFin"),
    ]

    @Test("H03: a replacement next to visible syntax lands on its target while a cell is open", arguments: editsNextToVisibleSyntax)
    func replacementNextToVisibleSyntax(source: String, typed: String, target: String, new: String, expected: String) throws {
        let h = try HardeningEditor(source, caret: 2)
        let cell = try h.openCell(row: 1, column: 0)
        if !typed.isEmpty { cell.textView.insertText(typed, replacementRange: NSRange(location: 0, length: 3)) }
        _ = h.view.shouldChangeText(in: try h.displayRange(of: target), replacementString: new)
        #expect(h.source == expected, "\(h.state)")
    }

    @Test("H03: text added at the end of the note while a cell is open stays at the end")
    func insertionAtEndNextToVisibleSyntax() throws {
        let h = try HardeningEditor("**Intro**\n\n| A | B |\n| --- | --- |\n| old | 2 |\n\nAfter", caret: 0)
        _ = try h.openCell(row: 1, column: 0)
        _ = h.view.shouldChangeText(in: NSRange(location: h.view.string.utf16.count, length: 0), replacementString: "!")
        #expect(h.source == "**Intro**\n\n| A | B |\n| --- | --- |\n| old | 2 |\n\nAfter!", "\(h.state)")
    }

    @Test("H03: an image that waited for a save lands at its source position, before the syntax")
    func deferredImportBeforeSyntax() throws {
        let folder = try HardeningFolder()
        defer { folder.remove() }
        let h = try HardeningEditor("**Intro**\n\n| A | B |\n| --- | --- |\n| old | 2 |\n", caret: 0, documentURL: folder.document)
        _ = try h.openCell(row: 1, column: 0)
        h.coordinator.pendingImageImport = (HardeningImages.png, "png", NSRange(location: 0, length: 0), Date())
        h.coordinator.completePendingImageImport()
        #expect(h.source == "![](note.assets/note-image.png)**Intro**\n\n| A | B |\n| --- | --- |\n| old | 2 |\n", "\(h.state)")
    }

    @Test("H03: ticking a checkbox commits an unfinished composition in the cell first")
    func checkboxDuringCellComposition() throws {
        let source = Self.namedTable + "\n- [ ] task\n"
        let h = try HardeningEditor(source)
        let revision = h.coordinator.sourceRevision
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.setMarkedText("日本語です", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: 0, length: 3))
        h.coordinator.replaceSource((source as NSString).range(of: "[ ]"), "[x]", expectedRevision: revision)
        let expected = source.replacingOccurrences(of: "| old |", with: "| 日本語です |").replacingOccurrences(of: "[ ]", with: "[x]")
        #expect(h.source == expected, "\(h.state)")
    }

    @Test("H03: a stale table cannot overwrite an unfinished composition in the cell")
    func staleTableDuringCellComposition() throws {
        let h = try HardeningEditor(Self.namedTable)
        let revision = h.coordinator.sourceRevision
        let table = try #require(MarkdownAnalysis(source: Self.namedTable).tables.first?.range)
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 3))
        h.coordinator.replaceSource(table, "| stale |\n| --- |", expectedRevision: revision)
        #expect(h.source == Self.namedTable.replacingOccurrences(of: "| old |", with: "| 日本 |"), "\(h.state)")
    }

    @Test("H03: typing in the note while a cell is open closes the cell and keeps both edits")
    func typingInNoteClosesCellAndKeepsBoth() throws {
        let h = try HardeningEditor(Self.smallTable)
        let cell = try h.openCell(row: 1, column: 0)
        cell.textView.insertText("x", replacementRange: NSRange(location: 0, length: 3))
        h.view.insertText("New ", replacementRange: NSRange(location: 0, length: 0))
        #expect(h.view.activeTableCell == nil, "\(h.state)")
        #expect(h.source == "New Intro\n\n| A | B |\n| --- | --- |\n| x | data |\n\nAfter\n", "\(h.state)")
    }
}

extension HardeningEditor {
    /// Types at the end of the same cell: in the open cell editor if it survived the outside
    /// change, otherwise in a reopened one, so either kind of fix reaches the same source.
    fileprivate func continueTyping(inCellRow row: Int, column: Int, _ text: String) throws {
        let cell = try view.activeTableCell ?? openCell(row: row, column: column)
        typeAtEnd(of: cell, text)
        view.finishTableCellEditing()
    }
}
