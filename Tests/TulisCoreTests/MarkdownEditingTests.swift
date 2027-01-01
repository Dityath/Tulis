import Foundation
import Testing
@testable import TulisCore

private func applied(_ transaction: EditTransaction?, to source: String) -> (String, NSRange)? {
    guard let transaction, let result = transaction.apply(to: source) else { return nil }
    return (result.source, result.selection)
}

@Test func transactionUsesUTF16AndRejectsInvalidRanges() {
    let source = "🙂abc"
    let edit = EditTransaction(edits: [TextEdit(range: NSRange(location: 2, length: 1), replacement: "X")], selection: NSRange(location: 3, length: 0))
    #expect(edit.apply(to: source)?.source == "🙂Xbc")
    #expect(EditTransaction(edits: [TextEdit(range: NSRange(location: 99, length: 0), replacement: "x")], selection: NSRange(location: 0, length: 0)).apply(to: source) == nil)
}

@Test func emphasisToggleWrapsAndUnwraps() {
    let source = "🙂word"
    let selection = NSRange(location: 2, length: 4)
    let wrapped = applied(MarkdownEditing.command(.bold, source: source, selection: selection), to: source)
    #expect(wrapped?.0 == "🙂**word**")
    #expect(wrapped?.1 == NSRange(location: 4, length: 4))
    let unwrapped = wrapped.flatMap { applied(MarkdownEditing.command(.bold, source: $0.0, selection: $0.1), to: $0.0) }
    #expect(unwrapped?.0 == source)
}

@Test func listContinuationPreservesCRLFAndNumbers() {
    let source = "1. first\r\n2. second"
    let caret = NSRange(location: 8, length: 0)
    let result = applied(MarkdownEditing.command(.newline, source: source, selection: caret), to: source)
    #expect(result?.0 == "1. first\r\n2. \r\n3. second")
}

@Test func taskToggleAndNestedEmptyEnter() {
    let source = "  - [x] done\n  - "
    let task = applied(MarkdownEditing.command(.toggleTask, source: source, selection: NSRange(location: 5, length: 0)), to: source)
    #expect(task?.0 == "  - [ ] done\n  - ")
    let nested = "  - "
    let exit = applied(MarkdownEditing.command(.newline, source: nested, selection: NSRange(location: 4, length: 0)), to: nested)
    #expect(exit?.0 == "- ")
}

@Test func autoPairWrapSkipAndDelete() {
    let wrapped = applied(MarkdownEditing.typedText("(", source: "word", selection: NSRange(location: 0, length: 4)), to: "word")
    #expect(wrapped?.0 == "(word)")
    let pair = MarkdownEditing.typedText("[", source: "", selection: NSRange(location: 0, length: 0))
    #expect(pair?.apply(to: "")?.source == "[]")
    let deletion = MarkdownEditing.deleteBackward(source: "[]", selection: NSRange(location: 1, length: 0))
    #expect(deletion?.apply(to: "[]")?.source == "")
}

@Test func strongAutoPairExpandsOnSecondTypedStarAndSkipsClosers() {
    // A lone `*` at line start is a list marker and stays literal.
    #expect(MarkdownEditing.typedText("*", source: "", selection: NSRange(location: 0, length: 0)) == nil)
    let opening: (String, NSRange)? = ("*", NSRange(location: 1, length: 0))
    let strong = opening.flatMap { applied(MarkdownEditing.typedText("*", source: $0.0, selection: $0.1), to: $0.0) }
    #expect(strong?.0 == "****")
    #expect(strong?.1 == NSRange(location: 2, length: 0))
    let content = "**x**"
    let firstCloser = MarkdownEditing.typedText("*", source: content, selection: NSRange(location: 3, length: 0))
    #expect(firstCloser?.edits.isEmpty == true)
    #expect(firstCloser?.selection == NSRange(location: 4, length: 0))
    let secondCloser = MarkdownEditing.typedText("*", source: content, selection: NSRange(location: 4, length: 0))
    #expect(secondCloser?.edits.isEmpty == true)
    #expect(secondCloser?.selection == NSRange(location: 5, length: 0))

    let paragraph = "hello ** world"
    let paragraphPair = applied(MarkdownEditing.typedText("*", source: paragraph, selection: NSRange(location: 7, length: 0)), to: paragraph)
    #expect(paragraphPair?.0 == "hello **** world")
    #expect(paragraphPair?.1 == NSRange(location: 8, length: 0))
}

@Test func starAfterWordRemainsLiteral() {
    #expect(MarkdownEditing.typedText("*", source: "word", selection: NSRange(location: 4, length: 0)) == nil)
}

@Test func indentAndOutdentPreserveNestedSubtreeDepths() {
    let source = "- prior\n- chosen\n  continuation\n  - nested\n- after"
    let selection = NSRange(location: 10, length: 0)
    let indented = applied(MarkdownEditing.command(.indent, source: source, selection: selection), to: source)
    #expect(indented?.0 == "- prior\n  - chosen\n    continuation\n    - nested\n- after")
    let restored = indented.flatMap { applied(MarkdownEditing.command(.outdent, source: $0.0, selection: $0.1), to: $0.0) }
    #expect(restored?.0 == source)
}

@Test func tabOutsideListAndInsideCodeRemainNoOps() {
    #expect(MarkdownEditing.command(.indent, source: "plain", selection: NSRange(location: 1, length: 0)) == nil)
    let code = "```\n- item\n```"
    #expect(MarkdownEditing.command(.newline, source: code, selection: NSRange(location: 7, length: 0)) == nil)
}

@Test func deleteBackwardAtEOFIsSafeForUnpairedOpenersAndUnicode() {
    for source in ["*", "**", "`", "(", "[", "\"", "🙂*", "e\u{301}*"] {
        let caret = (source as NSString).length
        #expect(MarkdownEditing.deleteBackward(source: source, selection: NSRange(location: caret, length: 0)) == nil)
    }
}

@Test func newlineAtFollowingLineStartUsesFollowingListItem() {
    let source = "- first\n- second"
    let result = applied(MarkdownEditing.command(.newline, source: source, selection: NSRange(location: 8, length: 0)), to: source)
    #expect(result?.0 == "- first\n- \n- second")
    let ordered = "1. first\n2. second\n3. third"
    let beforeSecond = applied(MarkdownEditing.command(.newline, source: ordered, selection: NSRange(location: 9, length: 0)), to: ordered)
    #expect(beforeSecond?.0 == "1. first\n2. \n3. second\n4. third")
}

@Test func newTaskContinuationIsUncheckedForBothCheckboxCases() {
    for checked in ["x", "X"] {
        let source = "- [\(checked)] done"
        let result = applied(MarkdownEditing.command(.newline, source: source, selection: NSRange(location: (source as NSString).length, length: 0)), to: source)
        #expect(result?.0 == "- [\(checked)] done\n- [ ] ")
    }
}

@Test func emptyNestedEnterOutdentsExactlyOneLevel() {
    let source = "- a\n  - b\n    - "
    let result = applied(MarkdownEditing.command(.newline, source: source, selection: NSRange(location: (source as NSString).length, length: 0)), to: source)
    #expect(result?.0 == "- a\n  - b\n  - ")
}

@Test func newlineReplacesSelectedListText() {
    let source = "- one"
    let result = applied(MarkdownEditing.command(.newline, source: source, selection: NSRange(location: 2, length: 3)), to: source)
    #expect(result?.0 == "- \n- ")
}

@Test func orderedContinuationRenumbersAllSameLevelSiblingsOnly() {
    let source = "1. first\n2. second\n3. third\n4. fourth\n  1. nested\n5. fifth"
    let result = applied(MarkdownEditing.command(.newline, source: source, selection: NSRange(location: 8, length: 0)), to: source)
    #expect(result?.0 == "1. first\n2. \n3. second\n4. third\n5. fourth\n  1. nested\n6. fifth")
}

@Test func headingAndParagraphMapSelectionToContent() {
    let paragraph = applied(MarkdownEditing.command(.paragraph, source: "# word", selection: NSRange(location: 0, length: 6)), to: "# word")
    #expect(paragraph?.0 == "word")
    #expect(paragraph?.1 == NSRange(location: 0, length: 4))
    let heading = applied(MarkdownEditing.command(.heading(1), source: "word", selection: NSRange(location: 0, length: 4)), to: "word")
    #expect(heading?.0 == "# word")
    #expect(heading?.1 == NSRange(location: 2, length: 4))
    let multiline = "word\nother"
    let result = applied(MarkdownEditing.command(.heading(1), source: multiline, selection: NSRange(location: 0, length: (multiline as NSString).length)), to: multiline)
    #expect(result?.0 == "# word\n# other")
    #expect(result?.1 == NSRange(location: 2, length: 12))
}

@Test func structuralCommandsIgnoreIndentedCodeAndLongFenceContents() {
    let indented = "    - literal"
    #expect(MarkdownEditing.command(.newline, source: indented, selection: NSRange(location: 8, length: 0)) == nil)
    let fenced = "````md\n```\n- [ ] literal\n````\n"
    let selection = NSRange(location: 15, length: 0)
    #expect(MarkdownEditing.command(.newline, source: fenced, selection: selection) == nil)
    #expect(MarkdownEditing.command(.toggleTask, source: "prose - [ ] task", selection: NSRange(location: 10, length: 0)) == nil)
}

@Test func structuralCommandsMatchWithCachedAnalysis() {
    let cases: [(MarkdownCommand, String, NSRange)] = [
        (.newline, "- item", NSRange(location: 3, length: 0)),
        (.newline, "1. first\n2. second\n3. third", NSRange(location: 8, length: 0)),
        (.newline, "- parent\n  - child\n    - ", NSRange(location: 26, length: 0)),
        (.newline, "- [x] task\r\n- next", NSRange(location: 5, length: 0)),
        (.newline, "- ", NSRange(location: 2, length: 0)),
        (.newline, "- item\n", NSRange(location: 7, length: 0)),
        (.indent, "- one\n- two\n- three", NSRange(location: 0, length: 10)),
        (.outdent, "  - one\n  - two\nheading", NSRange(location: 2, length: 10)),
        (.heading(2), "one\ntwo\nthree", NSRange(location: 0, length: 13)),
        (.toggleTask, "- [ ] task", NSRange(location: 3, length: 0))
    ]

    for (command, source, selection) in cases {
        let cached = MarkdownAnalysis(source: source)
        #expect(MarkdownEditing.command(command, source: source, selection: selection)
                == MarkdownEditing.command(command, source: source, selection: selection, analysis: cached))
    }
}

// MARK: - lines(in:selection:) differential tests

/// Base-commit behavior: scan every line, then filter by selection.
private func referenceLines(_ source: String, _ selection: NSRange) -> [MarkdownEditing.Line]? {
    let ns = source as NSString
    guard selection.location >= 0, selection.length >= 0, selection.location + selection.length <= ns.length else { return nil }
    var all: [MarkdownEditing.Line] = []
    var start = 0
    while start < ns.length {
        let full = ns.lineRange(for: NSRange(location: start, length: 0))
        var contentEnd = NSMaxRange(full)
        while contentEnd > full.location, ns.character(at: contentEnd - 1) == 0x0A || ns.character(at: contentEnd - 1) == 0x0D { contentEnd -= 1 }
        all.append(.init(start: full.location, end: NSMaxRange(full), contentEnd: contentEnd,
                         text: ns.substring(with: NSRange(location: full.location, length: contentEnd - full.location))))
        start = NSMaxRange(full)
    }
    if ns.length == 0 || ns.character(at: ns.length - 1) == 0x0A {
        all.append(.init(start: ns.length, end: ns.length, contentEnd: ns.length, text: ""))
    }
    return all.filter { line -> Bool in
        if selection.length != 0 {
            return line.start < NSMaxRange(selection) && line.end > selection.location
        }
        let location: Int = selection.location
        let containsCaret: Bool = line.start <= location && location < line.end
        let emptyLineAtCaret: Bool = location == line.start && line.start == line.end
        let caretAtEnd: Bool = ns.length > 0 && ns.character(at: ns.length - 1) != 0x0A && location == ns.length && line.end == location
        return containsCaret || emptyLineAtCaret || caretAtEnd
    }
}

@Test func localLineSelectionMatchesFullScanForEverySelection() {
    let documents = ["", "\n", "a", "a\n", "a\nb", "a\nb\n", "- a\n- b\n", "- a\r\n- b\r\n", "a\r\nb", "a\rb\r", "\n\n", "\r\n",
                     "🙂a\n😀\nb", "1. x\n2. y\n", "x\n\n\ny"]
    for document in documents {
        let length = (document as NSString).length
        for location in 0...length {
            for selectionLength in 0...(length - location) {
                let selection = NSRange(location: location, length: selectionLength)
                #expect(MarkdownEditing.lines(in: document, selection: selection) == referenceLines(document, selection),
                        "document \(document.debugDescription) selection \(selection)")
            }
        }
    }
    #expect(MarkdownEditing.lines(in: "abc", selection: NSRange(location: 2, length: 5)) == nil)
    #expect(MarkdownEditing.lines(in: "abc", selection: NSRange(location: NSNotFound, length: 0)) == nil)
}

@Test func selectAllHeadingSkipsTrailingEmptyLine() {
    let source = "a\nb\n"
    let result = applied(MarkdownEditing.command(.heading(1), source: source, selection: NSRange(location: 0, length: 4)), to: source)
    #expect(result?.0 == "# a\n# b\n")
}

@Test func caretAtEndOfTextOnEmptyLastLine() {
    let source = "- a\n"
    let lines = MarkdownEditing.lines(in: source, selection: NSRange(location: 4, length: 0))
    #expect(lines?.map(\.text) == [""])
    let toggled = applied(MarkdownEditing.command(.toggleTask, source: source, selection: NSRange(location: 4, length: 0)), to: source)
    #expect(toggled == nil)
}

@Test func mismatchedAnalysisIsIgnored() {
    let source = "- a\n"
    let stale = MarkdownAnalysis(source: "- [ ] a much longer stale document\n- b\n- c\n")
    let direct = applied(MarkdownEditing.command(.toggleTask, source: source, selection: NSRange(location: 0, length: 0)), to: source)
    let withStale = applied(MarkdownEditing.command(.toggleTask, source: source, selection: NSRange(location: 0, length: 0), analysis: stale), to: source)
    #expect(direct?.0 == "- [ ] a\n")
    #expect(withStale?.0 == direct?.0)
}

@Test func canonicallyEquivalentStaleAnalysisIsIgnored() {
    // Precomposed "é" (U+00E9) and decomposed "e\u{301}" are canonically equivalent, so Swift `==` treats
    // them as equal, but their UTF-16 offsets differ by one. The stale analysis must not be reused.
    let source = "- e\u{301}\n- [ ] b\n"
    let stale = MarkdownAnalysis(source: "- \u{e9}\n- [ ] b\n")
    let caret = NSRange(location: 11, length: 0) // inside "b" on the second line
    let direct = applied(MarkdownEditing.command(.toggleTask, source: source, selection: caret, analysis: nil), to: source)
    let withStale = applied(MarkdownEditing.command(.toggleTask, source: source, selection: caret, analysis: stale), to: source)
    #expect(direct != nil)
    #expect(withStale?.0 == direct?.0)
    #expect(withStale?.0 == "- e\u{301}\n- [x] b\n")
}
