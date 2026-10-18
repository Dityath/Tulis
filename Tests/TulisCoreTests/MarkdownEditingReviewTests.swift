import Foundation
import Testing
@testable import TulisCore

private func run(_ t: EditTransaction?, _ source: String) -> String? { t?.apply(to: source)?.source }
private func at(_ s: String, _ marker: String) -> NSRange { NSRange(location: (s as NSString).range(of: marker).location, length: 0) }

@Test func indentWorksWhenPreviousSiblingHasChildrenOrContinuation() {
    let nested = "- a\n  - b\n- c"
    #expect(run(MarkdownEditing.command(.indent, source: nested, selection: at(nested, "c")), nested) == "- a\n  - b\n  - c")
    let cont = "- a\n  continued\n- b"
    #expect(run(MarkdownEditing.command(.indent, source: cont, selection: at(cont, "b")), cont) == "- a\n  continued\n  - b")
}

@Test func orderedNestingUsesMarkerWidth() {
    let source = "1. a\n2. b"
    let indented = run(MarkdownEditing.command(.indent, source: source, selection: at(source, "b")), source)
    #expect(indented == "1. a\n   1. b")
    let back = run(MarkdownEditing.command(.outdent, source: indented ?? "", selection: at(indented ?? "", "b")), indented ?? "")
    #expect(back == source)
    let wide = "10. a\n11. b"
    #expect(run(MarkdownEditing.command(.indent, source: wide, selection: at(wide, "b")), wide) == "10. a\n    1. b")
}

@Test func orderedRenumberingUsesConsistentDepthForThreeSpaceChildren() {
    let source = "1. a\n   1. x\n2. b\n3. c"
    let result = run(MarkdownEditing.command(.newline, source: source, selection: NSRange(location: 4, length: 0)), source)
    #expect(result == "1. a\n2. \n   1. x\n3. b\n4. c")
    #expect(MarkdownAnalysis(source: source).listItems.map(\.depth) == [0, 1, 0, 0])
}

@Test func autoPairBacktickFenceAndOpenerSkipAndLineStartStar() {
    var source = ""
    var caret = 0
    for ch in ["`", "`", "`"] {
        if let t = MarkdownEditing.typedText(ch, source: source, selection: NSRange(location: caret, length: 0)), let r = t.apply(to: source) {
            source = r.source; caret = r.selection.location
        } else {
            source = (source as NSString).replacingCharacters(in: NSRange(location: caret, length: 0), with: ch); caret += 1
        }
    }
    #expect(source == "```")
    let t = MarkdownEditing.typedText("(", source: "foo)", selection: NSRange(location: 3, length: 0))
    #expect(run(t, "foo)") == "foo())")
    #expect(MarkdownEditing.typedText("*", source: "", selection: NSRange(location: 0, length: 0)) == nil)
    #expect(MarkdownEditing.typedText("*", source: "  ", selection: NSRange(location: 2, length: 0)) == nil)
    #expect(MarkdownEditing.typedText("\"", source: "say", selection: NSRange(location: 3, length: 0)) == nil)
    #expect(run(MarkdownEditing.typedText("\"", source: "say ", selection: NSRange(location: 4, length: 0)), "say ") == "say \"\"")
}

@Test func italicAndBoldTogglesCountFullAsteriskRun() {
    let bold = "**bold**"
    #expect(run(MarkdownEditing.command(.italic, source: bold, selection: NSRange(location: 2, length: 4)), bold) == "***bold***")
    let both = "***bold***"
    let sel3 = NSRange(location: 3, length: 4)
    #expect(run(MarkdownEditing.command(.italic, source: both, selection: sel3), both) == "**bold**")
    #expect(run(MarkdownEditing.command(.bold, source: both, selection: sel3), both) == "*bold*")
    let it = "*bold*"
    #expect(run(MarkdownEditing.command(.italic, source: it, selection: NSRange(location: 1, length: 4)), it) == "bold")
}

@Test func enterWithMultiLineSelectionInOrderedListStillApplies() {
    let source = "1. one\n2. two\n3. three\n4. four"
    let result = MarkdownEditing.command(.newline, source: source, selection: NSRange(location: 3, length: 13))?.apply(to: source)
    #expect(result?.source == "1. \n2.  three\n3. four")
}

@Test func tabAndShiftTabRenumberOrderedItems() {
    let source = "1. a\n2. b\n3. c"
    let tab = MarkdownEditing.command(.indent, source: source, selection: NSRange(location: 8, length: 0))?.apply(to: source)
    #expect(tab?.source == "1. a\n   1. b\n2. c")
    let back = tab.flatMap { MarkdownEditing.command(.outdent, source: $0.source, selection: $0.selection)?.apply(to: $0.source) }
    #expect(back?.source == source)
    let nested = "1. a\n   1. x\n2. b"
    let joined = MarkdownEditing.command(.indent, source: nested, selection: NSRange(location: 16, length: 0))?.apply(to: nested)
    #expect(joined?.source == "1. a\n   1. x\n   2. b")
    let crlf = "1. a\r\n2. b\r\n3. c"
    let crlfTab = MarkdownEditing.command(.indent, source: crlf, selection: NSRange(location: 9, length: 0))?.apply(to: crlf)
    #expect(crlfTab?.source == "1. a\r\n   1. b\r\n2. c")
}

@Test func tabLeavesEarlierSiblingNumbersUntouched() {
    let source = "5. a\n6. b\n7. c"
    #expect(run(MarkdownEditing.command(.indent, source: source, selection: at(source, "c")), source) == "5. a\n6. b\n   1. c")
    let ones = "1. a\n1. b\n1. c"
    #expect(run(MarkdownEditing.command(.indent, source: ones, selection: at(ones, "c")), ones) == "1. a\n1. b\n   1. c")
    let back = "5. a\n6. b\n   1. c"
    #expect(run(MarkdownEditing.command(.outdent, source: back, selection: at(back, "c")), back) == "5. a\n6. b\n7. c")
}

@Test func renumberWidthChangeShiftsChildren() {
    let narrow = "8. a\n9. b\n10. c\n    1. x"
    #expect(run(MarkdownEditing.command(.indent, source: narrow, selection: at(narrow, "b")), narrow) == "8. a\n   1. b\n9. c\n   1. x")
    let wide = "9. a\n   1. b\n      1. x"
    #expect(run(MarkdownEditing.command(.outdent, source: wide, selection: at(wide, "b")), wide) == "9. a\n10. b\n    1. x")
    let crlf = "9. a\r\n   1. b\r\n      1. x"
    #expect(run(MarkdownEditing.command(.outdent, source: crlf, selection: at(crlf, "b")), crlf) == "9. a\r\n10. b\r\n    1. x")
}
