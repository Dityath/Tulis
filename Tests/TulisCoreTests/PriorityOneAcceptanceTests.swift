import Foundation
import Testing
@testable import TulisCore

private let acceptancePNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p1sAAAAASUVORK5CYII=")!

private func acceptanceApply(_ transaction: EditTransaction?, to source: String) -> (String, NSRange)? {
    guard let transaction, let result = transaction.apply(to: source) else { return nil }
    return (result.source, result.selection)
}

private func acceptanceType(_ character: String, source: String, selection: NSRange) -> (String, NSRange)? {
    if let transaction = MarkdownEditing.typedText(character, source: source, selection: selection) {
        return acceptanceApply(transaction, to: source)
    }
    let insertion = EditTransaction(edits: [TextEdit(range: selection, replacement: character)], selection: NSRange(location: selection.location + character.utf16.count, length: 0))
    return acceptanceApply(insertion, to: source)
}

@Suite("PriorityOneAcceptance")
struct PriorityOneAcceptance {
    @Test func typingStrongDelimitersRemainsBalancedAndLiteralStarIsAvailable() {
        var state: (String, NSRange)? = ("", NSRange(location: 0, length: 0))
        for character in ["*", "*", "w", "o", "r", "d", "*", "*"] {
            guard let current = state else { break }
            state = acceptanceType(character, source: current.0, selection: current.1)
        }
        #expect(state?.0 == "**word**")
        #expect(state?.1 == NSRange(location: 8, length: 0))

        let literalStar = acceptanceType("*", source: "word", selection: NSRange(location: 4, length: 0))
        #expect(literalStar?.0 == "word*")
    }

    @Test func orderedContinuationHandlesCRLFAndTwoDigitNumbers() {
        let source = "9. nine\r\n10. ten"
        let result = acceptanceApply(MarkdownEditing.command(.newline, source: source, selection: NSRange(location: 6, length: 0)), to: source)
        #expect(result?.0 == "9. nin\r\n10. e\r\n11. ten")
    }

    @Test func indentAndOutdentMoveWholeListSubtreeButKeepContinuationText() {
        let source = "- previous\n- parent\n  - child\n    child continuation\n- sibling"
        let selected = NSRange(location: 12, length: 0)
        let indented = acceptanceApply(MarkdownEditing.command(.indent, source: source, selection: selected), to: source)
        #expect(indented?.0 == "- previous\n  - parent\n    - child\n      child continuation\n- sibling")
        let outdented = indented.flatMap { acceptanceApply(MarkdownEditing.command(.outdent, source: $0.0, selection: NSRange(location: 14, length: 0)), to: $0.0) }
        #expect(outdented?.0 == source)
    }

    @Test func indentWithoutPreviousSiblingAndRootOutdentAreNoOps() {
        let source = "- root\n  - child"
        let indent = MarkdownEditing.command(.indent, source: source, selection: NSRange(location: 2, length: 0))
        let outdent = MarkdownEditing.command(.outdent, source: source, selection: NSRange(location: 2, length: 0))
        #expect(indent == nil)
        #expect(outdent == nil)
    }

    @Test func fencedCodeDoesNotBecomeInteractiveListTaskImageOrTable() {
        let source = "```md\n- [ ] task\n![image](photo.png)\n| A | B |\n| --- | --- |\n```\n"
        let analysis = MarkdownAnalysis(source: source)
        #expect(analysis.listItems.isEmpty)
        #expect(analysis.images.isEmpty)
        #expect(analysis.tables.isEmpty)
        let projection = MarkdownProjection(analysis: analysis, selection: NSRange(location: 0, length: 0))
        #expect(projection.string == source)
        let continued = MarkdownEditing.command(.newline, source: source, selection: NSRange(location: 14, length: 0))
        #expect(continued == nil)
    }

    @Test func collapsedProjectionBoundaryMapsToCollapsedSourceCaretAndFullRangeMapsSource() {
        let source = "before **bold** after"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: (source as NSString).length, length: 0))
        let displayBoundary = (projection.string as NSString).range(of: "bold").location
        let mappedCaret = projection.sourceRange(forDisplayRange: NSRange(location: displayBoundary, length: 0))
        #expect(mappedCaret?.length == 0)
        let full = projection.sourceRange(forDisplayRange: NSRange(location: 0, length: (projection.string as NSString).length))
        #expect(full == NSRange(location: 0, length: (source as NSString).length))
    }

    @Test func imageAssetMarkdownEscapesSpacesAndURLReservedCharacters() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("Notes #1.md")
        let imported = try MarkdownAssetStore().importImage(data: acceptancePNG, fileExtension: "png", documentURL: document)
        #expect(imported.markdown.contains("%20"))
        #expect(imported.markdown.contains("%23"))
        #expect(imported.markdown.contains("(") && imported.markdown.contains(")"))
    }

    @Test func repeatedTableCellEditsDoNotMultiplyPipeEscapes() throws {
        var table = try #require(MarkdownTable(source: "A | B\n--- | ---\nleft | right"))
        let firstEdit = table.setCell(row: 0, column: 0, text: "one | two")
        #expect(firstEdit)
        let once = table.serialized()
        var reparsed = try #require(MarkdownTable(source: once))
        let secondEdit = reparsed.setCell(row: 0, column: 1, text: "three | four")
        #expect(secondEdit)
        let twice = reparsed.serialized()
        #expect(twice == "| A | B |\n| --- | --- |\n| one \\| two | three \\| four |")
        #expect(twice.components(separatedBy: "\\|").count == 3)
    }

    @Test func formattingUnicodeSelectionsPreservesEmojiAndCombiningMarks() {
        let source = "🙂e\u{301}tail"
        let selected = "🙂e\u{301}"
        let range = (source as NSString).range(of: selected)
        let wrapped = acceptanceApply(MarkdownEditing.command(.bold, source: source, selection: range), to: source)
        #expect(wrapped?.0 == "**🙂e\u{301}**tail")
        #expect(wrapped?.1 == NSRange(location: 2, length: range.length))
        let unwrapped = wrapped.flatMap { acceptanceApply(MarkdownEditing.command(.bold, source: $0.0, selection: $0.1), to: $0.0) }
        #expect(unwrapped?.0 == source)
    }

    @Test func selectionOnlyProjectionDoesNotChangeCanonicalSource() {
        let source = "A **bold** and *italic*"
        let selection = (source as NSString).range(of: "bold")
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: selection)
        #expect(projection.string == source)
        #expect(projection.analysis.source == source)
        #expect((projection.analysis.source as NSString).length == (source as NSString).length)
    }
}
