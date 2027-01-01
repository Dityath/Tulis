import Foundation
import Testing
@testable import TulisCore

// Cases that a shallow fix would miss: each one shares its cause with a test in the other Hardening files.

private func caret(_ location: Int) -> NSRange { NSRange(location: location, length: 0) }

private func whole(_ source: String) -> NSRange { NSRange(location: 0, length: (source as NSString).length) }

private func text(_ source: String, _ range: NSRange) -> String {
    NSMaxRange(range) <= (source as NSString).length ? (source as NSString).substring(with: range) : "range past the end"
}

private func display(_ source: String) -> String {
    MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: caret((source as NSString).length)).string
}

private func run(_ command: MarkdownCommand, _ source: String, _ selection: NSRange) -> (source: String, selection: NSRange) {
    MarkdownEditing.command(command, source: source, selection: selection)?.apply(to: source) ?? (source, selection)
}

/// Row 0 is the header.
private func editCell(_ document: String, row: Int, column: Int, text newText: String) throws -> String {
    let range = try #require(MarkdownAnalysis(source: document).tables.first?.range)
    var table = try #require(MarkdownTable(source: text(document, range)))
    let changed = row == 0 ? table.setHeader(column: column, text: newText) : table.setCell(row: row - 1, column: column, text: newText)
    try #require(changed)
    return (document as NSString).replacingCharacters(in: range, with: table.serialized())
}

private func cells(_ document: String) -> [[String]]? {
    MarkdownAnalysis(source: document).tables.first
        .flatMap { MarkdownTable(source: text(document, $0.range)) }
        .map { [$0.headers] + $0.rows }
}

struct HardeningDisplayCase: Sendable, CustomTestStringConvertible {
    let source: String
    let expected: String
    var testDescription: String { source.debugDescription }
}

struct HardeningExactRanges: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    var hidden: [String] = []
    var images: [String] = []
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

struct HardeningNestedTable: Sendable, CustomTestStringConvertible {
    let name: String
    let document: String
    let editedLine: Int
    var testDescription: String { name }
}

@Suite("Hardening: related cases")
struct HardeningRelatedCaseTests {

    // MARK: H05

    @Test("H05a: Shift+Tab on a selection that ends inside the indentation ends before the same item")
    func outdentSelectionEndingInIndentation() throws {
        let result = run(.outdent, "- a\n  - b\n    - c", NSRange(location: 4, length: 7))
        try #require(result.source == "- a\n- b\n  - c")
        #expect(result.selection == NSRange(location: 4, length: 4))
    }

    @Test("H05b: Enter on the blank line below a CRLF list is not a list command")
    func enterBelowCRLFList() {
        let transaction = MarkdownEditing.command(.newline, source: "- satu\r\n- dua\r\n", selection: caret(15))
        #expect(transaction == nil)
    }

    @Test("H05b: Tab on the blank line below a CRLF list leaves the item above alone")
    func tabBelowCRLFList() {
        let source = "- satu\r\n- dua\r\n"
        let result = run(.indent, source, caret(15))
        #expect(result.source == source)
    }

    @Test("H05c: Heading on the empty last line of a CRLF file changes only that line")
    func headingOnEmptyLastCRLFLine() {
        let result = run(.heading(1), "hello\r\n", caret(7))
        #expect(result.source == "hello\r\n# ")
    }

    @Test("H05d: The link command on a linked image unwraps it to the image")
    func linkCommandUnwrapsLinkedImage() {
        let source = "[![alt](a.png)](https://x.test)"
        let result = run(.link, source, whole(source))
        #expect(result.source == "![alt](a.png)")
    }

    @Test("H05d: Unwrapping a link keeps a line break at the end of its label",
          arguments: [("[a\n](https://a.test)", "a\n"), ("[a\r\n](https://a.test)", "a\r\n"),
                      ("[a\\\n](https://a.test)", "a\\\n"), ("[\n](https://a.test)", "\n")])
    func linkCommandKeepsTrailingLineBreak(source: String, label: String) {
        #expect(run(.link, source, whole(source)).source == label)
    }

    @Test("H05d: The link command still wraps text that only looks like a link")
    func linkCommandWrapsBracketedText() {
        let source = "[draft] notes (v1)"
        #expect(run(.link, source, whole(source)).source == "[[draft] notes (v1)](url)")
    }

    @Test("H05e: A caret before a nested ordered marker maps to just before that marker")
    func caretBeforeWideListMarker() throws {
        let source = "intro\n\n10. parent\n    1. child"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: caret(0))
        let shown = (projection.string as NSString).range(of: "1. child").location
        let mapped = try #require(projection.sourceRange(forDisplayRange: caret(shown), affinity: .leading))
        withKnownIssue("H05e") {
            #expect(mapped == caret((source as NSString).range(of: "1. child").location))
        }
    }

    // MARK: H06

    static let shiftedLines: [HardeningDisplayCase] = [
        HardeningDisplayCase(source: "para\n  **bold** tail\n\nend", expected: "para\n  bold tail\n\nend"),
        HardeningDisplayCase(source: "> quote\n**bold** tail\n\nend", expected: "quote\nbold tail\n\nend"),
        HardeningDisplayCase(source: "> quote\n>**bold** tail\n\nend", expected: "quote\nbold tail\n\nend"),
        HardeningDisplayCase(source: "- item\n**bold** tail\n\nend", expected: "- item\nbold tail\n\nend"),
        HardeningDisplayCase(source: "a\n  **b** c\n===\n\nend", expected: "a\n  b c\n===\n\nend"),
        HardeningDisplayCase(source: "   para\n**b** c\n\nend", expected: "   para\nb c\n\nend"),
        HardeningDisplayCase(source: "> > > a\n> > > b\n\nend", expected: "a\nb\n\nend"),
        HardeningDisplayCase(source: ">> a\n>> b\n\nend", expected: "a\nb\n\nend"),
        HardeningDisplayCase(source: "> a\n> > b\n> > c\n\nend", expected: "a\nb\nc\n\nend"),
        HardeningDisplayCase(source: "- a\n  b **c\n    d** e\n\nend", expected: "- a\n  b c\n    d e\n\nend"),
        HardeningDisplayCase(source: "- [ ] **a\n  b** c\n\nend", expected: "- \u{FFFC} a\n  b c\n\nend"),
    ]

    @Test("H06: Later lines of any paragraph, heading or quote hide only their own markers", arguments: shiftedLines)
    func laterLineDisplay(_ sample: HardeningDisplayCase) {
        let shown = display(sample.source)
        withKnownIssue("H06") {
            #expect(shown == sample.expected)
        }
    }

    // Comparing the exact strings also catches a fix that drops the formatting instead of moving it to the right place.
    static let exactRanges: [HardeningExactRanges] = [
        HardeningExactRanges(id: "H06", source: "- [ ] task\n  **bold** tail\n\nend", hidden: ["**", "**"]),
        HardeningExactRanges(id: "H06", source: "- [ ] task\n  ![a](b.png) tail text\n\nend", images: ["![a](b.png)"]),
        HardeningExactRanges(id: "H06", source: "- item\n    **bold** tail\n\nend", hidden: ["**", "**"]),
        HardeningExactRanges(id: "H06", source: "- [x] done\n  *it* and ~~gone~~\n", hidden: ["*", "*", "~~", "~~"]),
        HardeningExactRanges(id: "H10a", source: "a\rb\n\n![alt](photo.png)\nimportant note here\n", images: ["![alt](photo.png)"]),
        HardeningExactRanges(id: "H10a", source: "one\rtwo\n**bold** x\nplain words here\n", hidden: ["**", "**"]),
        HardeningExactRanges(id: "H10b", source: "\0 **bold** tail", hidden: ["**", "**"]),
        HardeningExactRanges(id: "H10b", source: "x\0y ![i](p.png) z\n", images: ["![i](p.png)"]),
        HardeningExactRanges(id: "H10b", source: "\0\0 **bold** \0 *t*", hidden: ["**", "**", "*", "*"]),
    ]

    @Test("Range invariant: hidden markers and images are exactly the expected source text", arguments: exactRanges)
    func exactHiddenText(_ sample: HardeningExactRanges) {
        let analysis = MarkdownAnalysis(source: sample.source)
        let hidden = analysis.spans.filter { $0.kind == .syntaxMarker }.map { text(sample.source, $0.range) }
        let images = analysis.images.map { text(sample.source, $0.range) }
        withKnownIssue(Comment(rawValue: sample.id)) {
            #expect([hidden, images] == [sample.hidden, sample.images])
        }
    }

    // MARK: H08

    @Test("H08a: One backtick in each of two cells keeps both cells apart")
    func backtickInTwoCells() throws {
        var table = try #require(MarkdownTable(source: "| A | B |\n| --- | --- |\n| x | y |"))
        let changed = [table.setCell(row: 0, column: 0, text: "x `"), table.setCell(row: 0, column: 1, text: "y `")]
        try #require(changed == [true, true])
        let result = table.serialized() + "\n"
        withKnownIssue("H08a") {
            #expect(cells(result) == [["A", "B"], ["x `", "y `"]])
        }
    }

    // GFM splits cells before it looks for code spans, so an unescaped pipe in code loses the next cell in other readers.
    @Test("H08a: A pipe typed inside a code span is escaped")
    func pipeInCodeSpanIsEscaped() throws {
        let result = try editCell("| A | B |\n| --- | --- |\n| x | y |\n", row: 1, column: 0, text: "`a|b`")
        withKnownIssue("H08a") {
            #expect(result == "| A | B |\n| --- | --- |\n| `a\\|b` | y |\n")
        }
    }

    static let nestedTables: [HardeningNestedTable] = [
        HardeningNestedTable(name: "spaces", document: "- parent\n  - child\n\n    A | B\n    --- | ---\n    1 | 2\n    3 | 4\n", editedLine: 5),
        HardeningNestedTable(name: "tab", document: "- item\n\n\tA | B\n\t:--- | ---\n\t1 | 2\n\t3 | 4\n", editedLine: 4),
    ]

    @Test("H08b: Editing a nested table keeps every other line byte for byte the same", arguments: nestedTables)
    func nestedTableKeepsOtherLines(_ table: HardeningNestedTable) throws {
        let result = try editCell(table.document, row: 1, column: 0, text: "one")
        var before = table.document.components(separatedBy: "\n")
        var after = result.components(separatedBy: "\n")
        try #require(before.count == after.count)
        before.remove(at: table.editedLine)
        after.remove(at: table.editedLine)
        withKnownIssue("H08b") {
            #expect(after == before)
        }
    }

    @Test("H08b: Editing a nested table keeps it readable with the new value", arguments: nestedTables)
    func nestedTableStaysReadable(_ table: HardeningNestedTable) throws {
        let result = try editCell(table.document, row: 1, column: 0, text: "one")
        withKnownIssue("H08b") {
            #expect(cells(result) == [["A", "B"], ["one", "2"], ["3", "4"]])
        }
    }

    @Test("H08b: A nested table with outer pipes is readable")
    func nestedTableWithOuterPipes() {
        let found = cells("- a\n\n  | A | B |\n  | --- | --- |\n  | 1 | 2 |\n")
        withKnownIssue("H08b") {
            #expect(found == [["A", "B"], ["1", "2"]])
        }
    }

    @Test("H08c: Editing a header keeps the delimiter row and the body byte for byte the same")
    func headerEditKeepsOtherLines() throws {
        let result = try editCell("| Name   | V |\n| :----- | ----: |\n| a      | 1 |\n", row: 0, column: 1, text: "W")
        withKnownIssue("H08c") {
            #expect(result.hasSuffix("\n| :----- | ----: |\n| a      | 1 |\n"))
        }
    }

    // MARK: H09

    @Test("H09: Quote markers without spaces do not crash the process either")
    func deepQuoteWithoutSpaces() async {
        await withKnownIssue("H09") {
            await #expect(processExitsWith: .success) {
                // The app parses on the main thread, which has a larger stack than the others.
                await MainActor.run {
                    _ = MarkdownAnalysis(source: "intro\n\n" + String(repeating: ">", count: 30_000) + "boom")
                }
            }
        }
    }
}
