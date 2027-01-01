import Foundation
import Markdown
import Dispatch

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
        withMarkdownDocument(source: text) { document, locator in
            spans(in: document, locator: locator, source: text as NSString)
        }
    }

    /// Collects spans from an already parsed document. Lets callers that also walk
    /// the tree for analysis share a single parse and source locator.
    static func spans(in document: Document, locator: SourceLocator, source: NSString) -> [MarkdownSpan] {
        var collector = SpanCollector(locator: locator, source: source)
        collector.visit(document)
        return collector.spans
    }
}

/// The parser reports inline columns on later lines of a block as if each line began at the block's first column.
private struct ContinuationCollector: MarkupWalker {
    var quoteDepth = 0
    var blocks: [(range: SourceRange, quoteDepth: Int)] = []

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        quoteDepth += 1
        descendInto(blockQuote)
        quoteDepth -= 1
    }

    mutating func add(_ markup: Markup) {
        guard let range = markup.range, range.upperBound.line > range.lowerBound.line else { return }
        blocks.append((range, quoteDepth))
    }

    mutating func visitParagraph(_ paragraph: Paragraph) { add(paragraph) }
    mutating func visitHeading(_ heading: Heading) { add(heading) }
}

/// Same UTF-16 length as the source, without the input the parser renumbers or overflows on.
func parseableText(_ source: String) -> String {
    let maxQuoteDepth = 100
    var units = Array(source.utf16)
    var changed = false
    var inPrefix = true
    var quoteDepth = 0
    for index in units.indices {
        switch units[index] {
        case 0x0A:
            inPrefix = true
            quoteDepth = 0
        case 0x0D:
            inPrefix = true
            quoteDepth = 0
            if index + 1 == units.count || units[index + 1] != 0x0A {
                units[index] = 0x0A
                changed = true
            }
        case 0x00:
            units[index] = 0xFFFD
            changed = true
            inPrefix = false
        case 0x3E where inPrefix:
            quoteDepth += 1
            if quoteDepth > maxQuoteDepth {
                units[index] = 0x78
                changed = true
            }
        case 0x20, 0x09:
            break
        default:
            inPrefix = false
        }
    }
    return changed ? String(decoding: units, as: UTF16.self) : source
}

private func needsLargeStack(_ source: String) -> Bool {
    var nestingCharacters = 0
    for byte in source.utf8 {
        switch byte {
        case 0x2A, 0x5F, 0x7E, 0x5B, 0x5D, 0x28, 0x29, 0x21, 0x3C, 0x3E, 0x2D, 0x2B, 0x23, 0x60, 0x7C, 0x5C:
            nestingCharacters += 1
            if nestingCharacters > 2000 { return true }
        default:
            break
        }
    }
    return false
}

private final class LargeStackResult<T>: @unchecked Sendable {
    var value: T?
}

private func runOnLargeStack<T: Sendable>(_ body: @escaping @Sendable () -> T) -> T {
    let result = LargeStackResult<T>()
    let semaphore = DispatchSemaphore(value: 0)
    let thread = Thread {
        result.value = body()
        // Signal only after the closure has released the parsed tree on this thread.
        semaphore.signal()
    }
    thread.stackSize = 512 * 1024 * 1024
    // The main thread waits for this one while the user types, and a semaphore does not pass its priority on.
    thread.qualityOfService = .userInteractive
    thread.start()
    semaphore.wait()
    return result.value!
}

func withMarkdownDocument<T: Sendable>(source: String, _ body: @escaping @Sendable (Document, SourceLocator) -> T) -> T {
    let work: @Sendable () -> T = {
        let parseText = parseableText(source)
        let document = Document(parsing: parseText)
        let locator = SourceLocator(text: parseText, document: document)
        return body(document, locator)
    }
    return needsLargeStack(source) ? runOnLargeStack(work) : work()
}

/// Converts swift-markdown's (line, UTF-8 column) locations into UTF-16 offsets.
struct SourceLocator {
    private let text: String
    private var lineStarts: [String.Index] = []
    private var lineStartOffsets: [Int] = []
    private var inlineShift: [Int: Int] = [:]

    init(text: String, document: Document) {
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
        var collector = ContinuationCollector()
        collector.visit(document)
        for block in collector.blocks {
            let blockColumn = block.range.lowerBound.column
            for line in (block.range.lowerBound.line + 1)..<(block.range.upperBound.line + 1) {
                guard lineStarts.indices.contains(line - 1) else { continue }
                inlineShift[line] = firstTextColumn(line: line, quoteDepth: block.quoteDepth) - blockColumn
            }
        }
    }

    private func firstTextColumn(line: Int, quoteDepth: Int) -> Int {
        let bytes = text.utf8
        var index = lineStarts[line - 1]
        var column = 1
        var quotes = quoteDepth
        while index < bytes.endIndex {
            let byte = bytes[index]
            if byte == 0x3E && quotes > 0 {
                quotes -= 1
            } else if byte != 0x20 && byte != 0x09 {
                break
            }
            index = bytes.index(after: index)
            column += 1
        }
        return column
    }

    func offset(of location: SourceLocation) -> Int? {
        let line = location.line - 1
        guard lineStarts.indices.contains(line), location.column >= 1 else { return nil }
        let start = lineStarts[line]
        let index = text.utf8.index(start, offsetBy: location.column - 1, limitedBy: text.endIndex) ?? text.endIndex
        return lineStartOffsets[line] + text.utf16.distance(from: start, to: index)
    }

    func inlineOffset(of location: SourceLocation) -> Int? {
        let column = max(1, location.column + (inlineShift[location.line] ?? 0))
        return offset(of: SourceLocation(line: location.line, column: column, source: nil))
    }

    func inlineRange(of sourceRange: SourceRange) -> NSRange? {
        guard let lower = inlineOffset(of: sourceRange.lowerBound),
              let upper = inlineOffset(of: sourceRange.upperBound) else { return nil }
        return NSRange(location: lower, length: max(0, upper - lower))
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
    var quoteDepth = 0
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
               let textEnd = locator.inlineOffset(of: lastChild.upperBound) {
                marker(textEnd, NSMaxRange(range) - textEnd)
            }
        }
        descendInto(link)
    }

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        if let range = add(.blockQuote, blockQuote), range.length > 0 {
            let end = NSMaxRange(range)
            var lineStart = source.lineRange(for: NSRange(location: range.location, length: 0)).location
            var firstLine = true
            while lineStart < end {
                let lineRange = source.lineRange(for: NSRange(location: lineStart, length: 0))
                hideQuoteMarker(onLine: lineStart, end: NSMaxRange(lineRange), blockRange: range, firstLine: firstLine)
                let next = NSMaxRange(lineRange)
                if next <= lineStart { break }
                lineStart = next
                firstLine = false
            }
        }
        quoteDepth += 1
        descendInto(blockQuote)
        quoteDepth -= 1
    }

    private mutating func hideQuoteMarker(onLine lineStart: Int, end: Int, blockRange: NSRange, firstLine: Bool) {
        guard let cursor = cursorAfterAncestors(from: lineStart, end: end) else { return }
        var start = cursor
        var markerOffset = cursor
        while markerOffset < end, isSpace(character(at: markerOffset)) { markerOffset += 1 }
        if markerOffset >= end || character(at: markerOffset) != ">" {
            guard firstLine, blockRange.location >= lineStart, blockRange.location < end,
                  character(at: blockRange.location) == ">" else { return }
            start = blockRange.location
            markerOffset = blockRange.location
        }
        let hasSpace = isSpace(character(at: markerOffset + 1))
        marker(start, markerOffset - start + 1 + (hasSpace ? 1 : 0))
    }

    private func cursorAfterAncestors(from lineStart: Int, end: Int) -> Int? {
        var cursor = lineStart
        for _ in 0..<quoteDepth {
            var next = cursor
            while next < end, isSpace(character(at: next)) { next += 1 }
            guard next < end, character(at: next) == ">" else { return nil }
            cursor = next + 1
            if cursor < end, isSpace(character(at: cursor)) { cursor += 1 }
        }
        return cursor
    }

    private func isSpace(_ character: Character?) -> Bool {
        character == " " || character == "\t"
    }

    mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) {
        add(.syntaxMarker, thematicBreak)
    }

    // MARK: - Helpers

    @discardableResult
    private mutating func add(_ kind: MarkdownSpan.Kind, _ markup: Markup) -> NSRange? {
        guard let sourceRange = markup.range,
              let range = markup is InlineMarkup ? locator.inlineRange(of: sourceRange) : locator.range(of: sourceRange)
        else { return nil }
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
