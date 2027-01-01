import Foundation
import Testing
@testable import TulisCore

@Test func parsesEscapedPipesAndPipesInCode() throws {
    let source = "| Name | Value |\n| --- | --- |\n| `a|b` | one\\|two |"
    let table = try #require(MarkdownTable(source: source))
    #expect(table.headers == ["Name", "Value"])
    #expect(table.rows == [["`a|b`", "one\\|two"]])
    #expect(table.serialized() == source)
}

@Test func parsesAllAlignmentForms() throws {
    let table = try #require(MarkdownTable(source: "A | B | C | D\n--- | :--- | :---: | ---:\n"))
    #expect(table.alignments == [.none, .left, .center, .right])
}

@Test func editsRowsColumnsCellsAndAlignment() throws {
    var table = try #require(MarkdownTable(source: "| A | B |\n| --- | --- |\n| one | two |"))
    let setHeader = table.setHeader(column: 0, text: "First")
    let setCell = table.setCell(row: 0, column: 1, text: "deux")
    let insertedRow = table.insertRow(at: 1)
    let insertedColumn = table.insertColumn(at: 1)
    let aligned = table.setAlignment(.center, column: 1)
    let removedColumn = table.removeColumn(at: 1)
    let removedRow = table.removeRow(at: 1)
    #expect(setHeader && setCell && insertedRow && insertedColumn && aligned && removedColumn && removedRow)
    #expect(table.serialized() == "| First | B |\n| --- | --- |\n| one | deux |")
}

@Test func invalidOperationsAreRejectedAndOneColumnIsProtected() throws {
    var table = try #require(MarkdownTable(source: "| A |\n| --- |"))
    let newlineRejected = table.setCell(row: 0, column: 0, text: "bad\nvalue")
    let columnRejected = table.setCell(row: 0, column: 2, text: "bad")
    let rowInsertRejected = table.insertRow(at: 2)
    let rowRemoveRejected = table.removeRow(at: 0)
    let columnRemoveRejected = table.removeColumn(at: 0)
    let alignmentRejected = table.setAlignment(.right, column: 3)
    #expect(!newlineRejected && !columnRejected && !rowInsertRejected && !rowRemoveRejected && !columnRemoveRejected && !alignmentRejected)
    #expect(table.serialized() == "| A |\n| --- |")
}

@Test func rejectsMalformedAndThematicBreakInput() {
    #expect(MarkdownTable(source: "---") == nil)
    #expect(MarkdownTable(source: "| A | B |\n| --- | :x: |") == nil)
    #expect(MarkdownTable(source: "| A | B |\n| --- | --- |\n| only one |") == nil)
    #expect(MarkdownTable(source: "A | B\n--- | ---\n| incomplete `code | row")?.rows == [["incomplete `code", "row"]])
}

@Test func preservesCRLFUnicodeAndUnchangedSourceExactly() throws {
    let source = "| 言語 | 顔 |\r\n| --- | --- |\r\n| 日本語 | 🙂 |\r\n"
    var table = try #require(MarkdownTable(source: source))
    #expect(table.serialized() == source)
    let changed = table.setCell(row: 0, column: 1, text: "🚀")
    #expect(changed)
    #expect(table.serialized() == "| 言語 | 顔 |\r\n| --- | --- |\r\n| 日本語 | 🚀 |\r\n")
}

@Test func escapesPipesEnteredInGridCell() throws {
    var table = try #require(MarkdownTable(source: "A | B\n--- | ---"))
    let inserted = table.insertRow(at: 0)
    let changed = table.setCell(row: 0, column: 1, text: "left | right")
    #expect(inserted && changed)
    #expect(table.serialized() == "A | B\n--- | ---\n|  | left \\| right |")
}
