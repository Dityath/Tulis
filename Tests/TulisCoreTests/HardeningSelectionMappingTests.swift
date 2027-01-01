import Foundation
import Testing
@testable import TulisCore

private let outside = "\n\nZZZ123"

private func mappedProjection(_ source: String) -> MarkdownProjection {
    let full = source + outside
    return MarkdownProjection(
        analysis: MarkdownAnalysis(source: full),
        selection: NSRange(location: (full as NSString).length, length: 0)
    )
}

private func sourceText(_ source: String, _ range: NSRange) -> String {
    (source as NSString).substring(with: range)
}

struct SelectionMappingCase: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    let displayed: String
    let expected: String
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

struct OffsetSelectionCase: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    let location: Int
    let length: Int
    let expected: String
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

struct DisplayMappingCase: Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    let expected: String
    var testDescription: String { "\(id) \(source.debugDescription)" }
}

@Suite("Hardening H04: selection mapping beside hidden syntax")
struct HardeningSelectionMappingTests {
    static let examples: [SelectionMappingCase] = [
        SelectionMappingCase(id: "bold word", source: "**bold** text", displayed: "bold", expected: "**bold**"),
        SelectionMappingCase(id: "text after bold", source: "**bold** text", displayed: " text", expected: " text"),
        SelectionMappingCase(id: "bold prefix", source: "**bold** text", displayed: "bo", expected: "bo"),
        SelectionMappingCase(id: "bold and following text", source: "**bold** text", displayed: "bold text", expected: "**bold** text"),
        SelectionMappingCase(id: "bold marker strictly inside", source: "a **bold** b", displayed: "a bo", expected: "a **bo"),
        SelectionMappingCase(id: "triple delimiters", source: "***x*** y", displayed: "x", expected: "***x***"),
        SelectionMappingCase(id: "nested strong and emphasis", source: "**a *b***", displayed: "b", expected: "*b*"),
        SelectionMappingCase(id: "whole link label", source: "[label](https://x.test) z", displayed: "label", expected: "[label](https://x.test)"),
        SelectionMappingCase(id: "heading text", source: "Intro\n\n## Heading", displayed: "Heading", expected: "## Heading"),
        SelectionMappingCase(id: "heading prefix", source: "Intro\n\n## Heading", displayed: "Head", expected: "Head"),
        SelectionMappingCase(id: "quote line with break", source: "> one\n> two", displayed: "one\n", expected: "> one\n"),
    ]

    static let additional: [SelectionMappingCase] = [
        // Strong, emphasis, strike and inline code edges
        SelectionMappingCase(id: "partial bold", source: "**bold** text", displayed: "old", expected: "old"),
        SelectionMappingCase(id: "bold plus following space", source: "**bold** text", displayed: "bold ", expected: "**bold** "),
        SelectionMappingCase(id: "bold suffix after word", source: "**bold** text", displayed: "ld", expected: "ld"),
        SelectionMappingCase(id: "emphasis word", source: "*italic* more", displayed: "italic", expected: "*italic*"),
        SelectionMappingCase(id: "text after emphasis", source: "*italic* more", displayed: " more", expected: " more"),
        SelectionMappingCase(id: "emphasis prefix", source: "*italic* more", displayed: "ita", expected: "ita"),
        SelectionMappingCase(id: "strike word", source: "~~gone~~ x", displayed: "gone", expected: "~~gone~~"),
        SelectionMappingCase(id: "text after strike", source: "~~gone~~ x", displayed: " x", expected: " x"),
        SelectionMappingCase(id: "strike prefix", source: "~~gone~~ x", displayed: "go", expected: "go"),
        SelectionMappingCase(id: "inline code word", source: "`code` tail", displayed: "code", expected: "`code`"),
        SelectionMappingCase(id: "text after inline code", source: "`code` tail", displayed: " tail", expected: " tail"),
        SelectionMappingCase(id: "inline code prefix", source: "`code` tail", displayed: "co", expected: "co"),
        SelectionMappingCase(id: "underscore strong", source: "__bold__ tail", displayed: "bold", expected: "__bold__"),
        SelectionMappingCase(id: "underscore emphasis", source: "_em_ tail", displayed: "em", expected: "_em_"),
        SelectionMappingCase(id: "single tilde strike", source: "~gone~ x", displayed: "gone", expected: "~gone~"),

        // Links
        SelectionMappingCase(id: "link word before suffix", source: "[site](https://a.test) tail", displayed: "site", expected: "[site](https://a.test)"),
        SelectionMappingCase(id: "text after link", source: "[site](https://a.test) tail", displayed: " tail", expected: " tail"),
        SelectionMappingCase(id: "link prefix", source: "[site](https://a.test) tail", displayed: "si", expected: "si"),
        SelectionMappingCase(id: "link label and following space", source: "[site](https://a.test) tail", displayed: "site ", expected: "[site](https://a.test) "),
        SelectionMappingCase(id: "link containing bold", source: "[**bold**](https://x.test) z", displayed: "bold", expected: "[**bold**](https://x.test)"),
        SelectionMappingCase(id: "partial bold inside link", source: "[**bold**](https://x.test) z", displayed: "old", expected: "old"),

        // Multiple spans and partial interior syntax
        SelectionMappingCase(id: "two inline constructs whole", source: "**bold** and *italic*", displayed: "bold and italic", expected: "**bold** and *italic*"),
        SelectionMappingCase(id: "two inline constructs partial second", source: "**bold** and *italic*", displayed: "bold and ita", expected: "**bold** and *ita"),
        SelectionMappingCase(id: "bold with leading plain text", source: "a **bold** b", displayed: "a bold", expected: "a **bold**"),
        SelectionMappingCase(id: "bold with leading plain and space", source: "a **bold** b", displayed: "a bold ", expected: "a **bold** "),
        SelectionMappingCase(id: "bold with trailing plain text", source: "a **bold** b", displayed: "bold b", expected: "**bold** b"),
        SelectionMappingCase(id: "two strong words", source: "**a** **b**", displayed: "a b", expected: "**a** **b**"),
        SelectionMappingCase(id: "first strong and space", source: "**a** **b**", displayed: "a ", expected: "**a** "),
        SelectionMappingCase(id: "space and second strong", source: "**a** **b**", displayed: " b", expected: " **b**"),
        SelectionMappingCase(id: "emphasis in sentence", source: "a *b* c", displayed: "b", expected: "*b*"),
        SelectionMappingCase(id: "emphasis with leading text", source: "a *b* c", displayed: "a b", expected: "a *b*"),
        SelectionMappingCase(id: "strike containing strong", source: "~~**bold**~~ tail", displayed: "bold", expected: "~~**bold**~~"),

        // Headings
        SelectionMappingCase(id: "heading line and body", source: "## Heading\n\nbody", displayed: "Heading\n\nbody", expected: "## Heading\n\nbody"),
        SelectionMappingCase(id: "body after heading", source: "## Heading\n\nbody", displayed: "body", expected: "body"),
        SelectionMappingCase(id: "heading partial with body", source: "Intro\n\n## Heading", displayed: "Intro\n\nHead", expected: "Intro\n\n## Head"),
        SelectionMappingCase(id: "two headings", source: "# A\n# B\n\nbody", displayed: "A\nB", expected: "# A\n# B"),
        SelectionMappingCase(id: "CJK heading", source: "标题\n\n## 見出し", displayed: "見出し", expected: "## 見出し"),
        SelectionMappingCase(id: "CJK quote", source: "> 引用\n> 続き", displayed: "引用", expected: "> 引用"),

        // Quotes
        SelectionMappingCase(id: "second quote line", source: "> one\n> two", displayed: "two", expected: "> two"),
        SelectionMappingCase(id: "nested quote first line", source: "> > nested\n> > next", displayed: "nested", expected: "> > nested"),
        SelectionMappingCase(id: "nested quote second line", source: "> > next\n> > last", displayed: "last", expected: "> > last"),
        SelectionMappingCase(id: "quote inside list", source: "- > quote", displayed: "quote", expected: "> quote"),
        SelectionMappingCase(id: "nested quote inside list line", source: "- > > nested in list\n  > > line 2", displayed: "nested in list", expected: "> > nested in list"),
        SelectionMappingCase(id: "quote line containing list", source: "> - one\n> - two", displayed: "- one", expected: "> - one"),

        // Tasks and attachments
        SelectionMappingCase(id: "task checkbox attachment", source: "- [ ] task", displayed: "\u{FFFC}", expected: "[ ]"),
        SelectionMappingCase(id: "task line whole", source: "- [ ] task", displayed: "- \u{FFFC} task", expected: "- [ ] task"),
        SelectionMappingCase(id: "task text", source: "- [ ] task", displayed: "task", expected: "task"),
        SelectionMappingCase(id: "checked task attachment and text", source: "- [x] done", displayed: "\u{FFFC} done", expected: "[x] done"),
        SelectionMappingCase(id: "image attachment only", source: "before ![cat](cat.png) after", displayed: "\u{FFFC}", expected: "![cat](cat.png)"),
        SelectionMappingCase(id: "image attachment with following text", source: "before ![cat](cat.png) after", displayed: "\u{FFFC} after", expected: "![cat](cat.png) after"),
        SelectionMappingCase(id: "image attachment with leading text", source: "before ![cat](cat.png) after", displayed: "before \u{FFFC}", expected: "before ![cat](cat.png)"),
        SelectionMappingCase(id: "bold ending at image attachment", source: "**bold** ![cat](cat.png) after", displayed: "bold \u{FFFC}", expected: "**bold** ![cat](cat.png)"),

        // Unicode and line endings
        SelectionMappingCase(id: "CJK bold word", source: "🙂 **加粗** 文本", displayed: "加粗", expected: "**加粗**"),
        SelectionMappingCase(id: "CJK plain after bold", source: "🙂 **加粗** 文本", displayed: "文本", expected: "文本"),
        SelectionMappingCase(id: "emoji and CJK bold", source: "🙂 **加粗** 文本", displayed: "🙂 加粗", expected: "🙂 **加粗**"),
        SelectionMappingCase(id: "emoji bold word", source: "**🙂** tail", displayed: "🙂", expected: "**🙂**"),
        SelectionMappingCase(id: "emoji text after bold", source: "**🙂** tail", displayed: " tail", expected: " tail"),
        SelectionMappingCase(id: "combining mark bold", source: "**e\u{301}** tail", displayed: "e\u{301}", expected: "**e\u{301}**"),
        SelectionMappingCase(id: "CRLF bold word", source: "a\r\n**bold** tail", displayed: "bold", expected: "**bold**"),
        SelectionMappingCase(id: "CRLF text after bold", source: "a\r\n**bold** tail", displayed: " tail", expected: " tail"),
        SelectionMappingCase(id: "CRLF line and bold", source: "a\r\n**bold** tail", displayed: "a\r\nbold", expected: "a\r\n**bold**"),
        SelectionMappingCase(id: "CRLF heading", source: "Intro\r\n\r\n## Heading", displayed: "Heading", expected: "## Heading"),
        SelectionMappingCase(id: "CRLF quote", source: "> one\r\n> two", displayed: "one", expected: "> one"),

        // Several paragraphs
        SelectionMappingCase(id: "two bold paragraphs whole", source: "**one**\n\n**two**", displayed: "one\n\ntwo", expected: "**one**\n\n**two**"),
        SelectionMappingCase(id: "two bold paragraphs partial", source: "**one**\n\n**two**", displayed: "one\n\ntw", expected: "**one**\n\n**tw"),
        SelectionMappingCase(id: "plain paragraph then bold", source: "Intro\n\n**Bold** tail", displayed: "Intro\n\nBold", expected: "Intro\n\n**Bold**"),
    ]

    static let offsetCases: [OffsetSelectionCase] = [
        OffsetSelectionCase(id: "LF line break above heading", source: "Intro\n\n## Heading", location: 6, length: 1, expected: "\n"),
        OffsetSelectionCase(id: "CRLF line break above heading", source: "Intro\r\n\r\n## Heading", location: 7, length: 2, expected: "\r\n"),
        OffsetSelectionCase(id: "quote line and newline then next line", source: "> one\n> two", location: 0, length: 4, expected: "> one\n"),
    ]

    @Test("H04: selected text includes hidden syntax only with its whole construct", arguments: examples + additional)
    func selectionMapping(_ sample: SelectionMappingCase) throws {
        let source = sample.source + outside
        let projection = mappedProjection(sample.source)
        let displayed = (projection.string as NSString).range(of: sample.displayed)
        try #require(displayed.location != NSNotFound, "\(sample.displayed.debugDescription) is not displayed in \(projection.string.debugDescription)")
        let mapped = try #require(projection.sourceRange(forSelection: displayed))
        #expect(sourceText(source, mapped) == sample.expected, "displayed range \(displayed) in \(projection.string.debugDescription)")
    }

    @Test("H04: line break selections next to heading and quote markers", arguments: offsetCases)
    func offsetSelectionMapping(_ sample: OffsetSelectionCase) throws {
        let source = sample.source + outside
        let projection = mappedProjection(sample.source)
        let selected = NSRange(location: sample.location, length: sample.length)
        let mapped = try #require(projection.sourceRange(forSelection: selected))
        #expect(sourceText(source, mapped) == sample.expected)
    }

    @Test("H04: a whole document selection maps to the whole source")
    func wholeDocumentSelection() throws {
        let sources = [
            "# Heading\n\n**bold** and *italic*\n\n- [ ] task\n\nplain",
            "Intro\n\n> quote\n> line\n\n**bold**\n\nend",
            "a\r\n\r\n## Heading\r\n\r\nend",
            "🙂 **加粗** 文本\n\nend",
            "![cat](cat.png)\n\n**bold**\n\nend",
        ]
        for source in sources {
            let projection = MarkdownProjection(
                analysis: MarkdownAnalysis(source: source),
                selection: NSRange(location: (source as NSString).length, length: 0)
            )
            let displayLength = (projection.string as NSString).length
            let mapped = try #require(projection.sourceRange(forSelection: NSRange(location: 0, length: displayLength)))
            #expect(mapped == NSRange(location: 0, length: (source as NSString).length), "\(source.debugDescription)")
        }
    }

    static let propertySources = [
        "**bold** text",
        "a **bold** b",
        "***x*** y",
        "**a *b***",
        "[label](https://x.test) z",
        "Intro\n\n## Heading",
        "> one\n> two",
        "> > nested\n> > next",
        "🙂 **加粗** 文本",
        "a\r\n\r\n**bold** tail\r\n",
        "- [ ] task\n- **bold**",
        "before ![cat](cat.png) after",
        "**a***",
        "***a** b*",
        "**a***b*",
        "*a***b**",
        "*a **b***",
        "***a* b**",
        "~~**b**~~",
        "_**a**_",
        "**日本***x*",
        "**日本語***한국어*",
        "***x***",
        "- ***x***",
        "> ***x***",
        "## ***x***",
    ]

    static let correctedSelectionCases: [SelectionMappingCase] = [
        SelectionMappingCase(id: "finding1 adjacent strong emphasis b", source: "**a***b*", displayed: "b", expected: "*b*"),
        SelectionMappingCase(id: "finding1 adjacent strong emphasis a", source: "**a***b*", displayed: "a", expected: "**a**"),
        SelectionMappingCase(id: "finding1 adjacent emphasis strong b", source: "*a***b**", displayed: "b", expected: "**b**"),
        SelectionMappingCase(id: "finding1 adjacent emphasis strong a", source: "*a***b**", displayed: "a", expected: "*a*"),
        SelectionMappingCase(id: "finding1 CJK adjacent delimiters b", source: "**日本語***한국어*", displayed: "한국어", expected: "*한국어*"),
        SelectionMappingCase(id: "finding1 CJK adjacent delimiters a", source: "**日本語***한국어*", displayed: "日本語", expected: "**日本語**"),
        SelectionMappingCase(id: "finding2 trailing literal star", source: "**a***", displayed: "*", expected: "*"),
        SelectionMappingCase(id: "finding2 trailing literal star keeps closing marker", source: "**a***", displayed: "a", expected: "**a**"),
        SelectionMappingCase(id: "finding2 triple strong in emphasis a", source: "***a** b*", displayed: "a", expected: "**a**"),
        SelectionMappingCase(id: "finding2 triple strong in emphasis a space", source: "***a** b*", displayed: "a ", expected: "**a** "),
        SelectionMappingCase(id: "finding2 emphasis containing strong b", source: "*a **b***", displayed: "b", expected: "**b**"),
        SelectionMappingCase(id: "finding2 emphasis containing strong space b", source: "*a **b***", displayed: " b", expected: " **b**"),
        SelectionMappingCase(id: "finding2 quote with triple delimiters", source: "> ***a***", displayed: "a", expected: "> ***a***"),
        SelectionMappingCase(id: "strong in emphasis a", source: "***a* b**", displayed: "a", expected: "*a*"),
        SelectionMappingCase(id: "strike containing strong b", source: "~~**b**~~", displayed: "b", expected: "~~**b**~~"),
        SelectionMappingCase(id: "emphasis containing strong a", source: "_**a**_", displayed: "a", expected: "_**a**_"),
        SelectionMappingCase(id: "CJK strong then emphasis text", source: "**日本***x*", displayed: "日本", expected: "**日本**"),
        SelectionMappingCase(id: "CJK strong then emphasis x", source: "**日本***x*", displayed: "x", expected: "*x*"),
        SelectionMappingCase(id: "triple delimiters in list item", source: "- ***x***", displayed: "x", expected: "***x***"),
        SelectionMappingCase(id: "triple delimiters in quote", source: "> ***x***", displayed: "x", expected: "> ***x***"),
        SelectionMappingCase(id: "triple delimiters in heading", source: "## ***x***", displayed: "x", expected: "## ***x***"),
    ]

    static let displayedCases: [DisplayMappingCase] = [
        DisplayMappingCase(id: "table triple", source: "***x*** y", expected: "x y"),
        DisplayMappingCase(id: "table strong with emphasis", source: "**a *b***", expected: "a b"),
        DisplayMappingCase(id: "table overlapping triple opening", source: "***a** b*", expected: "a b"),
        DisplayMappingCase(id: "table literal trailing star", source: "**a***", expected: "a*"),
        DisplayMappingCase(id: "table emphasis containing strong", source: "*a **b***", expected: "a b"),
        DisplayMappingCase(id: "table adjacent emphasis strong", source: "*a***b**", expected: "ab"),
        DisplayMappingCase(id: "table strong containing emphasis", source: "***a* b**", expected: "a b"),
        DisplayMappingCase(id: "table strike containing strong", source: "~~**b**~~", expected: "b"),
        DisplayMappingCase(id: "table underscore emphasis strong", source: "_**a**_", expected: "a"),
        DisplayMappingCase(id: "table CJK strong emphasis", source: "**日本***x*", expected: "日本x"),
        DisplayMappingCase(id: "table adjacent strong emphasis", source: "**a***b*", expected: "ab"),
        DisplayMappingCase(id: "table CJK adjacent strong emphasis", source: "**日本語***한국어*", expected: "日本語한국어"),
        DisplayMappingCase(id: "triple in list item", source: "- ***x***", expected: "- x"),
        DisplayMappingCase(id: "triple in quote", source: "> ***x***", expected: "x"),
        DisplayMappingCase(id: "triple in heading", source: "## ***x***", expected: "x"),
    ]

    static let markerSources = [
        "***x*** y",
        "**a *b***",
        "***a** b*",
        "**a***b*",
        "**a***",
        "****a****",
        "*a **b***",
        "*a***b**",
        "***a* b**",
        "~~**b**~~",
        "_**a**_",
        "**日本***x*",
        "**日本語***한국어*",
        "- ***x***",
        "> ***x***",
        "## ***x***",
    ]

    @Test("H04: corrected markers for touching delimiter runs never overlap")
    func correctedMarkersDoNotOverlap() {
        for source in Self.markerSources {
            let markers = MarkdownAnalysis(source: source).spans
                .filter { $0.kind == .syntaxMarker }
                .map(\.range)
                .sorted { $0.location < $1.location }
            for index in 1..<markers.count {
                #expect(markers[index].location >= NSMaxRange(markers[index - 1]),
                        "overlap \(markers[index - 1]) and \(markers[index]) in \(source.debugDescription)")
            }
        }
    }

    @Test("H04: touching delimiter spans display only their content", arguments: displayedCases)
    func correctedMarkerDisplay(_ sample: DisplayMappingCase) throws {
        let projection = mappedProjection(sample.source)
        #expect(projection.string == sample.expected + outside, "\(sample.source.debugDescription)")
    }

    @Test("H04: corrected marker selections include only whole constructs", arguments: correctedSelectionCases)
    func correctedSelectionMapping(_ sample: SelectionMappingCase) throws {
        let source = sample.source + outside
        let projection = mappedProjection(sample.source)
        let displayed = (projection.string as NSString).range(of: sample.displayed)
        try #require(displayed.location != NSNotFound, "\(sample.displayed.debugDescription) is not displayed in \(projection.string.debugDescription)")
        let mapped = try #require(projection.sourceRange(forSelection: displayed))
        #expect(sourceText(source, mapped) == sample.expected, "displayed range \(displayed) in \(projection.string.debugDescription)")
    }

    @Test("H04: selection mapping on a large document stays fast")
    func selectionMappingCost() throws {
        let paragraphs = (0..<3000).map { "item \($0) **bold \($0)** *italic \($0)* `code \($0)`" }
        let source = paragraphs.joined(separator: "\n\n") + "\n\nelsewhere"
        let analysis = MarkdownAnalysis(source: source)
        let projection = MarkdownProjection(
            analysis: analysis,
            selection: NSRange(location: (source as NSString).length, length: 0)
        )
        let displayLength = (projection.string as NSString).length
        let selection = NSRange(location: displayLength / 2, length: 12)
        let start = Date()
        var mappedLength = 0
        for _ in 0..<1000 {
            mappedLength += projection.sourceRange(forSelection: selection)?.length ?? 0
        }
        let elapsed = Date().timeIntervalSince(start)
        #expect(mappedLength > 0)
        #expect(elapsed < 1, "1000 short selections took \(elapsed)s")
    }

    @Test("H04: every display selection is valid, uncut and monotone", arguments: propertySources)
    func selectionMappingProperties(source: String) throws {
        let full = source + outside
        let sourceLength = (full as NSString).length
        let projection = mappedProjection(source)
        let displayLength = (projection.string as NSString).length
        let hiddenMarkers = projection.segments.filter { $0.kind == .hidden && $0.sourceRange.length > 0 }.map(\.sourceRange)
        let attachments = projection.segments.compactMap { segment -> NSRange? in
            if case .attachment = segment.kind { return segment.sourceRange }
            return nil
        }
        var mappedRanges: [Int: NSRange] = [:]
        func key(_ location: Int, _ end: Int) -> Int { location * (displayLength + 1) + end }
        for location in 0..<displayLength {
            for end in (location + 1)...displayLength {
                let selected = NSRange(location: location, length: end - location)
                let mapped = try #require(projection.sourceRange(forSelection: selected), "\(selected) in \(source.debugDescription)")
                #expect(mapped.location >= 0 && mapped.length > 0 && mapped.location <= sourceLength && NSMaxRange(mapped) <= sourceLength)
                for protected in hiddenMarkers + attachments {
                    let intersection = NSIntersectionRange(mapped, protected)
                    if intersection.length > 0 {
                        #expect(mapped.location <= protected.location && NSMaxRange(mapped) >= NSMaxRange(protected),
                                "cut \(protected) with \(mapped) from \(selected)")
                    }
                }
                mappedRanges[key(location, end)] = mapped
            }
        }
        for location in 0..<displayLength {
            for end in (location + 1)...displayLength {
                let mapped = try #require(mappedRanges[key(location, end)])
                let selected = NSRange(location: location, length: end - location)
                if location > 0, let larger = mappedRanges[key(location - 1, end)] {
                    #expect(larger.location <= mapped.location && NSMaxRange(mapped) <= NSMaxRange(larger),
                            "shrunk left from \(selected)")
                }
                if end < displayLength, let larger = mappedRanges[key(location, end + 1)] {
                    #expect(larger.location <= mapped.location && NSMaxRange(mapped) <= NSMaxRange(larger),
                            "shrunk right from \(selected)")
                }
            }
        }
    }

    @Test("H04: bold text with code or HTML over two lines hides its markers", arguments: [
        ("> **`a\n> hello world`** tail", "a\nhello world tail"),
        ("> **a `b\n> hello`** tail", "a b\nhello tail"),
        ("- **`a\n  hello`** tail", "- a\n  hello tail"),
        ("> **a <b\n> title=\"x\">** tail", "a <b\ntitle=\"x\"> tail"),
    ])
    func boldOverTwoLines(source: String, shown: String) {
        let text = source + "\n\nend"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: text), selection: NSRange(location: text.utf16.count, length: 0))
        #expect(projection.string == shown + "\n\nend")
    }

    @Test("H04: a title between rows of asterisks is parsed quickly")
    func asteriskBanner() {
        let stars = String(repeating: "*", count: 60)
        let start = ContinuousClock.now
        _ = MarkdownAnalysis(source: "\(stars)Title\(stars)\n")
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    nonisolated static let contentBasedSamples: [(source: String, shown: String, selected: String, mapped: String)] = [
        ("> *a <b\n> title=\"*\">*", "a <b\ntitle=\"*\">", "a <b\ntitle=\"*\">", "> *a <b\n> title=\"*\">*"),
        ("> > **a <b\n> > title=\"**x\">**", "a <b\ntitle=\"**x\">", "a <b\ntitle=\"**x\">", "> > **a <b\n> > title=\"**x\">**"),
        ("> > **a <!--\n> > **-->**", "a <!--\n**-->", "a <!--\n**-->", "> > **a <!--\n> > **-->**"),
        ("> ***a <b\n> title=\"x\">***", "a <b\ntitle=\"x\">", "a <b\ntitle=\"x\">", "> ***a <b\n> title=\"x\">***"),
        ("***a <b\ntitle=\"x\">***", "a <b\ntitle=\"x\">", "a <b\ntitle=\"x\">", "***a <b\ntitle=\"x\">***"),
        ("> *a **<b\n> title=\"x\">***", "a <b\ntitle=\"x\">", "a <b\ntitle=\"x\">", "> *a **<b\n> title=\"x\">***"),
        (stars(42) + "a" + stars(42) + "*b*", "ab", "b", "*b*"),
        (stars(42) + "a" + stars(42) + "*b*", "ab", "a", stars(42) + "a" + stars(42)),
        (stars(44) + "a" + stars(44), "a", "a", stars(44) + "a" + stars(44)),
        ("x " + stars(43) + "a" + stars(43) + " y", "x a y", "a", stars(43) + "a" + stars(43)),
    ]

    private nonisolated static func stars(_ count: Int) -> String { String(repeating: "*", count: count) }

    @Test("H04: markers are found from the content for HTML over two lines and for deep nesting", arguments: contentBasedSamples)
    func markersComeFromContent(source: String, shown: String, selected: String, mapped: String) throws {
        let text = source + "\n\nend"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: text), selection: NSRange(location: text.utf16.count, length: 0))
        #expect(projection.string == shown + "\n\nend")
        let range = (projection.string as NSString).range(of: selected)
        try #require(range.location != NSNotFound)
        let result = try #require(projection.sourceRange(forSelection: range))
        #expect((text as NSString).substring(with: result) == mapped)
    }

    @Test("H04: HTML whose last line starts with > leaves the markers visible instead of guessing")
    func ambiguousHTMLStaysVisible() {
        let text = "> **a <b\n> >**\n\nend"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: text), selection: NSRange(location: text.utf16.count, length: 0))
        #expect(projection.string.hasPrefix("**a <b\n"))
    }
}
