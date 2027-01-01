import Foundation
import Testing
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

private func markerTexts(_ source: String) -> [String] {
    let analysis = MarkdownAnalysis(source: source)
    return analysis.spans.filter { $0.kind == .syntaxMarker }.map { positionText(source, $0.range) }
}

@Suite("Hardening: source positions")
struct HardeningPositionTests {

    // MARK: H06 — findings 1-6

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

    // MARK: H09 — finding 7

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
        }
    }
}
