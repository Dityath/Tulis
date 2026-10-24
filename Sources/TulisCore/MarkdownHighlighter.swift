import Foundation
import Markdown

/// A styled region of Markdown source, in UTF-16 offsets (ready for NSTextStorage).
public struct MarkdownSpan: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(level: Int)
        case strong
        case emphasis
        case strikethrough
        case inlineCode
        case codeBlock
        case link
        case blockQuote
        /// Markdown punctuation (`#`, `**`, fences, …) that the editor de-emphasises.
        case syntaxMarker
    }

    public let kind: Kind
    public let range: NSRange

    public init(kind: Kind, range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

public enum MarkdownHighlighter {
    /// Parses `text` and returns spans ordered parent-before-child, so later spans refine earlier ones.
    public static func spans(in text: String) -> [MarkdownSpan] {
        let document = Document(parsing: text)
        return spans(in: document, locator: SourceLocator(text: text), source: text as NSString)
    }

    /// Collects spans from an already parsed document. Lets callers that also walk
    /// the tree for analysis share a single parse and source locator.
    static func spans(in document: Document, locator: SourceLocator, source: NSString) -> [MarkdownSpan] {
        var collector = SpanCollector(locator: locator, source: source)
        collector.visit(document)
        return collector.spans
    }
}

/// Converts swift-markdown's (line, UTF-8 column) locations into UTF-16 offsets.
struct SourceLocator {
    private let text: String
    private var lineStarts: [String.Index] = []
    private var lineStartOffsets: [Int] = []

    init(text: String) {
        self.text = text
        lineStarts.append(text.startIndex)
        lineStartOffsets.append(0)
        var utf16Offset = 0
        let scalars = text.unicodeScalars
        for index in scalars.indices {
            let scalar = scalars[index]
            utf16Offset += scalar.utf16.count
            if scalar == "\n" {
                lineStarts.append(scalars.index(after: index))
                lineStartOffsets.append(utf16Offset)
            }
        }
    }

    func offset(of location: SourceLocation) -> Int? {
        let line = location.line - 1
        guard lineStarts.indices.contains(line), location.column >= 1 else { return nil }
        let start = lineStarts[line]
        let index = text.utf8.index(start, offsetBy: location.column - 1, limitedBy: text.endIndex) ?? text.endIndex
        return lineStartOffsets[line] + text.utf16.distance(from: start, to: index)
    }

    func range(of sourceRange: SourceRange) -> NSRange? {
        guard let lower = offset(of: sourceRange.lowerBound),
              let upper = offset(of: sourceRange.upperBound) else { return nil }
        return NSRange(location: lower, length: max(0, upper - lower))
    }
}

private struct SpanCollector: MarkupWalker {
    let locator: SourceLocator
    let source: NSString
    var spans: [MarkdownSpan] = []

    mutating func visitHeading(_ heading: Heading) {
        if let range = add(.heading(level: heading.level), heading) {
            let hashes = leadingRun(of: "#", at: range.location, max: heading.level)
            // Setext headings have no leading hashes.
            if hashes == heading.level {
                let hasSpace = character(at: range.location + hashes) == " "
                marker(range.location, hashes + (hasSpace ? 1 : 0))
            }
        }
        descendInto(heading)
    }

    mutating func visitStrong(_ strong: Strong) {
        if let range = add(.strong, strong) {
            delimiters(range, width: 2)
        }
        descendInto(strong)
    }

    mutating func visitEmphasis(_ emphasis: Emphasis) {
        if let range = add(.emphasis, emphasis) {
            delimiters(range, width: 1)
        }
        descendInto(emphasis)
    }

    mutating func visitStrikethrough(_ strikethrough: Strikethrough) {
        if let range = add(.strikethrough, strikethrough) {
            delimiters(range, width: leadingRun(of: "~", at: range.location, max: 2))
        }
        descendInto(strikethrough)
    }

    mutating func visitInlineCode(_ inlineCode: InlineCode) {
        if let range = add(.inlineCode, inlineCode) {
            delimiters(range, width: leadingRun(of: "`", at: range.location, max: range.length / 2))
        }
    }

    mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
        guard let range = add(.codeBlock, codeBlock) else { return }
        guard let fence = character(at: range.location), fence == "`" || fence == "~" else { return }

        let openingLine = lineRangeWithoutNewline(at: range.location)
        marker(openingLine.location, openingLine.length)

        var lastIndex = NSMaxRange(range) - 1
        if character(at: lastIndex) == "\n" { lastIndex -= 1 }
        let closingLine = lineRangeWithoutNewline(at: max(range.location, lastIndex))
        let closingText = source.substring(with: closingLine).trimmingCharacters(in: .whitespaces)
        if closingLine.location != openingLine.location, closingText.hasPrefix(String(fence)) {
            marker(closingLine.location, closingLine.length)
        }
    }

    mutating func visitLink(_ link: Link) {
        if let range = add(.link, link), character(at: range.location) == "[" {
            marker(range.location, 1)
            if let lastChild = link.children.compactMap(\.range).last,
               let textEnd = locator.offset(of: lastChild.upperBound) {
                marker(textEnd, NSMaxRange(range) - textEnd)
            }
        }
        descendInto(link)
    }

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        if let range = add(.blockQuote, blockQuote) {
            var lineRanges: [NSRange] = []
            source.enumerateSubstrings(in: range, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
                lineRanges.append(lineRange)
            }
            for lineRange in lineRanges {
                var index = lineRange.location
                while character(at: index) == " " { index += 1 }
                guard character(at: index) == ">" else { continue }
                let hasSpace = character(at: index + 1) == " "
                marker(lineRange.location, index - lineRange.location + 1 + (hasSpace ? 1 : 0))
            }
        }
        descendInto(blockQuote)
    }

    mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) {
        add(.syntaxMarker, thematicBreak)
    }

    // MARK: - Helpers

    @discardableResult
    private mutating func add(_ kind: MarkdownSpan.Kind, _ markup: Markup) -> NSRange? {
        guard let sourceRange = markup.range, let range = locator.range(of: sourceRange) else { return nil }
        spans.append(MarkdownSpan(kind: kind, range: range))
        return range
    }

    private mutating func marker(_ location: Int, _ length: Int) {
        guard length > 0 else { return }
        spans.append(MarkdownSpan(kind: .syntaxMarker, range: NSRange(location: location, length: length)))
    }

    private mutating func delimiters(_ range: NSRange, width: Int) {
        guard width > 0, range.length >= width * 2 else { return }
        marker(range.location, width)
        marker(NSMaxRange(range) - width, width)
    }

    private func character(at index: Int) -> Character? {
        guard index >= 0, index < source.length else { return nil }
        return Character(source.substring(with: NSRange(location: index, length: 1)))
    }

    private func leadingRun(of character: Character, at location: Int, max: Int) -> Int {
        var count = 0
        while count < max, self.character(at: location + count) == character { count += 1 }
        return count
    }

    private func lineRangeWithoutNewline(at location: Int) -> NSRange {
        var line = source.lineRange(for: NSRange(location: location, length: 0))
        while line.length > 0, let last = character(at: NSMaxRange(line) - 1), last.isNewline {
            line.length -= 1
        }
        return line
    }
}
