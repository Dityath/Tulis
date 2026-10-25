import Foundation
import Testing
@testable import TulisCore

@Test func hidesMarkdownSyntaxOutsideActiveInlineBlock() {
    let source = "# Title\n\nA **bold** word and [site](https://example.com).\n"
    let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: (source as NSString).length, length: 0))
    #expect(projection.string == "Title\n\nA bold word and site.\n")
    #expect(projection.segments.contains { $0.kind == .hidden })
    #expect(source == "# Title\n\nA **bold** word and [site](https://example.com).\n")
    let caret = (source as NSString).range(of: "bold").location
    let active = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: caret, length: 0))
    #expect(active.string.contains("**bold**"))
    let atHeadingStart = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: 0, length: 0))
    #expect(atHeadingStart.string.hasPrefix("# Title"))
}

@Test func projectionMapsUnicodeAndAttachmentToSource() {
    let source = "🙂 ![cat](cat.png) e\u{301}"
    let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: 0, length: 0))
    #expect(projection.string == "🙂 \u{FFFC} e\u{301}")
    let attachment = (projection.string as NSString).range(of: "\u{FFFC}")
    #expect(projection.sourceRange(forDisplayRange: attachment) == (source as NSString).range(of: "![cat](cat.png)"))
    #expect(projection.displayRange(forSourceRange: (source as NSString).range(of: "cat.png"))?.length == 1)
    #expect(projection.sourceRange(forDisplayRange:NSRange(location:attachment.location,length:0))?.length == 0)
    #expect(projection.sourceRange(forDisplayRange:NSRange(location:NSMaxRange(attachment),length:0))?.length == 0)
    #expect(projection.displayRange(forSourceRange:NSRange(location:attachment.location,length:0))?.length == 0)
    #expect(projection.displayRange(forSourceRange:NSRange(location:NSMaxRange((source as NSString).range(of:"![cat](cat.png)")),length:0))?.length == 0)
}

@Test func listMetadataIsPerLineAndKeepsVisibleMarker() {
    let source = "- [x] first\n  2. nested\n- last\n- [ ]\n"
    let analysis = MarkdownAnalysis(source: source)
    #expect(analysis.listItems.count == 4)
    #expect(analysis.listItems[0].checkbox == .checked)
    #expect(analysis.listItems[1].depth == 1)
    let projection = MarkdownProjection(analysis: analysis, selection: NSRange(location: (source as NSString).length, length: 0))
    #expect(projection.string.contains("- \u{FFFC} first"))
    #expect(projection.string.contains("  2. nested"))
}

@Test func setextAndMalformedMarkdownRemainConservative() {
    let source = "Title\n=====\n\n**unfinished"
    let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: 0, length: 0))
    #expect(projection.string == source)
}

@Test func selectionAcrossBlocksRevealsTouchedConstructs() {
    let source = "**one** and *two*"
    let range = (source as NSString).range(of: "one** and *two")
    let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: range)
    #expect(projection.string == source)
}

@Test func caretMappingKeepsZeroLengthAtHiddenSyntaxAndAttachmentBoundaries() {
    let source = "before **bold** after\n\nelsewhere"
    let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: (source as NSString).range(of:"elsewhere").location, length:0))
    let sourceCaret = (source as NSString).range(of:"**bold**").location
    let displayCaret = (projection.string as NSString).range(of:"bold").location
    let leading = projection.displayRange(forSourceRange:NSRange(location:sourceCaret,length:0), affinity:.leading)
    let trailing = projection.displayRange(forSourceRange:NSRange(location:sourceCaret,length:0), affinity:.trailing)
    #expect(leading == NSRange(location:displayCaret,length:0))
    #expect(trailing == NSRange(location:displayCaret,length:0))
    #expect(projection.sourceRange(forDisplayRange:NSRange(location:displayCaret,length:0), affinity:.leading)?.length == 0)
    #expect(projection.sourceRange(forDisplayRange:NSRange(location:displayCaret,length:0), affinity:.trailing)?.length == 0)
    let fullDisplay = NSRange(location:0,length:(projection.string as NSString).length)
    #expect(projection.sourceRange(forDisplayRange:fullDisplay) == NSRange(location:0,length:(source as NSString).length))
    let partialDisplay = (projection.string as NSString).range(of:"ol")
    #expect(projection.sourceRange(forDisplayRange:partialDisplay) == (source as NSString).range(of:"ol"))
    #expect(projection.displayRange(forSourceRange:NSRange(location:-1,length:0)) == nil)
    let empty = MarkdownProjection(analysis:MarkdownAnalysis(source:""),selection:NSRange(location:0,length:0))
    #expect(empty.sourceRange(forDisplayRange:NSRange(location:0,length:0)) == NSRange(location:0,length:0))
    #expect(empty.displayRange(forSourceRange:NSRange(location:0,length:0)) == NSRange(location:0,length:0))
}

@Test func onlyASTTaskMarkersAdjacentToListMarkerBecomeCheckboxes() {
    let source = "- discuss [x] later\n- [ ] actual task\n  - [x] nested task\n- [x]\n"
    let analysis = MarkdownAnalysis(source:source)
    #expect(analysis.listItems.count == 4)
    #expect(analysis.listItems[0].checkboxRange == nil)
    #expect(analysis.listItems[1].checkbox == .unchecked)
    #expect(analysis.listItems[2].checkbox == .checked)
    // swift-markdown does not expose a checkbox AST value for an otherwise
    // empty task item, so keep it as source instead of inferring one by regex.
    #expect(analysis.listItems[3].checkbox == nil)
    let projection = MarkdownProjection(analysis:analysis,selection:NSRange(location:(source as NSString).length,length:0))
    #expect(projection.attachments.filter { if case .task = $0 { return true }; return false }.count == 2)
}

@Test func manyMarkdownSpansMapSelectionAcrossSourceCorrectly() {
    let paragraphs=(0..<120).map { "item \($0) **bold \($0)**" }
    let source=paragraphs.joined(separator:"\n\n")+"\n\nactive"
    let caret=(source as NSString).range(of:"active").location
    let projection=MarkdownProjection(analysis:MarkdownAnalysis(source:source),selection:NSRange(location:caret,length:0))
    #expect(projection.string.components(separatedBy:"**").count == 1)
    let displaySelection=(projection.string as NSString).range(of:"item 60 bold 60")
    #expect(projection.sourceRange(forDisplayRange:displaySelection) == (source as NSString).range(of:"item 60 **bold 60**"))
}

@Test func wholeDisplaySelectionRetainsHeadingAndLinkSourceEdges() {
    let source="# heading\n\n[link](https://example.test)\n\nother"
    let selection=(source as NSString).range(of:"other")
    let projection=MarkdownProjection(analysis:MarkdownAnalysis(source:source),selection:selection)
    #expect(projection.sourceRange(forDisplayRange:NSRange(location:0,length:(projection.string as NSString).length)) == NSRange(location:0,length:(source as NSString).length))
}

@Test func ASTMetadataIgnoresCodeAndSupportsReferenceAndParenthesizedImages() {
    let source = "```swift\r\n![literal](x.png)\r\n- [x] literal\r\n```\r\n\n`![inline](y.png)` and ![ref][asset] ![nested](a(b).png)\n\n[asset]: images/ref.png\n"
    let analysis = MarkdownAnalysis(source:source)
    #expect(analysis.images.map(\.destination) == ["images/ref.png", "a(b).png"])
    #expect(analysis.listItems.isEmpty)
    #expect(analysis.codeBlocks.count == 1)
    #expect(analysis.codeBlocks[0].language == "swift")
    #expect((source as NSString).substring(with:analysis.codeBlocks[0].contentRange) == "![literal](x.png)\r\n- [x] literal\r\n")
}

@Test func malformedTablesStaySourceAndUnresolvedImageUsesFallback() {
    let source = "![photo][asset]\n\n| A | B |\n| -- |\n\n[asset]: photo.png\n"
    let analysis = MarkdownAnalysis(source:source)
    #expect(analysis.images.count == 1)
    #expect(analysis.tables.isEmpty)
    let fallback = MarkdownProjection(analysis:analysis,selection:NSRange(location:(source as NSString).length,length:0),renderedImageRanges:[])
    #expect(fallback.string == source)
    let rendered = MarkdownProjection(analysis:analysis,selection:NSRange(location:(source as NSString).length,length:0))
    #expect(rendered.string.contains("\u{FFFC}"))
}

@Test func thematicBreakProjectsAsTypedAttachment() {
    let source = "---\n\nparagraph"
    let analysis = MarkdownAnalysis(source:source)
    let projection = MarkdownProjection(analysis:analysis,selection:NSRange(location:(source as NSString).range(of:"paragraph").location,length:0))
    #expect(projection.string.hasPrefix("\u{FFFC}"))
    #expect(projection.attachments.contains(.thematicBreak))
}

@Test func forcedTableRemainsAttachedDuringCellSelectionButRevealAllWins() {
    let source="| A | B |\n| --- | --- |\n| x | y |"
    let analysis=MarkdownAnalysis(source:source)
    let table=analysis.tables[0].range
    let caret=NSRange(location:(source as NSString).range(of:"x").location,length:0)
    let forced=MarkdownProjection(analysis:analysis,selection:caret,forcedRenderedTableRanges:[table])
    #expect(forced.string == "\u{FFFC}")
    #expect(forced.sourceRange(forDisplayRange:NSRange(location:0,length:1)) == table)
    #expect(forced.displayRange(forSourceRange:caret)?.length == 0)
    let revealed=MarkdownProjection(analysis:analysis,selection:caret,revealAll:true,forcedRenderedTableRanges:[table])
    #expect(revealed.string == source)
}

@Test func fullDocumentSelectionOnLargeDocumentMatchesRevealAll() {
    let source = (0..<5000).map { _ in "**b** *i* `c`" }.joined(separator: "\n")
    let analysis = MarkdownAnalysis(source: source)
    let length = (source as NSString).length
    let selected = MarkdownProjection(analysis: analysis, selection: NSRange(location: 0, length: length))
    let revealed = MarkdownProjection(analysis: analysis, selection: NSRange(location: 0, length: length), revealAll: true)
    #expect(selected.string == revealed.string)
    #expect(selected.string == source)
}

@Test func partialActiveRangesMatchBruteForceHiddenSyntax() {
    let source = "# Head **a**\n\nplain *b* and `c`\n\n- item **d**\n\n> quote _e_ ~~f~~\n"
    let analysis = MarkdownAnalysis(source: source)
    let length = (source as NSString).length
    let selections = [NSRange(location: 0, length: 0), NSRange(location: 5, length: 0), NSRange(location: 8, length: 10),
                      NSRange(location: 14, length: 20), NSRange(location: 30, length: 1), NSRange(location: length, length: 0),
                      NSRange(location: 3, length: length - 3), NSRange(location: 12, length: 2)]
    for selection in selections {
        func active(_ r: NSRange) -> Bool {
            selection.length > 0 ? NSIntersectionRange(r, selection).length > 0 : (selection.location >= r.location && selection.location <= NSMaxRange(r))
        }
        let activeBlocks = analysis.blocks.filter { active($0.range) }
        let expected = analysis.spans.filter { span in
            span.kind == .syntaxMarker && !activeBlocks.contains { NSIntersectionRange($0.range, span.range).length > 0 || $0.range == span.range }
        }.map(\.range)
        let projection = MarkdownProjection(analysis: analysis, selection: selection, renderImages: false, renderTables: false)
        let hiddenRanges = projection.segments.filter { $0.kind == .hidden }.map(\.sourceRange)
        // Hidden syntax inside list marker replacements may be dropped as overlapping events; compare the non-list subset.
        let listMarkers = analysis.listItems.map(\.markerRange)
        let filteredExpected = expected.filter { e in !listMarkers.contains { NSIntersectionRange($0, e).length > 0 } }
        let filteredHidden = hiddenRanges.filter { e in !listMarkers.contains { NSIntersectionRange($0, e).length > 0 } }
        #expect(Set(filteredHidden.map { "\($0.location):\($0.length)" }) == Set(filteredExpected.map { "\($0.location):\($0.length)" }), "selection \(selection)")
    }
}

@Test func explicitBlocksDoNotRevealOnCaretOrSelection() {
    let source = "| A | B |\n| --- | --- |\n| one | two |\n\n![alt](missing.png)\n\n```swift\nlet n = 1\n```"
    let analysis = MarkdownAnalysis(source: source)
    for selection in [NSRange(location: 0, length: 0), NSRange(location: 0, length: source.utf16.count)] {
        let projection = MarkdownProjection(analysis: analysis, selection: selection, explicitBlockEditing: true)
        #expect(projection.attachments.count == 3)
        #expect(!projection.string.contains("```"))
        #expect(!projection.string.contains("| --- |"))
        #expect(!projection.string.contains("!["))
        let full = projection.sourceRange(forDisplayRange: NSRange(location: 0, length: projection.string.utf16.count))
        #expect(full == NSRange(location: 0, length: source.utf16.count))
    }
}

@Test func explicitEditRevealsEntireBlockButLeavesOthersRendered() throws {
    let source = "| A | B |\n| --- | --- |\n| **one** | `two` |\n\n![alt](missing.png)\n\n```swift\nlet n = 1\n```"
    let analysis = MarkdownAnalysis(source: source)
    let range = try #require(analysis.tables.first?.range)
    let projection = MarkdownProjection(analysis: analysis, selection: NSRange(location: source.utf16.count, length: 0), explicitBlockEditing: true, editingBlockRange: range)
    #expect(projection.string.contains("**one**"))
    #expect(projection.string.contains("`two`"))
    #expect(projection.attachments.count == 2)
    let display = try #require(projection.displayRange(forSourceRange: range))
    #expect((projection.string as NSString).substring(with: display) == (source as NSString).substring(with: range))
}

@Test func explicitEditKeepsTemporarilyInvalidSourceLiteral() {
    let source = "**unfinished table**\n\n- [ ] task\n\n---\n\n![alt](missing.png)"
    let range = NSRange(location: 0, length: source.utf16.count)
    let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: 0, length: 0), explicitBlockEditing: true, editingBlockRange: range)
    #expect(projection.string == source)
    #expect(projection.attachments.isEmpty)
}
