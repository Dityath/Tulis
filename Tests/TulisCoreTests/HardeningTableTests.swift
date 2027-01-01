import Foundation
import Testing
@testable import TulisCore

/// Cell contents as `MarkdownTable` reads them back, which is what the editor needs to render a table.
private struct Cells: Equatable, CustomStringConvertible {
    var headers: [String]
    var rows: [[String]]
    var description: String { "\(headers) \(rows)" }
}

/// Edits one cell the way `MarkdownTableSession` does: the table source is cut out at the parsed range
/// and replaced with `serialized()`. Row 0 is the header.
private func editCell(_ document: String, row: Int, column: Int, text: String) throws -> String {
    let info = try #require(MarkdownAnalysis(source: document).tables.first)
    let ns = document as NSString
    var table = try #require(MarkdownTable(source: ns.substring(with: info.range)))
    let changed = row == 0 ? table.setHeader(column: column, text: text) : table.setCell(row: row - 1, column: column, text: text)
    try #require(changed)
    return ns.replacingCharacters(in: info.range, with: table.serialized())
}

/// Tables the editor can render after parsing `document`; an unreadable table shows up as a missing entry.
private func readableTables(_ document: String) -> [Cells] {
    let ns = document as NSString
    return MarkdownAnalysis(source: document).tables.compactMap { info in
        MarkdownTable(source: ns.substring(with: info.range)).map { Cells(headers: $0.headers, rows: $0.rows) }
    }
}

private func lines(_ text: String) -> [String] { text.components(separatedBy: "\n") }

struct HardeningTableEdit: Sendable, CustomTestStringConvertible {
    let name: String
    let document: String
    let row: Int
    let column: Int
    let text: String
    /// Index of the source line that holds the edited cell.
    let editedLine: Int
    var testDescription: String { name }
}

@Suite("Hardening: table cell edits")
struct HardeningTableTests {

    // MARK: H08a

    @Test("H08a: A cell with an unbalanced backtick stays readable after the edit")
    func unbalancedBacktickCellStaysReadable() throws {
        let result = try editCell("| A | B |\n| --- | --- |\n| x | y |\n\nAfter\n", row: 1, column: 0, text: "a ` b")
        withKnownIssue("H08a") {
            #expect(readableTables(result) == [Cells(headers: ["A", "B"], rows: [["a ` b", "y"]])])
        }
    }

    @Test("H08a: A pipe after an unbalanced backtick is escaped when the cell is written")
    func pipeAfterUnbalancedBacktickIsEscaped() throws {
        let result = try editCell("| A | B |\n| --- | --- |\n| x | y |\n\nAfter\n", row: 1, column: 0, text: "a `b | c")
        withKnownIssue("H08a") {
            #expect(result == "| A | B |\n| --- | --- |\n| a `b \\| c | y |\n\nAfter\n")
        }
    }

    @Test("H08a: A cell with an unbalanced backtick and a pipe stays readable after the edit")
    func pipeAfterUnbalancedBacktickStaysReadable() throws {
        let result = try editCell("| A | B |\n| --- | --- |\n| x | y |\n\nAfter\n", row: 1, column: 0, text: "a `b | c")
        withKnownIssue("H08a") {
            #expect(readableTables(result) == [Cells(headers: ["A", "B"], rows: [["a `b \\| c", "y"]])])
        }
    }

    @Test("H08a: A header with an unbalanced backtick stays readable after the edit")
    func unbalancedBacktickHeaderStaysReadable() throws {
        let result = try editCell("| A | B |\n| --- | --- |\n| x | y |\n", row: 0, column: 1, text: "B `")
        withKnownIssue("H08a") {
            #expect(readableTables(result) == [Cells(headers: ["A", "B `"], rows: [["x", "y"]])])
        }
    }

    @Test("H08a: A cell with balanced inline code stays readable after the edit")
    func balancedCodeCellStaysReadable() throws {
        let result = try editCell("| A | B |\n| --- | --- |\n| x | y |\n", row: 1, column: 0, text: "use `x` here")
        #expect(result == "| A | B |\n| --- | --- |\n| use `x` here | y |\n")
        #expect(readableTables(result) == [Cells(headers: ["A", "B"], rows: [["use `x` here", "y"]])])
    }

    @Test("H08a: A plain pipe typed into a cell is escaped and stays readable")
    func plainPipeCellStaysReadable() throws {
        let result = try editCell("| A | B |\n| --- | --- |\n| x | y |\n", row: 1, column: 0, text: "left | right")
        #expect(result == "| A | B |\n| --- | --- |\n| left \\| right | y |\n")
        #expect(readableTables(result) == [Cells(headers: ["A", "B"], rows: [["left \\| right", "y"]])])
    }

    // MARK: H08b

    static let nestedTable = "- parent\n  - child\n\n    A | B\n    --- | ---\n    1 | 2\n"

    @Test("H08b: Editing a cell of a table indented in a list item keeps the table readable")
    func indentedTableStaysReadable() throws {
        let result = try editCell(Self.nestedTable, row: 1, column: 0, text: "one")
        withKnownIssue("H08b") {
            #expect(readableTables(result) == [Cells(headers: ["A", "B"], rows: [["one", "2"]])])
        }
    }

    @Test("H08b: Editing a cell of a table indented in a list item keeps the table inside that item")
    func indentedTableStaysInListItem() throws {
        let result = try editCell(Self.nestedTable, row: 1, column: 0, text: "one")
        let analysis = MarkdownAnalysis(source: result)
        let child = try #require(analysis.listItems.first { $0.depth == 1 })
        let tableRanges = analysis.tables.map(\.range)
        withKnownIssue("H08b") {
            #expect(tableRanges.count == 1 && tableRanges.allSatisfy { NSIntersectionRange($0, child.range) == $0 })
        }
    }

    @Test("H08b: Editing a cell of a top-level table keeps the text around it")
    func topLevelTableEditKeepsSurroundings() throws {
        let result = try editCell("Intro\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\nAfter\n", row: 1, column: 0, text: "one")
        #expect(result == "Intro\n\n| A | B |\n| --- | --- |\n| one | 2 |\n\nAfter\n")
    }

    @Test("H08b: A table indented in a list item is readable before any edit")
    func indentedTableIsReadable() {
        #expect(readableTables(Self.nestedTable) == [Cells(headers: ["A", "B"], rows: [["1", "2"]])])
    }

    // MARK: H08c

    static let alignedTables: [HardeningTableEdit] = [
        HardeningTableEdit(name: "padded with alignment",
                           document: "| Name   | Value |\n| :----- | ----: |\n| a      | 1     |\n| b      | 2     |\n\nAfter\n",
                           row: 1, column: 0, text: "z", editedLine: 2),
        HardeningTableEdit(name: "no outer pipes",
                           document: "Name | Value\n:--- | ---:\na | 1\nb | 2\n",
                           row: 2, column: 1, text: "20", editedLine: 3),
    ]

    @Test("H08c: Editing one cell leaves every other line of the table byte for byte the same", arguments: alignedTables)
    func unchangedRowsKeepTheirBytes(_ edit: HardeningTableEdit) throws {
        let result = try editCell(edit.document, row: edit.row, column: edit.column, text: edit.text)
        var before = lines(edit.document)
        var after = lines(result)
        try #require(before.count == after.count)
        before.remove(at: edit.editedLine)
        after.remove(at: edit.editedLine)
        withKnownIssue("H08c") {
            #expect(after == before)
        }
    }

    @Test("H08c: Editing one cell of an aligned table keeps the table readable with the new value", arguments: alignedTables)
    func editedAlignedTableStaysReadable(_ edit: HardeningTableEdit) throws {
        let original = try #require(readableTables(edit.document).first)
        var expected = original
        if edit.row == 0 { expected.headers[edit.column] = edit.text } else { expected.rows[edit.row - 1][edit.column] = edit.text }
        #expect(readableTables(try editCell(edit.document, row: edit.row, column: edit.column, text: edit.text)) == [expected])
    }

    @Test("H08c: A table whose cells end up unchanged is written back byte for byte")
    func restoredCellKeepsOriginalBytes() throws {
        let source = "| Name   | Value |\n| :----- | ----: |\n| a      | 1     |\n"
        var table = try #require(MarkdownTable(source: source))
        let changed = table.setCell(row: 0, column: 0, text: "z")
        let restored = table.setCell(row: 0, column: 0, text: "a")
        try #require(changed && restored)
        #expect(table.serialized() == source)
    }
}
