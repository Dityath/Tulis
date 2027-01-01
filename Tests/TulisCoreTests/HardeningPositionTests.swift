import Foundation
import Testing
import Markdown
@testable import TulisCore

private func positionDisplay(_ source: String) -> String {
    MarkdownProjection(
        analysis: MarkdownAnalysis(source: source),
        selection: NSRange(location: (source as NSString).length, length: 0)
    ).string
}

private func positionText(_ source: String, _ range: NSRange) -> String {
    (source as NSString).substring(with: range)
}

struct PositionDisplayCase: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    let expected: String
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

struct PositionImageCase: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    let image: String
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

struct PositionMarkerCase: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    let markers: [String]
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

struct PositionLinkCase: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    let links: [String]
    let hasSyntaxMarkers: Bool
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

struct PositionTailCase: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    let link: String
    let tail: String
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

private struct StrongNodeCounter: MarkupWalker {
    var count = 0
    mutating func visitStrong(_ strong: Strong) {
        count += 1
        descendInto(strong)
    }
}

private func markerTexts(_ source: String) -> [String] {
    let analysis = MarkdownAnalysis(source: source)
    return analysis.spans.filter { $0.kind == .syntaxMarker }.map { positionText(source, $0.range) }
}

@Suite("Hardening: source positions")
struct HardeningPositionTests {

    // MARK: H06 — multi-line text

    static let setextHeadingCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "F1 setext bold next",
            source: "Heading\n===\n  **bold** next\n\nend",
            expected: "Heading\n===\n  bold next\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 setext bold swallowing paragraph break",
            source: "Heading\n===\n  **b**\n\nend",
            expected: "Heading\n===\n  b\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 setext emoji bold next",
            source: "Heading\n===\n  🙂 **bold** next\n\nend",
            expected: "Heading\n===\n  🙂 bold next\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 setext CRLF bold next",
            source: "Heading\r\n===\r\n  **bold** next\r\n\r\nend",
            expected: "Heading\r\n===\r\n  bold next\r\n\r\nend"
        ),
        PositionDisplayCase(
            id: "F1 setext image after heading",
            source: "  Heading\n===\n![alt](a.png) tail\n\nend",
            expected: "  Heading\n===\n\u{FFFC} tail\n\nend"
        ),
    ]

    static let lazyContinuationCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "F2 lazy quote indented bold",
            source: "> quote\n  **bold** lazy\n\nend",
            expected: "quote\n  bold lazy\n\nend"
        ),
        PositionDisplayCase(
            id: "F2 lazy image after extra-space list marker",
            source: "-   first\n  ![a](b.png) tail\n\nend",
            expected: "-   first\n  \u{FFFC} tail\n\nend"
        ),
        PositionDisplayCase(
            id: "F2 lazy list one space bold",
            source: "- list\n **bold** 1sp lazy\n\nend",
            expected: "- list\n bold 1sp lazy\n\nend"
        ),
        PositionDisplayCase(
            id: "F2 tab-after-bullet lazy bold",
            source: "-\titem\n  **bold** tail\n\nend",
            expected: "-\titem\n  bold tail\n\nend"
        ),
        PositionDisplayCase(
            id: "F2 tab-after-ordered lazy bold",
            source: "1.\titem\n  **bold** tail\n\nend",
            expected: "1.\titem\n  bold tail\n\nend"
        ),
        PositionDisplayCase(
            id: "F2 ordered second paragraph lazy bold",
            source: "10. parent\n\n    second para\n  **bold** lazy\n\nend",
            expected: "10. parent\n\n    second para\n  bold lazy\n\nend"
        ),
        PositionDisplayCase(
            id: "F2 lazy bold after fenced block in list",
            source: "- item\n\n  ```\n  code\n  ```\n\n  para 1\n **bold** lazy\n\nend",
            expected: "- item\n\n\n  code\n\n\n  para 1\n bold lazy\n\nend"
        ),
        PositionDisplayCase(
            id: "F2 lazy quote tab-indented bold",
            source: "> quote\n\t**bold** tail\n\nend",
            expected: "quote\n\tbold tail\n\nend"
        ),
    ]

    static let backslashCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "F3 backslash paragraph indented bold",
            source: "para\\\n  **bold** tail\n\nend",
            expected: "para\\\n  bold tail\n\nend"
        ),
        PositionDisplayCase(
            id: "F3 backslash task indented bold",
            source: "- [ ] task\\\n  **bold** line 2\n\nend",
            expected: "- \u{FFFC} task\\\n  bold line 2\n\nend"
        ),
        PositionDisplayCase(
            id: "F3 backslash quote bold",
            source: "> quote\\\n> **bold** line 2\n\nend",
            expected: "quote\\\nbold line 2\n\nend"
        ),
        PositionDisplayCase(
            id: "F3 backslash CRLF bold",
            source: "a\\\r\n**bold** b\r\n\r\nend",
            expected: "a\\\r\nbold b\r\n\r\nend"
        ),
        PositionDisplayCase(
            id: "F3 backslash across strong",
            source: "- [ ] **bold 1\\\n  bold 2**\n\nend",
            expected: "- \u{FFFC} bold 1\\\n  bold 2\n\nend"
        ),
        PositionDisplayCase(
            id: "F3 backslash inside setext heading",
            source: "Heading\\\n  **bold**\n===\n\nend",
            expected: "Heading\\\n  bold\n===\n\nend"
        ),
    ]

    static let literalQuoteCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "F4 tab before literal greater-than",
            source: "> a\n\t> **bold** NOT quote\n\nend",
            expected: "a\n\t> bold NOT quote\n\nend"
        ),
        PositionDisplayCase(
            id: "F4 four spaces before literal greater-than with bold",
            source: "> quote\n    > **bold** literal gt\n\nend",
            expected: "quote\n    > bold literal gt\n\nend"
        ),
        PositionDisplayCase(
            id: "F4 four spaces before literal greater-than plain",
            source: "> quote\n    > plain text\n\nend",
            expected: "quote\n    > plain text\n\nend"
        ),
        PositionDisplayCase(
            id: "F4 tab after quote marker stays visible",
            source: ">\tquoted with tab\n\nend",
            expected: "\tquoted with tab\n\nend"
        ),
    ]

    static let multilineCodeCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "F5 multiline code span in task",
            source: "- [ ] task\n  `code\n  span` tail\n\nend",
            expected: "- \u{FFFC} task\n  code\n  span tail\n\nend"
        ),
    ]

    static let nestedQuoteCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "F6 nested quote inside list",
            source: "- > > nested in list\n  > > line 2\n\nend",
            expected: "- nested in list\nline 2\n\nend"
        ),
        PositionDisplayCase(
            id: "F6 nested quote inside list inside quote",
            source: "> - > > double inner\n>   > > line 2\n\nend",
            expected: "- double inner\nline 2\n\nend"
        ),
    ]

    @Test("H06: Setext headings do not spill their inline shift onto the next block", arguments: setextHeadingCases)
    func setextHeadingDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: Lazy continuation lines with leading whitespace and tabs hide only syntax", arguments: lazyContinuationCases)
    func lazyContinuationDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: Backslash hard line breaks do not shift the following line", arguments: backslashCases)
    func backslashLineBreakDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: Greater-than beyond three columns is literal text", arguments: literalQuoteCases)
    func literalQuoteMarkerDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: Multi-line code spans end at the matching backtick run", arguments: multilineCodeCases)
    func multilineCodeSpanDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: Nested quote markers inside list items are hidden", arguments: nestedQuoteCases)
    func nestedQuoteMarkerDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    static let setextImageCases: [PositionImageCase] = [
        PositionImageCase(
            id: "F1 setext image after heading",
            source: "  Heading\n===\n![alt](a.png) tail\n\nend",
            image: "![alt](a.png)"
        ),
        PositionImageCase(
            id: "F2 lazy image after extra-space list marker",
            source: "-   first\n  ![a](b.png) tail\n\nend",
            image: "![a](b.png)"
        ),
    ]

    @Test("H06: Images after setext headings and lazy lines keep their exact range", arguments: setextImageCases)
    func setextAndLazyImageRange(_ sample: PositionImageCase) throws {
        let image = try #require(MarkdownAnalysis(source: sample.source).images.first)
        #expect(positionText(sample.source, image.range) == sample.image)
    }

    static let setextMarkerCases: [PositionMarkerCase] = [
        PositionMarkerCase(
            id: "F1 setext in quote bold outside",
            source: "> Heading\n> ===\n**bold** outside",
            markers: ["**", "**", "> ", "> "]
        ),
        PositionMarkerCase(
            id: "F1 setext in list bold outside",
            source: "- Heading\n  ===\n**bold** outside",
            markers: ["**", "**"]
        ),
        PositionMarkerCase(
            id: "F1 setext followed by list bold",
            source: "Heading\n===\n  - **bold** item",
            markers: ["**", "**"]
        ),
        PositionMarkerCase(
            id: "F1 setext followed by heading bold",
            source: "  Heading\n===\n# **bold** title",
            markers: ["# ", "**", "**"]
        ),
        PositionMarkerCase(
            id: "F1 setext dash underline bold next",
            source: "Heading\n---\n  **bold** next",
            markers: ["**", "**"]
        ),
        PositionMarkerCase(
            id: "F1 setext in list followed by indented bold",
            source: "- Heading\n  ===\n    **bold** indented",
            markers: ["**", "**"]
        ),
    ]

    @Test("H06: Setext heading inline shifts do not move markers in the following block", arguments: setextMarkerCases)
    func setextFollowingBlockMarkers(_ sample: PositionMarkerCase) {
        #expect(markerTexts(sample.source).sorted() == sample.markers.sorted())
    }

    // MARK: H06 — fences in containers and autolinks

    static let listFenceCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "F4 fence in two-digit ordered list",
            source: "10. item\n\n    ```swift\n    let x = 1\n    ```\n\n11. next\n\nend",
            expected: "10. item\n\n\n    let x = 1\n\n\n11. next\n\nend"
        ),
        PositionDisplayCase(
            id: "F4 fence in nested list",
            source: "- a\n  - b\n\n    ```\n    code\n    ```\n\nend",
            expected: "- a\n  - b\n\n\n    code\n\n\nend"
        ),
        PositionDisplayCase(
            id: "F4 fence in extra-space list",
            source: "-   item\n\n    ```\n    code\n    ```\n\nend",
            expected: "-   item\n\n\n    code\n\n\nend"
        ),
        PositionDisplayCase(
            id: "F4 fence in tab list",
            source: "-\titem\n\n\t```swift\n\tlet x = 1\n\t```\n\nend",
            expected: "-\titem\n\n\n\tlet x = 1\n\n\nend"
        ),
        PositionDisplayCase(
            id: "F4 indented code backticks stay visible",
            source: "    ```\n    not a fence",
            expected: "    ```\n    not a fence"
        ),
    ]

    static let autolinkCases: [PositionLinkCase] = [
        PositionLinkCase(
            id: "F5 autolinks",
            source: "See <https://example.com> and <user@example.com> and https://gfm.example.com and www.example.com.\n\nend",
            links: ["<https://example.com>", "<user@example.com>"],
            hasSyntaxMarkers: false
        ),
        PositionLinkCase(
            id: "F5 autolink continuation",
            source: "para\n<https://example.com> **bold**\n\nend",
            links: ["<https://example.com>"],
            hasSyntaxMarkers: true
        ),
        PositionLinkCase(
            id: "F5 autolink in quote continuation",
            source: "> para\n> <https://example.com> **bold**\n\nend",
            links: ["<https://example.com>"],
            hasSyntaxMarkers: true
        ),
    ]

    @Test("H06: Fenced code blocks inside indented containers hide their fences", arguments: listFenceCases)
    func listFenceDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: Angle-bracket autolinks keep a link span without hiding markers", arguments: autolinkCases)
    func autolinkSpans(_ sample: PositionLinkCase) {
        let source = sample.source
        let analysis = MarkdownAnalysis(source: source)
        let links = analysis.spans.filter { $0.kind == .link }.map { positionText(source, $0.range) }
        #expect(links == sample.links)
        let markerTexts = analysis.spans.filter { $0.kind == .syntaxMarker }.map { positionText(source, $0.range) }
        #expect(markerTexts.contains { $0.contains("<") } == false)
        #expect(markerTexts.isEmpty == !sample.hasSyntaxMarkers)
    }

    // MARK: H06 — link and image tails

    static let strictLinkTailCases: [PositionTailCase] = [
        PositionTailCase(
            id: "F1 balanced parentheses in destination",
            source: "see [site](https://x.test/a_(b)_c) tail\n\nend",
            link: "[site](https://x.test/a_(b)_c)",
            tail: "](https://x.test/a_(b)_c)"
        ),
        PositionTailCase(
            id: "F1 angle destination with parenthesis and quoted title",
            source: "see [site](<https://x.test/a)b> \"ti)tle\") tail\n\nend",
            link: "[site](<https://x.test/a)b> \"ti)tle\")",
            tail: "](<https://x.test/a)b> \"ti)tle\")"
        ),
        PositionTailCase(
            id: "F1 single-quoted title with parenthesis",
            source: "see [site](https://x.test 'ti)tle') tail\n\nend",
            link: "[site](https://x.test 'ti)tle')",
            tail: "](https://x.test 'ti)tle')"
        ),
        PositionTailCase(
            id: "F1 parenthesized title",
            source: "see [site](https://x.test (title)) tail\n\nend",
            link: "[site](https://x.test (title))",
            tail: "](https://x.test (title))"
        ),
        PositionTailCase(
            id: "F1 full reference tail",
            source: "see [site][ref] tail\n\n[ref]: https://x.test\n\nend",
            link: "[site][ref]",
            tail: "][ref]"
        ),
        PositionTailCase(
            id: "F1 collapsed reference tail",
            source: "see [site][] tail\n\n[site]: https://x.test\n\nend",
            link: "[site][]",
            tail: "][]"
        ),
        PositionTailCase(
            id: "F1 shortcut reference tail",
            source: "see [site] tail\n\n[site]: https://x.test\n\nend",
            link: "[site]",
            tail: "]"
        ),
    ]

    @Test("H06: Strict link tails accept balanced destinations, titles and references", arguments: strictLinkTailCases)
    func strictLinkTails(_ sample: PositionTailCase) {
        let source = sample.source
        let analysis = MarkdownAnalysis(source: source)
        let links = analysis.spans.filter { $0.kind == .link }.map { positionText(source, $0.range) }
        #expect(links == [sample.link])
        let markers = analysis.spans.filter { $0.kind == .syntaxMarker }.map { positionText(source, $0.range) }
        #expect(markers.contains("["))
        #expect(markers.contains(sample.tail))
    }

    static let strictImageTailCases: [PositionImageCase] = [
        PositionImageCase(
            id: "F1 image label with escaped bracket",
            source: "![alt \\] text](a.png) tail\n\nend",
            image: "![alt \\] text](a.png)"
        ),
        PositionImageCase(
            id: "F1 image label with bracket in code span",
            source: "![alt `]` text](a.png) tail\n\nend",
            image: "![alt `]` text](a.png)"
        ),
        PositionImageCase(
            id: "F1 image label with nested brackets",
            source: "![outer [inner]](a.png) tail\n\nend",
            image: "![outer [inner]](a.png)"
        ),
        PositionImageCase(
            id: "F1 image destination with parentheses",
            source: "![alt](a(b).png) tail\n\nend",
            image: "![alt](a(b).png)"
        ),
        PositionImageCase(
            id: "F1 image angle destination",
            source: "![alt](<a)b.png>) tail\n\nend",
            image: "![alt](<a)b.png>)"
        ),
        PositionImageCase(
            id: "F1 image quoted title",
            source: "![alt](a.png \"title)\") tail\n\nend",
            image: "![alt](a.png \"title)\")"
        ),
    ]

    @Test("H06: Strict image tails accept escapes, code spans and bracketed labels", arguments: strictImageTailCases)
    func strictImageTails(_ sample: PositionImageCase) throws {
        let image = try #require(MarkdownAnalysis(source: sample.source).images.first)
        #expect(positionText(sample.source, image.range) == sample.image)
    }

    // MARK: H06 — multi-line inlines

    static let multilineInlineCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "F1 shifted link hides hello world",
            source: "[x\n](1234567890123456789012) [a](b) hello world (foo) [c](https://example.com)\n\nend",
            expected: "x a hello world (foo) c\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 shifted image hides hello world",
            source: "[x\n](12345678901234567890123) ![a](b) hello world (foo) ![c](https://example.com)\n\nend",
            expected: "x \u{FFFC} hello world (foo) \u{FFFC}\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 multi-line code span shifted link",
            source: "Run `a\n123456789012345678901234` [a](b) hello world (foo) [c](https://example.com)\n\nend",
            expected: "Run a\n123456789012345678901234 a hello world (foo) c\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 multi-line code span shifted image",
            source: "Run `a\n1234567890123456789012345` ![a](b) hello world (foo) ![c](https://example.com)\n\nend",
            expected: "Run a\n1234567890123456789012345 \u{FFFC} hello world (foo) \u{FFFC}\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 multi-line HTML tag shifted link",
            source: "para <span\nclass=\"1234567890123456\"> [a](b) hello world (foo) [c](https://example.com)\n\nend",
            expected: "para <span\nclass=\"1234567890123456\"> a hello world (foo) c\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 multi-line HTML comment shifted link",
            source: "para <!--\n123456789012345678901 --> [a](b) hello world (foo) [c](https://example.com)\n\nend",
            expected: "para <!--\n123456789012345678901 --> a hello world (foo) c\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 multi-line code before bold",
            source: "Run `swift test\n--filter Foo` to check **results**!\n\nend",
            expected: "Run swift test\n--filter Foo to check results!\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 multi-line code inside strong",
            source: "**a `b\nc`** *em*\n\nend",
            expected: "a b\nc em\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 multi-line code inside link label",
            source: "[`a\nb`](https://x.test) **bold**\n\nend",
            expected: "a\nb bold\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 multi-line link before bold",
            source: "[link\n](https://x.test) **bold**\n\nend",
            expected: "link bold\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 multi-line image before bold",
            source: "![alt\n](a.png) **bold**\n\nend",
            expected: "\u{FFFC} bold\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 shifted bold markers after multi-line link",
            source: "[x\n](abcde) **a** b **c**\n\nend",
            expected: "x a b c\n\nend"
        ),
        PositionDisplayCase(
            id: "F1 shifted code spans after multi-line code",
            source: "first `12\n3` ``a`` `b` tail\n\nend",
            expected: "first 12\n3 a b tail\n\nend"
        ),
    ]

    @Test("H06: Multi-line inline nodes keep later line positions calibrated", arguments: multilineInlineCases)
    func multilineInlineDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    // MARK: H06 — quote marker indentation

    static let indentedQuoteLiteralCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "F3 one-space quote then four-space literal gt",
            source: "   > a\n    > plain text\n\nend",
            expected: "a\n    > plain text\n\nend"
        ),
        PositionDisplayCase(
            id: "F3 one-space quote then four-space literal gt bold",
            source: " > a\n    > **bold** literal\n\nend",
            expected: "a\n    > bold literal\n\nend"
        ),
        PositionDisplayCase(
            id: "F3 three-space quote then four-space literal gt bold",
            source: "   > a\n    > **bold** literal\n\nend",
            expected: "a\n    > bold literal\n\nend"
        ),
        PositionDisplayCase(
            id: "F3 three-space quote then six-space literal gt bold",
            source: "   > a\n      > **bold** literal\n\nend",
            expected: "a\n      > bold literal\n\nend"
        ),
        PositionDisplayCase(
            id: "F3 nested quote with literal gt on line 2",
            source: ">    > a\n>      > **bold** literal\n\nend",
            expected: "a\n     > bold literal\n\nend"
        ),
    ]

    @Test("H06: Quote markers are measured from their container content column", arguments: indentedQuoteLiteralCases)
    func indentedQuoteLiteralDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: The first line of a quote hides its leading whitespace")
    func indentedQuoteFirstLineLeadingWhitespace() {
        let source = "   > indented quote\n   > line 2\n\nend"
        #expect(positionDisplay(source) == "indented quote\nline 2\n\nend")
    }

    // MARK: H06 — link labels, indented code and quoted lists

    static let linkLabelEndCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "R3 F1 link label ends after multi-line code in quote",
            source: "> [`a\n> hello world`](https://x.test)\n\nend",
            expected: "a\nhello world\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F1 link label ends after multi-line code in nested quote",
            source: "> > > [`a\n> > > hello world`](https://x.test)\n\nend",
            expected: "a\nhello world\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F1 link label ends after multi-line code in list",
            source: "-   [`a\n    hello world`](https://x.test)\n\nend",
            expected: "-   a\n    hello world\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F1 link label ends after multi-line HTML comment",
            source: "[a <!-- comment\nhello -->](https://x.test)\n\nend",
            expected: "a <!-- comment\nhello -->\n\nend"
        ),
    ]

    static let indentedAndFencedCodeCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "R3 F2 indented fence opening ending in backslash",
            source: "    ```hello world\\\n    next\n\nend",
            expected: "    ```hello world\\\n    next\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F2 indented fence opening ending in backslash CRLF",
            source: "    ```hello world\\\r\n    next\r\n\r\nend",
            expected: "    ```hello world\\\r\n    next\r\n\r\nend"
        ),
        PositionDisplayCase(
            id: "R3 F2 indented tilde fence opening ending in backslash",
            source: "    ~~~hello world\\\n    next\n\nend",
            expected: "    ~~~hello world\\\n    next\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F2 indented fence opening in quote ending in backslash",
            source: ">     ```hello world\\\n>     next\n\nend",
            expected: "    ```hello world\\\n    next\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F2 indented fence opening in list ending in backslash",
            source: "- item\n\n      ```hello\\\n      world",
            expected: "- item\n\n      ```hello\\\n      world"
        ),
        PositionDisplayCase(
            id: "R3 F2 indented fence opening containing NUL",
            source: "    ```hello\0world\n    next\n\nend",
            expected: "    ```hello\0world\n    next\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F2 indented fence opening and closing line ending in backslash",
            source: "    ```hello\\\n    ```\n\nend",
            expected: "    ```hello\\\n    ```\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F2 fenced block first code line starts with backtick fence",
            source: "```\n```swift\nlet x = 1\n```\n\nend",
            expected: "\n```swift\nlet x = 1\n\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F2 fenced block first code line starts with tilde fence",
            source: "~~~\n~~~info\n~~~\n\nend",
            expected: "\n~~~info\n\n\nend"
        ),
    ]

    static let quotedListIndentCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "R3 F5 quoted list with literal greater-than",
            source: "   > - > a\n>       > **bold** literal\n\nend",
            expected: "- a\n      > bold literal\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F5 quoted list with valid nested greater-than",
            source: "> - > a\n   >    > **bold** valid\n\nend",
            expected: "- a\nbold valid\n\nend"
        ),
    ]

    static let indentedQuoteListCases: [PositionDisplayCase] = [
        PositionDisplayCase(
            id: "R3 F6 indented list item with quote on line 1",
            source: "  - > a\n    > b\n\nend",
            expected: "- a\nb\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F6 nested indented list item with quote on line 1",
            source: "- a\n   - > b\n     > c\n\nend",
            expected: "- a\n  - b\nc\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F6 quoted indented list item with quote on line 1",
            source: ">   - > a\n>     > b\n\nend",
            expected: "  - a\nb\n\nend"
        ),
        PositionDisplayCase(
            id: "R3 F6 tab as optional space after quote",
            source: ">\t > nested\n>\t > line 2\n\nend",
            expected: "\tnested\n\tline 2\n\nend"
        ),
    ]

    @Test("H06: Link labels end at their own closing bracket after multi-line inlines", arguments: linkLabelEndCases)
    func linkLabelEndDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: Code blocks distinguish indented openings from fenced blocks with fence-like code", arguments: indentedAndFencedCodeCases)
    func indentedAndFencedCodeDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: Quoted list items use indentation relative to their container", arguments: quotedListIndentCases)
    func quotedListIndentDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    @Test("H06: List prefixes skip whitespace before the marker and keep tabs after quotes visible", arguments: indentedQuoteListCases)
    func indentedQuoteListDisplay(_ sample: PositionDisplayCase) {
        #expect(positionDisplay(sample.source) == sample.expected)
    }

    // MARK: H09 — quote markers past a list marker

    @Test("H09: Quote markers past a list marker parse in less than five seconds")
    func quoteDepthPastListMarkerIsLinear() {
        let source = "- " + String(repeating: "> ", count: 30_000) + "boom"
        let start = Date()
        _ = MarkdownAnalysis(source: source)
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed < 5)
    }

    // MARK: Property — fixed generated samples

    private static func generatedSamples() -> [String] {
        let containers = ["", "> ", "> > ", "- ", "-   ", "1. ", "- [ ] ", "- > "]
        let lineBreaks = ["\n", "\r\n", "\r", "  \n", "\\\n"]
        let baseIndents = ["", " ", "  ", "    ", "\t"]
        let indents = baseIndents.flatMap { [$0, "> " + $0] }
        let inlineElements = [
            "**粗体 A🙂**",
            "*em B*",
            "~~strike C~~",
            "`code D`",
            "[link E](https://x.test/e)",
            "![alt F](x.png)",
        ]
        var samples: [String] = []
        samples.reserveCapacity(containers.count * lineBreaks.count * indents.count)
        for (containerIndex, container) in containers.enumerated() {
            for (breakIndex, lineBreak) in lineBreaks.enumerated() {
                for (indentIndex, indent) in indents.enumerated() {
                    let inlineIndex = (containerIndex + breakIndex + indentIndex) % (inlineElements.count + 1)
                    let sample: String
                    if inlineIndex == inlineElements.count {
                        sample = container + "first **cross" + lineBreak + indent + "close** tail"
                    } else {
                        sample = container + "first " + lineBreak + indent + inlineElements[inlineIndex] + " tail"
                    }
                    samples.append(sample)
                }
            }
        }
        let crossings = [
            ("`cross", "close`"),
            ("[link", "label](https://cross.test)"),
            ("![alt", "label](x.png)"),
            ("<span", "class=\"x\">"),
        ]
        let suffix = "[a](b) hello world (foo) [c](https://x.test) **a** b **c**"
        for container in containers {
            for lineBreak in lineBreaks {
                for indent in indents {
                    for crossing in crossings {
                        samples.append(
                            container + "first " + crossing.0 + lineBreak + indent + crossing.1 + " " + suffix
                        )
                    }
                }
            }
        }
        return samples
    }

    private static func isDelimiterText(_ text: String) -> Bool {
        guard let first = text.first, first == "*" || first == "_" || first == "~" else { return false }
        return text.allSatisfy { $0 == first }
    }

    private static func isQuoteMarkerText(_ text: String) -> Bool {
        let characters = Array(text)
        var index = 0
        while index < characters.count, characters[index] == " " || characters[index] == "\t" { index += 1 }
        guard index < characters.count, characters[index] == ">" else { return false }
        index += 1
        if index == characters.count { return true }
        return index + 1 == characters.count && characters[index] == " "
    }

    private static func isHeadingMarkerText(_ text: String) -> Bool {
        let characters = Array(text)
        var index = 0
        while index < characters.count, characters[index] == "#" { index += 1 }
        guard (1...6).contains(index) else { return false }
        if index == characters.count { return true }
        return index + 1 == characters.count && (characters[index] == " " || characters[index] == "\t")
    }

    private static func isFenceMarkerText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
    }

    private static func isThematicBreakMarkerText(_ text: String) -> Bool {
        let characters = text.filter { $0 != " " && $0 != "\t" && $0 != "\r" && $0 != "\n" }
        guard let first = characters.first, first == "-" || first == "*" || first == "_" else { return false }
        return characters.count >= 3 && characters.allSatisfy { $0 == first }
    }

    private static func markerViolations(source: String, analysis: MarkdownAnalysis) -> [String] {
        let ns = source as NSString
        var violations: [String] = []
        let markers = analysis.spans.filter { $0.kind == .syntaxMarker }
        var validated = Set<Int>()
        func text(_ index: Int) -> String { ns.substring(with: markers[index].range) }

        for span in analysis.spans {
            switch span.kind {
            case .strong, .emphasis, .strikethrough:
                guard let opening = markers.indices.first(where: { markers[$0].range.location == span.range.location }),
                      let closing = markers.indices.first(where: { NSMaxRange(markers[$0].range) == NSMaxRange(span.range) && markers[$0].range.location >= span.range.location })
                else {
                    violations.append("missing delimiter markers for \(span.kind) \(span.range)")
                    continue
                }
                let openText = text(opening)
                let closeText = text(closing)
                if !isDelimiterText(openText) || !isDelimiterText(closeText) || openText != closeText {
                    violations.append("bad delimiter pair \(openText.debugDescription) \(closeText.debugDescription)")
                }
                validated.insert(opening)
                validated.insert(closing)
            case .inlineCode:
                guard let opening = markers.indices.first(where: { markers[$0].range.location == span.range.location }),
                      let closing = markers.indices.first(where: { NSMaxRange(markers[$0].range) == NSMaxRange(span.range) && markers[$0].range.location >= span.range.location })
                else {
                    violations.append("missing backtick markers for \(span.range)")
                    continue
                }
                let openText = text(opening)
                let closeText = text(closing)
                if !openText.allSatisfy({ $0 == "`" }) || !closeText.allSatisfy({ $0 == "`" }) || openText.count != closeText.count || openText.isEmpty {
                    violations.append("bad backtick pair \(openText.debugDescription) \(closeText.debugDescription)")
                }
                validated.insert(opening)
                validated.insert(closing)
            case .link:
                guard let opening = markers.indices.first(where: { markers[$0].range.location == span.range.location && markers[$0].range.length == 1 }),
                      let closing = markers.indices.first(where: { NSMaxRange(markers[$0].range) == NSMaxRange(span.range) && markers[$0].range.location >= span.range.location })
                else {
                    violations.append("missing link markers for \(span.range)")
                    continue
                }
                let openText = text(opening)
                let closeText = text(closing)
                if openText != "[", !closeText.hasPrefix("]"), !(closeText.hasSuffix(")") || closeText.hasSuffix("]")) {
                    violations.append("bad link markers \(openText.debugDescription) \(closeText.debugDescription)")
                }
                validated.insert(opening)
                validated.insert(closing)
            default:
                break
            }
        }

        for index in markers.indices where !validated.contains(index) {
            let value = text(index)
            if !isQuoteMarkerText(value) && !isHeadingMarkerText(value) && !isFenceMarkerText(value) && !isThematicBreakMarkerText(value) {
                violations.append("unexpected marker \(value.debugDescription)")
            }
        }
        for image in analysis.images {
            guard image.range.location >= 0, NSMaxRange(image.range) <= ns.length else {
                violations.append("image range past end \(image.range)")
                continue
            }
            let value = ns.substring(with: image.range)
            let starts = value.hasPrefix("![")
            let ends = value.hasSuffix(")") || value.hasSuffix("]")
            if !starts || !ends {
                violations.append("bad image range \(value.debugDescription)")
            }
        }
        return violations
    }

    private static func isProtected(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isAlphabetic { return true }
        if CharacterSet.decimalDigits.contains(scalar) { return true }
        let value = scalar.value
        if (0x3040...0x30FF).contains(value) || (0x3400...0x4DBF).contains(value) || (0x4E00...0x9FFF).contains(value)
            || (0xF900...0xFAFF).contains(value) || (0xAC00...0xD7AF).contains(value) || (0x20000...0x2FA1F).contains(value)
            || (0x1F000...0x1FAFF).contains(value) || (0x2600...0x27BF).contains(value)
        {
            return true
        }
        return scalar.properties.isEmojiPresentation
    }

    private static func removalViolations(source: String, analysis: MarkdownAnalysis) -> [String] {
        let ns = source as NSString
        let length = ns.length
        var removed = [Bool](repeating: false, count: length)
        let markers = analysis.spans.filter { $0.kind == .syntaxMarker }
        for marker in markers {
            let start = max(0, marker.range.location)
            let end = min(length, NSMaxRange(marker.range))
            if start < end { for index in start..<end { removed[index] = true } }
        }
        var allowed: [NSRange] = analysis.listItems.map(\.markerRange)
        for marker in markers {
            guard marker.range.location >= 0, NSMaxRange(marker.range) <= length else { continue }
            let value = ns.substring(with: marker.range)
            if value.hasPrefix("]") || value.hasPrefix("#") || isFenceMarkerText(value) {
                allowed.append(marker.range)
            }
        }
        func isAllowed(_ offset: Int) -> Bool {
            allowed.contains { offset >= $0.location && offset < NSMaxRange($0) }
        }
        var violations: [String] = []
        var offset = 0
        for scalar in source.unicodeScalars {
            let width = scalar.utf16.count
            let touchesRemoved = (0..<width).contains { offset + $0 < length && removed[offset + $0] }
            if touchesRemoved, isProtected(scalar), !isAllowed(offset) {
                violations.append("removed \(scalar) at \(offset)")
            }
            offset += width
        }
        return violations
    }

    static let strongCountExceptions: [(sample: String, reason: String)] = []

    @Test("H06: Generated samples hide only syntax and never remove protected characters")
    func generatedSampleProperty() {
        let samples = Self.generatedSamples()
        #expect(samples.count >= 150)
        for sample in samples {
            let analysis = MarkdownAnalysis(source: sample)
            let markerProblems = Self.markerViolations(source: sample, analysis: analysis)
            #expect(markerProblems.isEmpty, "sample \(sample.debugDescription): \(markerProblems)")
            let removalProblems = Self.removalViolations(source: sample, analysis: analysis)
            #expect(removalProblems.isEmpty, "sample \(sample.debugDescription): \(removalProblems)")
            let document = Document(parsing: parseableText(sample))
            var counter = StrongNodeCounter()
            counter.visit(document)
            let strongSpans = analysis.spans.filter { $0.kind == .strong }.count
            if !Self.strongCountExceptions.contains(where: { $0.sample == sample }) {
                #expect(
                    strongSpans == counter.count,
                    "sample \(sample.debugDescription): \(strongSpans) strong spans for \(counter.count) strong nodes"
                )
            }
            if sample.contains("hello world (foo)") {
                let display = MarkdownProjection(
                    analysis: analysis,
                    selection: NSRange(location: (sample as NSString).length, length: 0)
                ).string
                #expect(display.contains("hello world (foo)"), "sample \(sample.debugDescription): \(display.debugDescription)")
            }
        }
    }
}
