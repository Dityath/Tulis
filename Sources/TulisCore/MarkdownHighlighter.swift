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

private struct LineCalibration {
    let line: Int
    let reportedColumn: Int
    let quoteStarts: [SourceLocation]
}

/// Walks the inline nodes of paragraphs and headings so the locator learns each later line's shift from the parser itself.
private struct LineCalibrationCollector: MarkupWalker {
    var quoteStarts: [SourceLocation] = []
    var entries: [LineCalibration] = []

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        if let start = blockQuote.range?.lowerBound {
            quoteStarts.append(start)
            descendInto(blockQuote)
            quoteStarts.removeLast()
        } else {
            descendInto(blockQuote)
        }
    }

    mutating func visitParagraph(_ paragraph: Paragraph) {
        collectLines(in: paragraph)
    }

    mutating func visitHeading(_ heading: Heading) {
        collectLines(in: heading)
    }

    private mutating func collectLines(in block: Markup) {
        guard let range = block.range, range.upperBound.line > range.lowerBound.line else { return }
        let firstLine = range.lowerBound.line
        let quotes = quoteStarts
        var seenLines = Set<Int>()
        for child in block.children {
            collectInline(child, firstLine: firstLine, quotes: quotes, seenLines: &seenLines)
        }
    }

    private mutating func collectInline(
        _ node: Markup, firstLine: Int, quotes: [SourceLocation], seenLines: inout Set<Int>
    ) {
        if node is InlineMarkup, let range = node.range {
            let location = range.lowerBound
            if location.line > firstLine, !seenLines.contains(location.line) {
                seenLines.insert(location.line)
                entries.append(LineCalibration(line: location.line, reportedColumn: location.column, quoteStarts: quotes))
            }
        }
        for child in node.children {
            collectInline(child, firstLine: firstLine, quotes: quotes, seenLines: &seenLines)
        }
    }
}

/// Same UTF-16 length as the source, without the input the parser renumbers or overflows on.
func parseableText(_ source: String) -> String {
    let maxQuoteDepth = 100
    guard parseableTextNeedsChange(source, maxQuoteDepth: maxQuoteDepth) else { return source }
    var units = Array(source.utf16)
    var inPrefix = true
    var quoteDepth = 0
    var backslashRun = 0
    for index in units.indices {
        let unit = units[index]
        if unit == 0x0A || unit == 0x0D {
            if backslashRun % 2 == 1 {
                // A comma has no Markdown meaning here. A letter would change how `_` closes.
                units[index - 1] = 0x2C
            }
            backslashRun = 0
            inPrefix = true
            quoteDepth = 0
            if unit == 0x0D, index + 1 == units.count || units[index + 1] != 0x0A {
                units[index] = 0x0A
            }
            continue
        }
        if unit == 0x5C {
            backslashRun += 1
        } else {
            backslashRun = 0
        }
        switch unit {
        case 0x00:
            units[index] = 0xFFFD
            inPrefix = false
        case 0x3E where inPrefix:
            quoteDepth += 1
            if quoteDepth > maxQuoteDepth {
                units[index] = 0x78
            }
        case 0x20, 0x09, 0x2D, 0x2B, 0x2A, 0x2E, 0x29, 0x30...0x39:
            break
        default:
            inPrefix = false
        }
    }
    return String(decoding: units, as: UTF16.self)
}

private func parseableTextNeedsChange(_ source: String, maxQuoteDepth: Int) -> Bool {
    var inPrefix = true
    var quoteDepth = 0
    var backslashRun = 0
    var pendingCarriageReturn = false
    for unit in source.utf16 {
        if pendingCarriageReturn {
            if unit != 0x0A { return true }
            pendingCarriageReturn = false
        }
        if unit == 0x0A || unit == 0x0D {
            if backslashRun % 2 == 1 { return true }
            backslashRun = 0
            inPrefix = true
            quoteDepth = 0
            if unit == 0x0D { pendingCarriageReturn = true }
            continue
        }
        if unit == 0x5C {
            backslashRun += 1
        } else {
            backslashRun = 0
        }
        switch unit {
        case 0x00:
            return true
        case 0x3E where inPrefix:
            quoteDepth += 1
            if quoteDepth > maxQuoteDepth { return true }
        case 0x20, 0x09, 0x2D, 0x2B, 0x2A, 0x2E, 0x29, 0x30...0x39:
            break
        default:
            inPrefix = false
        }
    }
    return pendingCarriageReturn
}

private func needsLargeStack(_ source: String) -> Bool {
    var inlineMarkers = 0
    var lineHasContent = false
    var previousWasCR = false
    for byte in source.utf8 {
        if byte == 0x0A && previousWasCR {
            previousWasCR = false
            continue
        }
        previousWasCR = false
        switch byte {
        case 0x0A, 0x0D:
            if !lineHasContent { inlineMarkers = 0 }
            lineHasContent = false
            if byte == 0x0D { previousWasCR = true }
        case 0x20, 0x09:
            break
        case 0x5B, 0x2A, 0x5F, 0x7E:
            lineHasContent = true
            inlineMarkers += 1
            if inlineMarkers > 2000 { return true }
        default:
            lineHasContent = true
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
        var collector = LineCalibrationCollector()
        collector.visit(document)
        for entry in collector.entries {
            guard lineStarts.indices.contains(entry.line - 1) else { continue }
            let quoteColumns = entry.quoteStarts.compactMap { visualColumn(of: $0) }
            guard quoteColumns.count == entry.quoteStarts.count else { continue }
            inlineShift[entry.line] = firstTextColumn(line: entry.line, quoteColumns: quoteColumns) - entry.reportedColumn
        }
    }

    private func advanceVisualColumn(_ column: Int, byte: UInt8) -> Int {
        byte == 0x09 ? column + (4 - ((column - 1) % 4)) : column + 1
    }

    private func visualColumn(of location: SourceLocation) -> Int? {
        let line = location.line - 1
        guard lineStarts.indices.contains(line), location.column >= 1 else { return nil }
        let bytes = text.utf8
        let start = lineStarts[line]
        guard let end = bytes.index(start, offsetBy: location.column - 1, limitedBy: bytes.endIndex) else { return nil }
        var column = 1
        var index = start
        while index < end {
            column = advanceVisualColumn(column, byte: bytes[index])
            index = bytes.index(after: index)
        }
        return column
    }

    private func firstTextColumn(line: Int, quoteColumns: [Int]) -> Int {
        guard lineStarts.indices.contains(line - 1) else { return 1 }
        let bytes = text.utf8
        var index = lineStarts[line - 1]
        var byteColumn = 1
        var visualColumn = 1
        let end = bytes.endIndex
        for quoteColumn in quoteColumns {
            var scanIndex = index
            var scanByteColumn = byteColumn
            var scanVisualColumn = visualColumn
            while scanIndex < end {
                let byte = bytes[scanIndex]
                if byte == 0x20 || byte == 0x09 {
                    scanVisualColumn = advanceVisualColumn(scanVisualColumn, byte: byte)
                    scanByteColumn += 1
                    scanIndex = bytes.index(after: scanIndex)
                } else {
                    break
                }
            }
            guard scanIndex < end, bytes[scanIndex] == 0x3E, scanVisualColumn <= quoteColumn + 3 else {
                return scanByteColumn
            }
            index = bytes.index(after: scanIndex)
            byteColumn = scanByteColumn + 1
            visualColumn = scanVisualColumn + 1
        }
        while index < end {
            let byte = bytes[index]
            guard byte == 0x20 || byte == 0x09 else { break }
            visualColumn = advanceVisualColumn(visualColumn, byte: byte)
            byteColumn += 1
            index = bytes.index(after: index)
        }
        return byteColumn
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
    var quoteFirstColumns: [Int] = []
    var spans: [MarkdownSpan] = []

    mutating func visitHeading(_ heading: Heading) {
        if let sourceRange = heading.range, let range = locator.range(of: sourceRange) {
            spans.append(MarkdownSpan(kind: .heading(level: heading.level), range: range))
            let hashes = leadingRun(of: "#", at: range.location, max: heading.level)
            // Setext headings have no leading hashes.
            if hashes == heading.level {
                let hasSpace = character(at: range.location + hashes) == " "
                let markerRange = NSRange(location: range.location, length: hashes + (hasSpace ? 1 : 0))
                if isValidHeadingMarker(markerRange) {
                    appendMarker(markerRange.location, markerRange.length)
                }
            }
        }
        descendInto(heading)
    }

    mutating func visitStrong(_ strong: Strong) {
        if let sourceRange = strong.range, let range = locator.inlineRange(of: sourceRange), validDelimiterPair(range, width: 2) {
            spans.append(MarkdownSpan(kind: .strong, range: range))
            appendMarkerPair(range, width: 2)
        }
        descendInto(strong)
    }

    mutating func visitEmphasis(_ emphasis: Emphasis) {
        if let sourceRange = emphasis.range, let range = locator.inlineRange(of: sourceRange), validDelimiterPair(range, width: 1) {
            spans.append(MarkdownSpan(kind: .emphasis, range: range))
            appendMarkerPair(range, width: 1)
        }
        descendInto(emphasis)
    }

    mutating func visitStrikethrough(_ strikethrough: Strikethrough) {
        if let sourceRange = strikethrough.range, let range = locator.inlineRange(of: sourceRange) {
            let width = leadingRun(of: "~", at: range.location, max: 2)
            if validDelimiterPair(range, width: width) {
                spans.append(MarkdownSpan(kind: .strikethrough, range: range))
                appendMarkerPair(range, width: width)
            }
        }
        descendInto(strikethrough)
    }

    mutating func visitInlineCode(_ inlineCode: InlineCode) {
        if let sourceRange = inlineCode.range, let range = codeRange(for: sourceRange), let width = validBacktickPair(range) {
            spans.append(MarkdownSpan(kind: .inlineCode, range: range))
            appendMarkerPair(range, width: width)
        }
    }

    mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
        guard let sourceRange = codeBlock.range, let range = locator.range(of: sourceRange) else { return }
        spans.append(MarkdownSpan(kind: .codeBlock, range: range))

        let openingLine = lineRangeWithoutNewline(at: range.location)
        let openingFence = rawCharacter(at: range.location)
        guard openingFence == 0x60 || openingFence == 0x7E else { return }
        var fenceRun = 0
        while rawCharacter(at: range.location + fenceRun) == openingFence { fenceRun += 1 }
        guard fenceRun >= 3 else { return }

        let lineStart = source.lineRange(for: NSRange(location: range.location, length: 0)).location
        var whitespaceStart = range.location
        while whitespaceStart > lineStart {
            let unit = rawCharacter(at: whitespaceStart - 1)
            guard unit == 0x20 || unit == 0x09 else { break }
            whitespaceStart -= 1
        }
        let indent = visualColumn(at: range.location) - visualColumn(at: whitespaceStart)
        let maxIndent = whitespaceStart == lineStart ? 3 : 4
        guard indent <= maxIndent else { return }
        appendMarker(openingLine.location, openingLine.length)

        var lastIndex = NSMaxRange(range) - 1
        if character(at: lastIndex) == "\n" { lastIndex -= 1 }
        let closingLine = lineRangeWithoutNewline(at: max(range.location, lastIndex))
        let closingText = source.substring(with: closingLine).trimmingCharacters(in: .whitespaces)
        if closingLine.location != openingLine.location,
           closingText.count >= fenceRun,
           closingText.prefix(fenceRun).allSatisfy({ $0 == Character(UnicodeScalar(openingFence)!) }),
           closingText.allSatisfy({ $0 == Character(UnicodeScalar(openingFence)!) || $0 == " " || $0 == "\t" }) {
            appendMarker(closingLine.location, closingLine.length)
        }
    }

    mutating func visitLink(_ link: Link) {
        if let sourceRange = link.range, let range = locator.inlineRange(of: sourceRange) {
            let labelEnd: Int
            if let lastChild = link.children.compactMap(\.range).last,
               let textEnd = locator.inlineOffset(of: lastChild.upperBound) {
                labelEnd = textEnd
            } else {
                labelEnd = range.location + 1
            }
            var closingStart = max(range.location, labelEnd)
            while closingStart < NSMaxRange(range), rawCharacter(at: closingStart) != 0x5D { closingStart += 1 }
            if range.location >= 0, NSMaxRange(range) <= source.length,
               character(at: range.location) == "[",
               closingStart >= range.location, closingStart < NSMaxRange(range)
            {
                let closingRange = NSRange(location: closingStart, length: NSMaxRange(range) - closingStart)
                let closing = source.substring(with: closingRange)
                if closing.hasPrefix("]"), closing.hasSuffix(")") || closing.hasSuffix("]") {
                    spans.append(MarkdownSpan(kind: .link, range: range))
                    appendMarker(range.location, 1)
                    appendMarker(closingRange.location, closingRange.length)
                }
            }
        }
        descendInto(link)
    }

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        guard let sourceRange = blockQuote.range, let range = locator.range(of: sourceRange), range.length > 0 else {
            quoteFirstColumns.append(Int.max)
            descendInto(blockQuote)
            quoteFirstColumns.removeLast()
            return
        }
        let firstColumn = visualColumn(at: range.location)
        let end = NSMaxRange(range)
        var lineStart = source.lineRange(for: NSRange(location: range.location, length: 0)).location
        var firstLine = true
        let firstMarkerValid = range.location >= lineStart && rawCharacter(at: range.location) == 0x3E
        if firstMarkerValid { spans.append(MarkdownSpan(kind: .blockQuote, range: range)) }
        while lineStart < end {
            let lineRange = source.lineRange(for: NSRange(location: lineStart, length: 0))
            let lineEnd = NSMaxRange(lineRange)
            if firstLine {
                if firstMarkerValid, range.location < lineEnd {
                    addQuoteMarker(start: range.location, marker: range.location, lineEnd: lineEnd)
                }
            } else if let found = findQuoteMarker(onLine: lineStart, end: lineEnd, ownFirstColumn: firstColumn) {
                addQuoteMarker(start: found.start, marker: found.marker, lineEnd: lineEnd)
            }
            let next = lineEnd
            if next <= lineStart { break }
            lineStart = next
            firstLine = false
        }
        quoteFirstColumns.append(firstColumn)
        descendInto(blockQuote)
        quoteFirstColumns.removeLast()
    }

    private func rawCharacter(at index: Int) -> unichar {
        guard index >= 0, index < source.length else { return 0 }
        return source.character(at: index)
    }

    private func advanceVisualColumn(_ column: Int, unit: unichar) -> Int {
        unit == 0x09 ? column + (4 - ((column - 1) % 4)) : column + 1
    }

    private func visualColumn(at location: Int) -> Int {
        let clamped = min(max(0, location), source.length)
        let lineStart = source.lineRange(for: NSRange(location: clamped, length: 0)).location
        var column = 1
        var index = lineStart
        while index < clamped {
            column = advanceVisualColumn(column, unit: rawCharacter(at: index))
            index += 1
        }
        return column
    }

    private func nextGreater(
        from start: Int, end: Int, startVisual: Int, maxColumn: Int
    ) -> (marker: Int, visualAfter: Int)? {
        var index = start
        var visual = startVisual
        while index < end {
            let unit = rawCharacter(at: index)
            if unit == 0x20 || unit == 0x09 {
                visual = advanceVisualColumn(visual, unit: unit)
                index += 1
            } else {
                break
            }
        }
        guard index < end, rawCharacter(at: index) == 0x3E, visual <= maxColumn else { return nil }
        return (index, visual + 1)
    }

    private func findQuoteMarker(onLine lineStart: Int, end: Int, ownFirstColumn: Int) -> (start: Int, marker: Int)? {
        var segmentStart = lineStart
        var cursor = lineStart
        var visual = 1
        for ancestorColumn in quoteFirstColumns {
            guard let found = nextGreater(from: cursor, end: end, startVisual: visual, maxColumn: ancestorColumn + 3) else { return nil }
            var nextCursor = found.marker + 1
            var nextVisual = found.visualAfter
            if nextCursor < end, rawCharacter(at: nextCursor) == 0x20 {
                nextCursor += 1
                nextVisual += 1
            }
            segmentStart = nextCursor
            cursor = nextCursor
            visual = nextVisual
        }
        guard let found = nextGreater(from: cursor, end: end, startVisual: visual, maxColumn: ownFirstColumn + 3) else { return nil }
        return (segmentStart, found.marker)
    }

    private mutating func addQuoteMarker(start: Int, marker: Int, lineEnd: Int) {
        let spaceLength = marker + 1 < lineEnd && rawCharacter(at: marker + 1) == 0x20 ? 1 : 0
        let range = NSRange(location: start, length: marker - start + 1 + spaceLength)
        guard isValidQuoteMarker(range) else { return }
        appendMarker(range.location, range.length)
    }

    private func isValidQuoteMarker(_ range: NSRange) -> Bool {
        guard range.location >= 0, NSMaxRange(range) <= source.length, range.length > 0 else { return false }
        var index = range.location
        let end = NSMaxRange(range)
        while index < end, rawCharacter(at: index) == 0x20 || rawCharacter(at: index) == 0x09 { index += 1 }
        guard index < end, rawCharacter(at: index) == 0x3E else { return false }
        index += 1
        if index == end { return true }
        return index + 1 == end && rawCharacter(at: index) == 0x20
    }

    private func isValidHeadingMarker(_ range: NSRange) -> Bool {
        guard range.location >= 0, NSMaxRange(range) <= source.length, range.length > 0 else { return false }
        var hashes = 0
        var index = range.location
        while index < NSMaxRange(range), rawCharacter(at: index) == 0x23 {
            hashes += 1
            index += 1
        }
        guard hashes >= 1, hashes <= 6 else { return false }
        if index == NSMaxRange(range) { return true }
        return index + 1 == NSMaxRange(range) && (rawCharacter(at: index) == 0x20 || rawCharacter(at: index) == 0x09)
    }

    mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) {
        if let sourceRange = thematicBreak.range, let range = locator.range(of: sourceRange) {
            spans.append(MarkdownSpan(kind: .syntaxMarker, range: range))
        }
    }

    // MARK: - Helpers

    private mutating func appendMarker(_ location: Int, _ length: Int) {
        guard length > 0 else { return }
        spans.append(MarkdownSpan(kind: .syntaxMarker, range: NSRange(location: location, length: length)))
    }

    private mutating func appendMarkerPair(_ range: NSRange, width: Int) {
        appendMarker(range.location, width)
        appendMarker(NSMaxRange(range) - width, width)
    }

    private func validDelimiterPair(_ range: NSRange, width: Int) -> Bool {
        guard width > 0, range.location >= 0, NSMaxRange(range) <= source.length, range.length >= width * 2 else { return false }
        let opening = source.substring(with: NSRange(location: range.location, length: width))
        let closing = source.substring(with: NSRange(location: NSMaxRange(range) - width, length: width))
        guard opening == closing, let first = opening.first,
              first == "*" || first == "_" || first == "~",
              opening.allSatisfy({ $0 == first }), closing.allSatisfy({ $0 == first }) else { return false }
        return true
    }

    private func codeRange(for sourceRange: SourceRange) -> NSRange? {
        if sourceRange.lowerBound.line != sourceRange.upperBound.line {
            guard let start = locator.inlineOffset(of: sourceRange.lowerBound) else { return nil }
            var openingWidth = 0
            while rawCharacter(at: start + openingWidth) == 0x60 { openingWidth += 1 }
            guard openingWidth > 0 else { return nil }
            var index = start + openingWidth
            while index < source.length {
                if rawCharacter(at: index) == 0x60 {
                    let runStart = index
                    var runEnd = index + 1
                    while rawCharacter(at: runEnd) == 0x60 { runEnd += 1 }
                    if runEnd - runStart == openingWidth {
                        return NSRange(location: start, length: runEnd - start)
                    }
                    index = runEnd
                } else {
                    index += 1
                }
            }
            return nil
        }
        return locator.inlineRange(of: sourceRange)
    }

    private func validBacktickPair(_ range: NSRange) -> Int? {
        guard range.location >= 0, NSMaxRange(range) <= source.length, range.length > 0 else { return nil }
        var openingWidth = 0
        var index = range.location
        while index < NSMaxRange(range), rawCharacter(at: index) == 0x60 {
            openingWidth += 1
            index += 1
        }
        var closingWidth = 0
        index = NSMaxRange(range) - 1
        while index >= range.location, rawCharacter(at: index) == 0x60 {
            closingWidth += 1
            index -= 1
        }
        guard openingWidth > 0, openingWidth == closingWidth, openingWidth * 2 <= range.length else { return nil }
        return openingWidth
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
