import Foundation
import Testing
@testable import TulisCore

/// What the editor shows while the caret sits at the end of the document, away from the samples above it.
private func display(_ source: String) -> String {
    MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: (source as NSString).length, length: 0)).string
}

private func text(_ source: String, _ range: NSRange) -> String { (source as NSString).substring(with: range) }

struct HardeningRangeSample: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    var expected: String = ""
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

// Each hidden syntax span must match one of these whole shapes; anything else means a shifted range.
private let syntaxShapes: [NSRegularExpression] = [
    #"#{1,6}[ \t]?"#,
    #"\*{1,3}|_{1,3}|~{1,2}"#,
    #"`+"#,
    #"\["#,
    #"\]\([^\n]*\)"#,
    #"[ \t]*(?:>[ \t]?)+"#,
    #"[ \t]*(?:`{3,}|~{3,})[^\n]*"#,
    #"[ \t]*(?:[-*_][ \t]*){3,}\r?\n?"#,
].map { try! NSRegularExpression(pattern: "^(?:\($0))$") }

private let imageShape = try! NSRegularExpression(pattern: #"^!\[[^\]\n]*\]\([^)\n]*\)$"#)

private func matchesWhole(_ regex: NSRegularExpression, _ value: String) -> Bool {
    regex.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length)) != nil
}

/// Every hidden syntax range and image range that does not cover what it claims to cover.
private func rangeViolations(_ source: String) -> [String] {
    let analysis = MarkdownAnalysis(source: source)
    let length = (source as NSString).length
    var violations: [String] = []
    for span in analysis.spans where span.kind == .syntaxMarker {
        guard NSMaxRange(span.range) <= length else { violations.append("syntax \(span.range) past end"); continue }
        let hidden = text(source, span.range)
        if !syntaxShapes.contains(where: { matchesWhole($0, hidden) }) {
            violations.append("syntax \(span.range) hides \(hidden.debugDescription)")
        }
    }
    for image in analysis.images {
        guard NSMaxRange(image.range) <= length else { violations.append("image \(image.range) past end"); continue }
        let covered = text(source, image.range)
        if !matchesWhole(imageShape, covered) { violations.append("image \(image.range) covers \(covered.debugDescription)") }
    }
    return violations
}

@Suite("Hardening: source ranges and projection")
struct HardeningRangeTests {

    // MARK: H05e

    @Test("H05e: A caret right after a nested ordered marker maps to the end of that marker in the source")
    func caretAfterWideListPrefixMapsToMarkerEnd() throws {
        let source = "intro\n\n10. parent\n    1. child"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: 0, length: 0))
        let displayStart = (projection.string as NSString).range(of: " child").location
        let sourceStart = (source as NSString).range(of: " child").location
        try #require(projection.string == "intro\n\n10. parent\n  1. child")
        let mapped = try #require(projection.sourceRange(forDisplayRange: NSRange(location: displayStart, length: 0), affinity: .leading))
        withKnownIssue("H05e") {
            #expect(mapped == NSRange(location: sourceStart, length: 0))
        }
    }

    @Test("H05e: A source caret right after a tab-indented marker maps to the end of the displayed marker")
    func caretAfterNarrowListPrefixMapsToDisplayedMarkerEnd() throws {
        let source = "- a\n\t- b"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: 0, length: 0))
        try #require(projection.string == "- a\n  - b")
        let mapped = try #require(projection.displayRange(forSourceRange: NSRange(location: 6, length: 0), affinity: .leading))
        withKnownIssue("H05e") {
            #expect(mapped == NSRange(location: 7, length: 0))
        }
    }

    @Test("H05e: Selecting a nested ordered item's text maps to that text only")
    func selectionAfterWideListPrefixMapsToText() throws {
        let source = "intro\n\n10. parent\n    1. child"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: 0, length: 0))
        let display = (projection.string as NSString).range(of: " child")
        #expect(projection.sourceRange(forDisplayRange: display) == (source as NSString).range(of: " child"))
    }

    @Test("H05e: A caret right after a two-space nested marker maps to the end of that marker")
    func caretAfterEqualWidthListPrefix() throws {
        let source = "intro\n\n1. parent\n  2. nested"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: 0, length: 0))
        let displayStart = (projection.string as NSString).range(of: " nested").location
        let sourceStart = (source as NSString).range(of: " nested").location
        #expect(projection.sourceRange(forDisplayRange: NSRange(location: displayStart, length: 0), affinity: .leading) == NSRange(location: sourceStart, length: 0))
        #expect(projection.displayRange(forSourceRange: NSRange(location: sourceStart, length: 0), affinity: .leading) == NSRange(location: displayStart, length: 0))
    }

    // MARK: H06

    static let continuationLines: [HardeningRangeSample] = [
        HardeningRangeSample(id: "H06 bold in task", source: "- [ ] task\n  **bold** tail\n\nend", expected: "- \u{FFFC} task\n  bold tail\n\nend"),
        HardeningRangeSample(id: "H06 bold, extra indent", source: "- item\n    **bold** tail\n\nend", expected: "- item\n    bold tail\n\nend"),
        HardeningRangeSample(id: "H06 link in task", source: "- [ ] task\n  [link](https://x.test) tail\n\nend", expected: "- \u{FFFC} task\n  link tail\n\nend"),
        HardeningRangeSample(id: "H06 link, extra indent", source: "- item\n    [link](https://x.test) tail\n\nend", expected: "- item\n    link tail\n\nend"),
        HardeningRangeSample(id: "H06 code in task", source: "- [ ] task\n  `code` tail\n\nend", expected: "- \u{FFFC} task\n  code tail\n\nend"),
        HardeningRangeSample(id: "H06 code, extra indent", source: "- item\n    `code` tail\n\nend", expected: "- item\n    code tail\n\nend"),
        HardeningRangeSample(id: "H06 nested quote", source: "> > line 1\n> > line 2\n\noutside", expected: "line 1\nline 2\n\noutside"),
    ]

    @Test("H06: Inline syntax on a list continuation line hides only its markers", arguments: continuationLines)
    func continuationLineDisplay(_ sample: HardeningRangeSample) {
        let shown = display(sample.source)
        withKnownIssue(Comment(rawValue: sample.id)) {
            #expect(shown == sample.expected)
        }
    }

    @Test("H06: An image on a task continuation line covers exactly the image syntax")
    func continuationLineImageRange() throws {
        let source = "- [ ] task\n  ![a](b.png) tail text\n\nend"
        let image = try #require(MarkdownAnalysis(source: source).images.first)
        withKnownIssue("H06") {
            #expect(text(source, image.range) == "![a](b.png)")
        }
    }

    static let alignedContinuationLines: [HardeningRangeSample] = [
        HardeningRangeSample(id: "bullet", source: "- item\n  **bold** tail\n\nend", expected: "- item\n  bold tail\n\nend"),
        HardeningRangeSample(id: "ordered", source: "1. item\n   **bold** tail\n\nend", expected: "1. item\n   bold tail\n\nend"),
        HardeningRangeSample(id: "link", source: "- item\n  [link](https://x.test) tail\n\nend", expected: "- item\n  link tail\n\nend"),
        HardeningRangeSample(id: "code", source: "- item\n  `code` tail\n\nend", expected: "- item\n  code tail\n\nend"),
        HardeningRangeSample(id: "task, same line", source: "- [ ] **bold** task\n\nend", expected: "- \u{FFFC} bold task\n\nend"),
        HardeningRangeSample(id: "single quote", source: "> quote **b**\n> more *i*\n\nend", expected: "quote b\nmore i\n\nend"),
    ]

    @Test("H06: Inline syntax on a continuation line aligned with the item text hides only its markers", arguments: alignedContinuationLines)
    func alignedContinuationLineDisplay(_ sample: HardeningRangeSample) {
        #expect(display(sample.source) == sample.expected)
    }

    @Test("H06: An image on an aligned continuation line covers exactly the image syntax")
    func alignedContinuationLineImageRange() throws {
        let source = "- item\n  ![a](b.png) tail text\n\nend"
        let image = try #require(MarkdownAnalysis(source: source).images.first)
        #expect(text(source, image.range) == "![a](b.png)")
    }

    // MARK: H10

    @Test("H10a: A lone CR earlier in the file does not shift a later image range")
    func loneCarriageReturnKeepsImageRange() throws {
        let source = "a\rb\n\n![alt](photo.png)\nimportant note here\n"
        let image = try #require(MarkdownAnalysis(source: source).images.first)
        withKnownIssue("H10a") {
            #expect(text(source, image.range) == "![alt](photo.png)")
        }
    }

    @Test("H10a: Bold text after lone CR line breaks is styled and its markers are hidden")
    func loneCarriageReturnLineBreaks() {
        // The caret has to be outside the paragraph, because the paragraph that holds the caret shows its markers.
        let shown = display("a\rb\r**bold** tail\n\nend")
        withKnownIssue("H10a") {
            #expect(shown == "a\rb\rbold tail\n\nend")
        }
    }

    @Test("H10b: A NUL character does not shift later ranges on its line")
    func nulKeepsStrongRange() throws {
        let source = "\0 **bold** tail"
        let strong = try #require(MarkdownAnalysis(source: source).spans.first { $0.kind == .strong })
        withKnownIssue("H10b") {
            #expect(text(source, strong.range) == "**bold**")
        }
    }

    @Test("H10: CRLF line endings keep image and bold ranges")
    func crlfKeepsRanges() throws {
        let source = "a\r\nb\r\n\r\n![alt](photo.png)\r\n**bold** tail\r\n"
        let analysis = MarkdownAnalysis(source: source)
        let image = try #require(analysis.images.first)
        let strong = try #require(analysis.spans.first { $0.kind == .strong })
        #expect(text(source, image.range) == "![alt](photo.png)")
        #expect(text(source, strong.range) == "**bold**")
    }

    @Test("H10b: A NUL on an earlier line does not shift ranges on later lines")
    func nulOnEarlierLine() throws {
        let source = "\0\n**bold** tail"
        let strong = try #require(MarkdownAnalysis(source: source).spans.first { $0.kind == .strong })
        #expect(text(source, strong.range) == "**bold**")
    }

    @Test("H10b: A literal U+FFFD before bold text keeps the bold range")
    func replacementCharacterKeepsStrongRange() throws {
        let source = "\u{FFFD} **bold** tail"
        let strong = try #require(MarkdownAnalysis(source: source).spans.first { $0.kind == .strong })
        #expect(text(source, strong.range) == "**bold**")
    }

    // MARK: Range invariant

    static let samplesWithShiftedRanges: [HardeningRangeSample] = [
        HardeningRangeSample(id: "H06", source: "- [ ] task\n  **bold** tail\n\nend"),
        HardeningRangeSample(id: "H06", source: "- [ ] task\n  ![a](b.png) tail text\n\nend"),
        HardeningRangeSample(id: "H06", source: "- item\n    **bold** tail\n\nend"),
        HardeningRangeSample(id: "H06", source: "- [x] done\n  *it* and ~~gone~~\n"),
        HardeningRangeSample(id: "H10a", source: "a\rb\n\n![alt](photo.png)\nimportant note here\n"),
        HardeningRangeSample(id: "H10a", source: "one\rtwo\n**bold** x\nplain words here\n"),
        HardeningRangeSample(id: "H10b", source: "\0 **bold** tail"),
        HardeningRangeSample(id: "H10b", source: "x\0y ![i](p.png) z\n"),
    ]

    @Test("Range invariant: hidden syntax holds only syntax and images start with ![ (known failures)", arguments: samplesWithShiftedRanges)
    func rangeInvariantKnownFailures(_ sample: HardeningRangeSample) {
        let violations = rangeViolations(sample.source)
        withKnownIssue(Comment(rawValue: sample.id)) {
            #expect(violations == [])
        }
    }

    static let samplesWithCorrectRanges: [HardeningRangeSample] = [
        HardeningRangeSample(id: "headings", source: "# One\n\n## Two **b**\n\n###### Six\n"),
        HardeningRangeSample(id: "emphasis", source: "**bold** *it* ***both*** _u_ __uu__ ~~s~~\n"),
        HardeningRangeSample(id: "links and images", source: "[l](https://x.test) ![i](p.png) [x](https://e.test/a_(b))\n"),
        HardeningRangeSample(id: "inline code", source: "`a` ``b ` c`` tail\n"),
        HardeningRangeSample(id: "unicode before spans", source: "🙂 **bold** and *it* `c` [l](u) ![i](p.png)\n# 見出し **x**\n"),
        HardeningRangeSample(id: "fence and break", source: "```swift\nlet x = 1\n```\n\n---\n\n~~~\nraw\n~~~\n"),
        HardeningRangeSample(id: "quotes", source: "> quote **b**\n> more *i*\n\n> > nested\n"),
        HardeningRangeSample(id: "aligned list continuation", source: "- item\n  **bold** ![a](b.png)\n1. item\n   *it* [l](u)\n"),
        HardeningRangeSample(id: "task same line", source: "- [ ] **bold** task ![a](b.png)\n"),
        HardeningRangeSample(id: "table", source: "| A | **B** |\n| --- | --- |\n| `x` | [l](u) |\n"),
        HardeningRangeSample(id: "CRLF", source: "a\r\nb\r\n\r\n![alt](photo.png)\r\n**bold** tail\r\n"),
        HardeningRangeSample(id: "U+FFFD", source: "\u{FFFD} **bold** tail"),
        HardeningRangeSample(id: "NUL on earlier line", source: "\0\n**bold** ![i](p.png)"),
    ]

    @Test("Range invariant: hidden syntax holds only syntax and images start with ![", arguments: samplesWithCorrectRanges)
    func rangeInvariant(_ sample: HardeningRangeSample) {
        #expect(rangeViolations(sample.source) == [])
    }
}
