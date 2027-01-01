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

private struct LineCalibrationNode {
    let reportedColumn: Int
    let expected: [String]
}

private struct LineCalibration {
    let line: Int
    let blockColumn: Int
    let containers: [PrefixContainer]
    let nodes: [LineCalibrationNode]
}

/// Walks the inline nodes of paragraphs and headings so the locator learns each later line's shift from the parser itself.
private struct LineCalibrationCollector: MarkupWalker {
    let source: NSString
    let lineOffsets: [Int]
    var containers: [PrefixContainer] = []
    var entries: [LineCalibration] = []

    private func offset(of location: SourceLocation) -> Int? {
        guard location.line >= 1, location.line <= lineOffsets.count, location.column >= 1 else { return nil }
        return lineOffsets[location.line - 1] + location.column - 1
    }

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        containers.append(.quote)
        descendInto(blockQuote)
        containers.removeLast()
    }

    mutating func visitListItem(_ listItem: ListItem) {
        if let range = listItem.range, let markerOffset = offset(of: range.lowerBound),
           let contentColumn = PrefixWalker(source: source).contentColumn(forListItemAt: markerOffset) {
            containers.append(.listItem(contentColumn: contentColumn))
            descendInto(listItem)
            containers.removeLast()
        } else {
            descendInto(listItem)
        }
    }

    mutating func visitParagraph(_ paragraph: Paragraph) {
        collectLines(in: paragraph)
    }

    mutating func visitHeading(_ heading: Heading) {
        collectLines(in: heading)
    }

    private func expectedPrefixes(for node: Markup) -> [String]? {
        if node is Strong || node is Emphasis { return ["*", "_"] }
        if node is Strikethrough { return ["~"] }
        if node is InlineCode { return ["`"] }
        if node is Image { return ["!["] }
        if let link = node as? Link {
            var expected = ["[", "<"]
            if let first = link.plainText.first { expected.append(String(first)) }
            return expected
        }
        if node is InlineHTML { return ["<"] }
        if let text = node as? Text {
            var expected = ["\\", "&"]
            if let first = text.string.first { expected.insert(String(first), at: 0) }
            return expected
        }
        return nil
    }

    private mutating func collectLines(in block: Markup) {
        guard let range = block.range, range.upperBound.line > range.lowerBound.line else { return }
        let firstLine = range.lowerBound.line
        let blockColumn = range.lowerBound.column
        let stack = containers
        var nodesByLine: [Int: [LineCalibrationNode]] = [:]
        var maxLine = firstLine
        for child in block.children {
            collectInline(child, firstLine: firstLine, nodesByLine: &nodesByLine, maxLine: &maxLine)
        }
        guard maxLine > firstLine else { return }
        for line in (firstLine + 1)...maxLine {
            entries.append(
                LineCalibration(
                    line: line, blockColumn: blockColumn, containers: stack, nodes: nodesByLine[line] ?? []
                )
            )
        }
    }

    private mutating func collectInline(
        _ node: Markup, firstLine: Int, nodesByLine: inout [Int: [LineCalibrationNode]], maxLine: inout Int
    ) {
        if let range = node.range {
            let location = range.lowerBound
            maxLine = max(maxLine, range.upperBound.line)
            if location.line > firstLine, let expected = expectedPrefixes(for: node) {
                var nodes = nodesByLine[location.line] ?? []
                if nodes.count < 4 {
                    nodes.append(LineCalibrationNode(reportedColumn: location.column, expected: expected))
                    nodesByLine[location.line] = nodes
                }
            }
        }
        for child in node.children {
            collectInline(child, firstLine: firstLine, nodesByLine: &nodesByLine, maxLine: &maxLine)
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
    let scalars = source.unicodeScalars
    func isSpaceOrTab(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0x20 || scalar.value == 0x09
    }
    func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic || CharacterSet.decimalDigits.contains(scalar)
    }
    func isListMarker(at start: String.UnicodeScalarView.Index) -> Bool {
        let first = scalars[start].value
        if first == 0x2D || first == 0x2B || first == 0x2A {
            let after = scalars.index(after: start)
            if after == scalars.endIndex { return true }
            let next = scalars[after].value
            return next == 0x20 || next == 0x09 || next == 0x0A || next == 0x0D
        }
        if (0x30...0x39).contains(first) {
            var cursor = start
            var digits = 0
            while cursor != scalars.endIndex, (0x30...0x39).contains(scalars[cursor].value), digits < 9 {
                cursor = scalars.index(after: cursor)
                digits += 1
            }
            guard cursor != scalars.endIndex else { return false }
            let marker = scalars[cursor].value
            guard marker == 0x2E || marker == 0x29 else { return false }
            let after = scalars.index(after: cursor)
            if after == scalars.endIndex { return true }
            let next = scalars[after].value
            return next == 0x20 || next == 0x09 || next == 0x0A || next == 0x0D
        }
        return false
    }
    var inlineMarkers = 0
    var lineHasContent = false
    var previousWasCR = false
    var lineIndent = 0
    var inLineIndent = true
    var previousScalar: Unicode.Scalar?
    var index = scalars.startIndex
    while index != scalars.endIndex {
        let scalar = scalars[index]
        let value = scalar.value
        if value == 0x0A && previousWasCR {
            previousWasCR = false
            previousScalar = nil
            index = scalars.index(after: index)
            continue
        }
        previousWasCR = false
        if value == 0x0A || value == 0x0D {
            if !lineHasContent { inlineMarkers = 0 }
            lineHasContent = false
            lineIndent = 0
            inLineIndent = true
            previousScalar = nil
            if value == 0x0D { previousWasCR = true }
            index = scalars.index(after: index)
            continue
        }
        if value == 0x20 || value == 0x09 {
            if inLineIndent {
                lineIndent += value == 0x09 ? 4 - (lineIndent % 4) : 1
            }
            previousScalar = scalar
            index = scalars.index(after: index)
            continue
        }
        let isFirst = !lineHasContent
        if inLineIndent {
            inLineIndent = false
            if lineIndent > 200, isListMarker(at: index) { return true }
        }
        lineHasContent = true
        let next = scalars.index(after: index)
        let nextScalar: Unicode.Scalar? = next == scalars.endIndex ? nil : scalars[next]
        var counts = true
        if value == 0x2A {
            if isFirst, let nextScalar, isSpaceOrTab(nextScalar) { counts = false }
        } else if value == 0x5F {
            if let previousScalar, let nextScalar,
               isLetterOrDigit(previousScalar), isLetterOrDigit(nextScalar) { counts = false }
        }
        if counts, value == 0x5B || value == 0x2A || value == 0x5F || value == 0x7E {
            inlineMarkers += 1
            if inlineMarkers > 2000 { return true }
        }
        previousScalar = scalar
        index = next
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
    private var unreliableLines: Set<Int> = []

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
        let nsSource = text as NSString
        var collector = LineCalibrationCollector(source: nsSource, lineOffsets: lineStartOffsets)
        collector.visit(document)
        let walker = PrefixWalker(source: nsSource)
        func matches(_ node: LineCalibrationNode, shift: Int, line: Int) -> Bool {
            let column = node.reportedColumn + shift
            guard column >= 1, lineStarts.indices.contains(line - 1) else { return false }
            let lineStart = lineStarts[line - 1]
            let lineEnd = line < lineStarts.count ? lineStarts[line] : text.endIndex
            guard let byteIndex = text.utf8.index(lineStart, offsetBy: column - 1, limitedBy: lineEnd),
                  byteIndex < lineEnd else { return false }
            let suffix = text.utf8[byteIndex...]
            return node.expected.contains { !$0.isEmpty && suffix.starts(with: $0.utf8) }
        }
        for entry in collector.entries {
            guard lineStarts.indices.contains(entry.line - 1) else { continue }
            let lineStartOffset = lineStartOffsets[entry.line - 1]
            let lineEndOffset = entry.line < lineStartOffsets.count ? lineStartOffsets[entry.line] : nsSource.length
            let prefix = walker.walk(lineStart: lineStartOffset, lineEnd: lineEndOffset, containers: entry.containers)
            let firstColumn = prefix.first - lineStartOffset + 1
            let spaces = prefix.spaces
            let chosen: Int?
            if entry.nodes.isEmpty {
                chosen = 0
            } else {
                func valid(_ k: Int) -> Bool {
                    guard k >= 0, k <= spaces else { return false }
                    let shift = firstColumn - k - entry.blockColumn
                    return entry.nodes.allSatisfy { matches($0, shift: shift, line: entry.line) }
                }
                var tried = Set<Int>()
                var found: Int?
                let candidate = entry.nodes[0].reportedColumn - entry.blockColumn
                if candidate >= 0, candidate <= spaces {
                    tried.insert(candidate)
                    if valid(candidate) { found = candidate }
                }
                if found == nil, !tried.contains(0) {
                    tried.insert(0)
                    if valid(0) { found = 0 }
                }
                if found == nil {
                    let upper = min(64, spaces)
                    if upper >= 0 {
                        for k in 0...upper where !tried.contains(k) {
                            if valid(k) {
                                found = k
                                break
                            }
                        }
                    }
                }
                chosen = found
            }
            guard let k = chosen else {
                unreliableLines.insert(entry.line)
                continue
            }
            inlineShift[entry.line] = firstColumn - k - entry.blockColumn
        }
    }

    func offset(of location: SourceLocation) -> Int? {
        let line = location.line - 1
        guard lineStarts.indices.contains(line), location.column >= 1 else { return nil }
        let start = lineStarts[line]
        let index = text.utf8.index(start, offsetBy: location.column - 1, limitedBy: text.endIndex) ?? text.endIndex
        return lineStartOffsets[line] + text.utf16.distance(from: start, to: index)
    }

    func inlineOffset(of location: SourceLocation) -> Int? {
        guard !unreliableLines.contains(location.line) else { return nil }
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

/// Finds the `]` that closes a link or image label. Brackets and code spans pair up only within one paragraph or
/// heading, so a stray backtick must not affect the paragraphs after it.
struct LabelMatcher {
    private var block = NSRange(location: 0, length: 0)
    private var matches: [Int: Int] = [:]

    mutating func labelEnd(ofBracketAt opening: Int, in block: NSRange, source: NSString) -> Int? {
        if block != self.block {
            self.block = block
            matches = markdownBracketMatches(in: source, block: block)
        }
        return matches[opening]
    }
}

/// Maps each unescaped `[` outside code spans to its balanced closing `]`.
private func markdownBracketMatches(in source: NSString, block: NSRange) -> [Int: Int] {
    var matches: [Int: Int] = [:]
    var stack: [Int] = []
    let length = min(source.length, NSMaxRange(block))
    var index = block.location
    while index < length {
        let unit = source.character(at: index)
        if unit == 0x5C {
            index += 2
            continue
        }
        if unit == 0x60 {
            var run = 1
            while index + run < length, source.character(at: index + run) == 0x60 { run += 1 }
            var scan = index + run
            var found = false
            while scan < length {
                if source.character(at: scan) == 0x60 {
                    var match = 1
                    while scan + match < length, source.character(at: scan + match) == 0x60 { match += 1 }
                    if match == run {
                        index = scan + match
                        found = true
                        break
                    }
                    scan += match
                } else {
                    scan += 1
                }
            }
            if found { continue }
            index += run
            continue
        }
        if unit == 0x5B {
            stack.append(index)
        } else if unit == 0x5D, let opening = stack.popLast() {
            matches[opening] = index
        }
        index += 1
    }
    return matches
}

/// Checks that a link or image tail after the label's `]` is a complete destination, title or reference and ends at `rangeEnd`.
func hasValidLinkTail(in source: NSString, labelEnd: Int, rangeEnd: Int) -> Bool {
    guard labelEnd >= 0, labelEnd < rangeEnd, rangeEnd <= source.length,
          source.character(at: labelEnd) == 0x5D else { return false }
    if labelEnd + 1 == rangeEnd { return true }
    let next = source.character(at: labelEnd + 1)
    if next == 0x5B {
        var index = labelEnd + 2
        while index < rangeEnd {
            let unit = source.character(at: index)
            if unit == 0x5C {
                index += 2
                continue
            }
            if unit == 0x5D { return index == rangeEnd - 1 }
            index += 1
        }
        return false
    }
    guard next == 0x28 else { return false }
    return validInlineLinkTail(in: source, from: labelEnd + 1, end: rangeEnd)
}

private func isLinkWhitespace(_ unit: unichar) -> Bool {
    unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D
}

private func validInlineLinkTail(in source: NSString, from opening: Int, end: Int) -> Bool {
    guard opening < end, source.character(at: opening) == 0x28 else { return false }
    var index = opening + 1
    func skipWhitespace() {
        while index < end, isLinkWhitespace(source.character(at: index)) { index += 1 }
    }
    skipWhitespace()
    if index < end, source.character(at: index) == 0x3C {
        index += 1
        var closed = false
        while index < end {
            let unit = source.character(at: index)
            if unit == 0x5C {
                index += 2
            } else if unit == 0x3E {
                index += 1
                closed = true
                break
            } else if unit == 0x0A || unit == 0x0D || unit == 0x3C {
                return false
            } else {
                index += 1
            }
        }
        guard closed else { return false }
    } else {
        var depth = 0
        while index < end {
            let unit = source.character(at: index)
            if unit == 0x5C {
                index += 2
                continue
            }
            if isLinkWhitespace(unit) { break }
            if unit == 0x28 {
                depth += 1
                index += 1
                continue
            }
            if unit == 0x29 {
                if depth == 0 { break }
                depth -= 1
                index += 1
                continue
            }
            index += 1
        }
    }
    let beforeWhitespace = index
    skipWhitespace()
    if index < end, source.character(at: index) == 0x29 {
        return index == end - 1
    }
    guard index > beforeWhitespace, index < end else { return false }
    let quote = source.character(at: index)
    if quote == 0x22 || quote == 0x27 {
        index += 1
        var closed = false
        while index < end {
            let unit = source.character(at: index)
            if unit == 0x5C {
                index += 2
                continue
            }
            if unit == quote {
                index += 1
                closed = true
                break
            }
            index += 1
        }
        guard closed else { return false }
    } else if quote == 0x28 {
        index += 1
        var closed = false
        while index < end {
            let unit = source.character(at: index)
            if unit == 0x5C {
                index += 2
                continue
            }
            if unit == 0x29 {
                index += 1
                closed = true
                break
            }
            if unit == 0x28 { return false }
            index += 1
        }
        guard closed else { return false }
    } else {
        return false
    }
    skipWhitespace()
    return index == end - 1 && source.character(at: index) == 0x29
}

enum PrefixContainer {
    case quote
    case listItem(contentColumn: Int)
}

struct PrefixQuoteMarker {
    let start: Int
    let marker: Int
}

struct LinePrefix {
    let quoteMarkers: [PrefixQuoteMarker]
    let first: Int
    let spaces: Int
}

struct PrefixWalker {
    let source: NSString

    private func advance(_ column: Int, _ unit: unichar) -> Int {
        unit == 0x09 ? column + (4 - ((column - 1) % 4)) : column + 1
    }

    private func visualColumn(of offset: Int, lineStart: Int, lineEnd: Int) -> Int {
        let clamped = min(max(lineStart, offset), max(lineStart, lineEnd))
        var column = 1
        var index = lineStart
        while index < clamped {
            column = advance(column, source.character(at: index))
            index += 1
        }
        return column
    }

    func contentColumn(forListItemAt markerStart: Int) -> Int? {
        let clamped = min(max(0, markerStart), source.length)
        let lineRange = source.lineRange(for: NSRange(location: clamped, length: 0))
        let lineStart = lineRange.location
        var lineEnd = NSMaxRange(lineRange)
        while lineEnd > lineStart {
            let last = source.character(at: lineEnd - 1)
            if last == 0x0A || last == 0x0D { lineEnd -= 1 } else { break }
        }
        var start = clamped
        while start < lineEnd {
            let unit = source.character(at: start)
            if unit == 0x20 || unit == 0x09 { start += 1 } else { break }
        }
        guard start < lineEnd else { return nil }
        let markerVisual = visualColumn(of: start, lineStart: lineStart, lineEnd: lineEnd)
        let first = source.character(at: start)
        var after = start
        var markerWidth = 0
        if first == 0x2D || first == 0x2B || first == 0x2A {
            after += 1
            markerWidth = 1
        } else if first >= 0x30 && first <= 0x39 {
            while after < lineEnd {
                let unit = source.character(at: after)
                if unit >= 0x30 && unit <= 0x39 {
                    after += 1
                    markerWidth += 1
                } else {
                    break
                }
            }
            guard after < lineEnd else { return nil }
            let punct = source.character(at: after)
            guard punct == 0x2E || punct == 0x29 else { return nil }
            after += 1
            markerWidth += 1
        } else {
            return nil
        }
        let saveColumn = visualColumn(of: after, lineStart: lineStart, lineEnd: lineEnd)
        var cursor = after
        var visual = saveColumn
        while cursor < lineEnd {
            let unit = source.character(at: cursor)
            guard unit == 0x20 || unit == 0x09 else { break }
            if visual - saveColumn > 5 { break }
            visual = advance(visual, unit)
            cursor += 1
        }
        let spacing = visual - saveColumn
        let padding = spacing >= 5 || spacing < 1 || cursor >= lineEnd ? markerWidth + 1 : markerWidth + spacing
        return markerVisual + padding
    }

    func walk(lineStart: Int, lineEnd: Int, containers: [PrefixContainer]) -> LinePrefix {
        let limit = min(source.length, lineEnd)
        var cursor = lineStart
        var segmentStart = lineStart
        var segmentVisual = 1
        var visual = 1
        var baseColumn = 1
        var markers: [PrefixQuoteMarker] = []
        containers: for container in containers {
            switch container {
            case .listItem(let contentColumn):
                baseColumn = contentColumn
                if cursor < limit, visual < contentColumn {
                    let unit = source.character(at: cursor)
                    if unit == 0x20 || unit == 0x09 {
                        while cursor < limit, visual < contentColumn {
                            let current = source.character(at: cursor)
                            guard current == 0x20 || current == 0x09 else { break }
                            visual = advance(visual, current)
                            cursor += 1
                        }
                    } else {
                        var markerEnd = cursor
                        let first = source.character(at: markerEnd)
                        var isMarker = false
                        if first == 0x2D || first == 0x2B || first == 0x2A {
                            markerEnd += 1
                            isMarker = true
                        } else if first >= 0x30 && first <= 0x39 {
                            var digits = 0
                            while markerEnd < limit, (0x30...0x39).contains(source.character(at: markerEnd)), digits < 9 {
                                markerEnd += 1
                                digits += 1
                            }
                            if markerEnd < limit {
                                let punct = source.character(at: markerEnd)
                                if punct == 0x2E || punct == 0x29 {
                                    markerEnd += 1
                                    isMarker = true
                                }
                            }
                        }
                        if isMarker, markerEnd < limit {
                            let after = source.character(at: markerEnd)
                            if after != 0x20 && after != 0x09 && after != 0x0A && after != 0x0D {
                                isMarker = false
                            }
                        }
                        if isMarker {
                            while cursor < markerEnd, cursor < limit {
                                visual = advance(visual, source.character(at: cursor))
                                cursor += 1
                            }
                            while cursor < limit, visual < contentColumn {
                                let current = source.character(at: cursor)
                                guard current == 0x20 || current == 0x09 else { break }
                                visual = advance(visual, current)
                                cursor += 1
                            }
                        }
                    }
                }
            case .quote:
                var scan = cursor
                var scanVisual = visual
                while scan < limit {
                    let unit = source.character(at: scan)
                    if unit == 0x20 || unit == 0x09 {
                        scanVisual = advance(scanVisual, unit)
                        scan += 1
                    } else {
                        break
                    }
                }
                guard scan < limit, source.character(at: scan) == 0x3E, scanVisual <= baseColumn + 3 else {
                    break containers
                }
                markers.append(PrefixQuoteMarker(start: segmentStart, marker: scan))
                cursor = scan + 1
                visual = scanVisual + 1
                if cursor < limit, source.character(at: cursor) == 0x20 {
                    cursor += 1
                    visual += 1
                }
                segmentStart = cursor
                segmentVisual = visual
                baseColumn = visual
            }
        }
        while cursor < limit {
            let unit = source.character(at: cursor)
            guard unit == 0x20 || unit == 0x09 else { break }
            visual = advance(visual, unit)
            cursor += 1
        }
        return LinePrefix(quoteMarkers: markers, first: cursor, spaces: max(0, visual - segmentVisual))
    }
}

private struct SpanCollector: MarkupWalker {
    let locator: SourceLocator
    let source: NSString
    var labelMatcher = LabelMatcher()
    var inlineBlock: NSRange?
    var containers: [PrefixContainer] = []
    var spans: [MarkdownSpan] = []
    private var delimiterDepth = 0
    private var nestedRanges: [NestedSpan: NSRange?] = [:]

    private struct NestedSpan: Hashable {
        let depth: Int
        let range: SourceRange
    }

    init(locator: SourceLocator, source: NSString) {
        self.locator = locator
        self.source = source
        self.containers = []
        self.spans = []
    }

    mutating func visitListItem(_ listItem: ListItem) {
        if let sourceRange = listItem.range, let range = locator.range(of: sourceRange),
           let contentColumn = PrefixWalker(source: source).contentColumn(forListItemAt: range.location) {
            containers.append(.listItem(contentColumn: contentColumn))
            descendInto(listItem)
            containers.removeLast()
        } else {
            descendInto(listItem)
        }
    }

    mutating func visitParagraph(_ paragraph: Paragraph) {
        inlineBlock = paragraph.range.flatMap(locator.range).map(source.lineRange)
        descendInto(paragraph)
        inlineBlock = nil
    }

    mutating func visitHeading(_ heading: Heading) {
        inlineBlock = heading.range.flatMap(locator.range).map(source.lineRange)
        defer { inlineBlock = nil }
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
        if let range = delimitedRange(of: strong, width: 2) {
            spans.append(MarkdownSpan(kind: .strong, range: range))
            appendMarkerPair(range, width: 2)
        }
        descendIntoDelimited(strong)
    }

    mutating func visitEmphasis(_ emphasis: Emphasis) {
        if let range = delimitedRange(of: emphasis, width: 1) {
            spans.append(MarkdownSpan(kind: .emphasis, range: range))
            appendMarkerPair(range, width: 1)
        }
        descendIntoDelimited(emphasis)
    }

    mutating func visitStrikethrough(_ strikethrough: Strikethrough) {
        if let reported = strikethrough.range.flatMap(locator.inlineRange) {
            let width = leadingRun(of: "~", at: reported.location, max: 2)
            if let range = delimitedRange(of: strikethrough, width: width) {
                spans.append(MarkdownSpan(kind: .strikethrough, range: range))
                appendMarkerPair(range, width: width)
            }
        }
        descendIntoDelimited(strikethrough)
    }

    private mutating func descendIntoDelimited(_ node: Markup) {
        delimiterDepth += 1
        descendInto(node)
        delimiterDepth -= 1
    }

    /// The range of a span with a delimiter of `width` on both sides, or nil if the source has no such pair there.
    private mutating func delimitedRange(of node: Markup, width: Int) -> NSRange? {
        contentBasedRange(of: node, depth: delimiterDepth).flatMap { validDelimiterPair($0, width: width) ? $0 : nil }
    }

    /// For touching delimiter runs such as `***a** b*` the parser reports the whole run for each span, but the position of
    /// the content is right. Without a reliable position for the content the result is nil: a wrong range would hide text.
    private mutating func contentBasedRange(of node: Markup, depth: Int) -> NSRange? {
        if let code = node as? InlineCode { return code.range.flatMap(codeRange) }
        if let html = node as? InlineHTML { return htmlRange(html) }
        guard let sourceRange = node.range, let reported = locator.inlineRange(of: sourceRange) else { return nil }
        let width: Int
        switch node {
        case is Strong: width = 2
        case is Emphasis: width = 1
        case is Strikethrough: width = leadingRun(of: "~", at: reported.location, max: 2)
        default: return reported
        }
        // Every level asks for its children, so nested spans are kept to compute each of them once.
        let key = NestedSpan(depth: depth, range: sourceRange)
        if depth > 0, let known = nestedRanges[key] { return known }
        var result: NSRange?
        if node.childCount > 0, let first = node.child(at: 0), let last = node.child(at: node.childCount - 1),
           let firstRange = contentBasedRange(of: first, depth: depth + 1),
           let lastRange = node.childCount == 1 ? firstRange : contentBasedRange(of: last, depth: depth + 1) {
            let start = firstRange.location - width
            let end = NSMaxRange(lastRange) + width
            if start >= 0, start < end, end <= source.length { result = NSRange(location: start, length: end - start) }
        }
        if depth > 0 { nestedRanges[key] = .some(result) }
        return result
    }

    /// The parser reports a wrong end for HTML over several lines, so the end is taken from the text of its last line.
    private func htmlRange(_ html: InlineHTML) -> NSRange? {
        guard let reported = html.range.flatMap(locator.inlineRange) else { return nil }
        let lines = html.rawHTML.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        guard lines.count > 1 else { return reported }
        let lastLine = lines[lines.count - 1].trimmingCharacters(in: .whitespaces)
        // A last line that starts with `>` cannot be told apart from a quote marker.
        guard !lastLine.isEmpty, !lastLine.hasPrefix(">") else { return nil }
        var line = source.lineRange(for: NSRange(location: reported.location, length: 0))
        for _ in 1..<lines.count {
            guard NSMaxRange(line) < source.length else { return nil }
            line = source.lineRange(for: NSRange(location: NSMaxRange(line), length: 0))
        }
        let found = source.range(of: lastLine, options: .literal, range: line)
        guard found.location != NSNotFound else { return nil }
        return NSRange(location: reported.location, length: NSMaxRange(found) - reported.location)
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

        // An indented block's code starts with its opening line; a fenced block's does not.
        let openingTextRange = NSRange(location: range.location, length: NSMaxRange(openingLine) - range.location)
        let openingText = source.substring(with: openingTextRange)
        if !openingText.isEmpty, codeBlock.code.hasPrefix(openingText) { return }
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
            guard range.location >= 0, NSMaxRange(range) <= source.length, range.length >= 2 else {
                descendInto(link)
                return
            }
            if rawCharacter(at: range.location) == 0x3C, rawCharacter(at: NSMaxRange(range) - 1) == 0x3E {
                let inner = source.substring(with: NSRange(location: range.location + 1, length: range.length - 2))
                if !inner.unicodeScalars.contains(where: { $0.properties.isWhitespace || $0.value == 0x3C }) {
                    spans.append(MarkdownSpan(kind: .link, range: range))
                    descendInto(link)
                    return
                }
            }
            if rawCharacter(at: range.location) == 0x5B {
                // Table cells have no block of their own; a cell never spans lines.
                let block = inlineBlock ?? source.lineRange(for: range)
                if let labelEnd = labelMatcher.labelEnd(ofBracketAt: range.location, in: block, source: source),
                   labelEnd < NSMaxRange(range),
                   hasValidLinkTail(in: source, labelEnd: labelEnd, rangeEnd: NSMaxRange(range))
                {
                    spans.append(MarkdownSpan(kind: .link, range: range))
                    appendMarker(range.location, 1)
                    var markerStart = labelEnd
                    if let lastChild = link.children.compactMap(\.range).last,
                       let textEnd = locator.inlineOffset(of: lastChild.upperBound),
                       textEnd >= range.location, textEnd <= labelEnd {
                        markerStart = textEnd
                    }
                    appendMarker(markerStart, NSMaxRange(range) - markerStart)
                }
            }
        }
        descendInto(link)
    }

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        containers.append(.quote)
        defer { containers.removeLast() }
        guard let sourceRange = blockQuote.range, let range = locator.range(of: sourceRange), range.length > 0 else {
            descendInto(blockQuote)
            return
        }
        let end = NSMaxRange(range)
        var lineStart = source.lineRange(for: NSRange(location: range.location, length: 0)).location
        var firstLine = true
        let firstMarkerValid = range.location >= lineStart && rawCharacter(at: range.location) == 0x3E
        if firstMarkerValid { spans.append(MarkdownSpan(kind: .blockQuote, range: range)) }
        let quoteCount = containers.reduce(0) { count, container in
            if case .quote = container { return count + 1 }
            return count
        }
        let walker = PrefixWalker(source: source)
        while lineStart < end {
            let lineRange = source.lineRange(for: NSRange(location: lineStart, length: 0))
            let lineEnd = NSMaxRange(lineRange)
            let prefix = walker.walk(lineStart: lineStart, lineEnd: lineEnd, containers: containers)
            if prefix.quoteMarkers.count == quoteCount, let own = prefix.quoteMarkers.last {
                let start: Int
                if firstLine {
                    var onlyWhitespace = true
                    var index = own.start
                    while index < own.marker {
                        let unit = rawCharacter(at: index)
                        if unit != 0x20 && unit != 0x09 {
                            onlyWhitespace = false
                            break
                        }
                        index += 1
                    }
                    start = onlyWhitespace ? own.start : own.marker
                } else {
                    start = own.start
                }
                addQuoteMarker(start: start, marker: own.marker, lineEnd: lineEnd)
            }
            let next = lineEnd
            if next <= lineStart { break }
            lineStart = next
            firstLine = false
        }
        descendInto(blockQuote)
    }

    private func rawCharacter(at index: Int) -> unichar {
        guard index >= 0, index < source.length else { return 0 }
        return source.character(at: index)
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
