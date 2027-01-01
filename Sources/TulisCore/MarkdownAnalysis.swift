import Foundation
import Markdown

public struct MarkdownBlock: Equatable, Sendable, Identifiable {
    public let id: Int
    public let range: NSRange
    public let kind: Kind
    public enum Kind: Equatable, Sendable {
        case heading, emphasis, strong, link, inlineCode, code, quote, list, table, paragraph, thematicBreak
    }
    public init(id: Int, range: NSRange, kind: Kind) {
        self.id = id
        self.range = range
        self.kind = kind
    }
}

public struct MarkdownListItem: Equatable, Sendable, Identifiable {
    public enum Checkbox: Equatable, Sendable { case unchecked, checked }
    public let id: Int
    public let range: NSRange
    public let markerRange: NSRange
    public let depth: Int
    public let checkboxRange: NSRange?
    public let checkbox: Checkbox?
    public let marker: String
    public init(
        id: Int,
        range: NSRange,
        markerRange: NSRange,
        depth: Int,
        checkboxRange: NSRange?,
        checkbox: Checkbox?,
        marker: String
    ) {
        self.id = id
        self.range = range
        self.markerRange = markerRange
        self.depth = depth
        self.checkboxRange = checkboxRange
        self.checkbox = checkbox
        self.marker = marker
    }
}

public struct MarkdownCodeBlock: Equatable, Sendable {
    public let range: NSRange
    public let contentRange: NSRange
    public let language: String?
    public let isClosed: Bool
}
public struct MarkdownImage: Equatable, Sendable {
    public let range: NSRange
    public let destination: String
    public let alt: String
}
public struct MarkdownTableInfo: Equatable, Sendable { public let range: NSRange }

struct MarkdownSelectionConstruct: Equatable, Sendable {
    let opening: NSRange
    let closing: NSRange?
    let content: NSRange
}

struct MarkdownSelectionConstructList: Sendable {
    let constructs: [MarkdownSelectionConstruct]
    /// Indices of `constructs` by the position where the opening marker ends and where the closing marker starts.
    let byOpeningEnd: [Int: Int]
    let byClosingStart: [Int: Int]
}

/// Parsed metadata over canonical Markdown. Every range uses UTF-16 offsets.
public struct MarkdownAnalysis: Sendable {
    public let source: String
    public let spans: [MarkdownSpan]
    let selectionConstructs: MarkdownSelectionConstructList
    public let blocks: [MarkdownBlock]
    /// Ids of `blocks` whose activation can reveal hidden syntax in a projection.
    public let revealingBlockIDs: Set<Int>
    public let listItems: [MarkdownListItem]
    public let codeBlocks: [MarkdownCodeBlock]
    public let images: [MarkdownImage]
    public let tables: [MarkdownTableInfo]
    public let thematicBreaks: [NSRange]

    public init(source: String) {
        self.source = source
        let ns = source as NSString
        let data = withMarkdownDocument(source: source) { document, locator in
            let spans = MarkdownHighlighter.spans(in: document, locator: locator, source: source as NSString)
            var collector = AnalysisCollector(locator: locator)
            collector.visit(document)
            return ParsedAnalysis(
                spans: spans,
                codeRanges: collector.codeRanges,
                imageEntries: collector.imageEntries,
                listEntries: collector.listEntries,
                tableRanges: collector.tableRanges,
                thematicBreakRanges: collector.thematicBreakRanges,
                paragraphRanges: collector.paragraphRanges
            )
        }
        let parsed = data.spans
        spans = parsed
        selectionConstructs = makeSelectionConstructList(spans: parsed, source: ns)
        var foundBlocks: [MarkdownBlock] = []
        for span in parsed where span.kind != .syntaxMarker {
            let kind: MarkdownBlock.Kind
            switch span.kind {
            case .heading: kind = .heading
            case .strong: kind = .strong
            case .emphasis: kind = .emphasis
            case .link: kind = .link
            case .inlineCode: kind = .inlineCode
            case .codeBlock: kind = .code
            case .blockQuote: kind = .quote
            case .strikethrough: kind = .emphasis
            case .syntaxMarker: continue
            }
            foundBlocks.append(MarkdownBlock(id: foundBlocks.count, range: span.range, kind: kind))
        }
        var items: [MarkdownListItem] = []
        let listEntries = data.listEntries.compactMap { entry -> (range: NSRange, checkbox: Checkbox?)? in
            guard let range = entry.range else { return nil }
            return (range, entry.checkbox)
        }.sorted { $0.range.location < $1.range.location }
        let codeEntries = data.codeRanges.compactMap { entry -> (entry: AnalysisCollector.LocatedCode, range: NSRange)? in
            guard let range = entry.range, range.location >= 0, range.length > 0, NSMaxRange(range) <= ns.length else { return nil }
            return (entry, range)
        }.sorted { $0.range.location < $1.range.location }
        let codes = codeEntries.enumerated().compactMap { index, item -> MarkdownCodeBlock? in
            var range = item.range
            let entry = item.entry
            let openingEnd = min(markdownLineEnd(from: range.location, in: ns), NSMaxRange(range))
            let openingText = ns.substring(with: NSRange(location: range.location, length: openingEnd - range.location))
                .trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
            let isFenced = ["`", "~"].contains(openingText.prefix(1))
                && !isIndentedCode(language: entry.language, code: entry.firstLine + "\n", openingText: openingText)
            let nextLocation = index + 1 < codeEntries.count ? codeEntries[index + 1].range.location : nil
            let isClosed = codeBlockIsClosed(range, isFenced: isFenced, codeLineBreaks: entry.lineBreaks,
                                             nextBlockLocation: nextLocation, source: ns)
            if isFenced, !isClosed {
                // The parser adds the line after a list or quote to an unclosed block in it.
                var end = openingEnd
                for _ in 0..<entry.lineBreaks where end < NSMaxRange(range) { end = markdownLineEnd(from: end, in: ns) }
                if let nextLocation { end = min(end, ns.lineRange(for: NSRange(location: nextLocation, length: 0)).location) }
                range.length = max(0, min(end, NSMaxRange(range)) - range.location)
            }
            return MarkdownCodeBlock(
                range: range,
                contentRange: codeContentRange(range, isFenced: isFenced, isClosed: isClosed, source: ns),
                language: entry.language,
                isClosed: isClosed
            )
        }
        let codeRanges = codes.map(\.range)
        var listIndex = 0
        var codeIndex = 0
        var activeListEnd = 0
        var activeCodeEnd = 0
        var lineStart = 0
        var indentStack: [Int] = []
        while lineStart < ns.length {
            let line = ns.lineRange(for: NSRange(location: lineStart, length: 0))
            var astEntryForLine: (range: NSRange, checkbox: Checkbox?)?
            while listIndex < listEntries.count, listEntries[listIndex].range.location < NSMaxRange(line) {
                if listEntries[listIndex].range.location >= line.location, astEntryForLine == nil {
                    astEntryForLine = listEntries[listIndex]
                }
                activeListEnd = max(activeListEnd, NSMaxRange(listEntries[listIndex].range))
                listIndex += 1
            }
            while codeIndex < codeRanges.count, codeRanges[codeIndex].location < NSMaxRange(line) {
                activeCodeEnd = max(activeCodeEnd, NSMaxRange(codeRanges[codeIndex]))
                codeIndex += 1
            }
            let hasListAncestor = activeListEnd > line.location
            let isCode = activeCodeEnd > line.location
            guard hasListAncestor && !isCode else {
                lineStart = NSMaxRange(line)
                continue
            }
            let bodyEnd = NSMaxRange(line)
                - (line.length > 0 && ns.substring(with: NSRange(location: NSMaxRange(line) - 1, length: 1)) == "\n" ? 1 : 0)
            let body = ns.substring(with: NSRange(location: line.location, length: max(0, bodyEnd - line.location)))
            let indentText = String(body.prefix(while: { $0 == " " || $0 == "\t" }))
            let indent = markdownIndentWidth(indentText)
            let rest = String(body.dropFirst(indentText.count))
            let restNS = rest as NSString
            guard let markerMatch = MarkdownPatterns.firstMatch(MarkdownPatterns.listMarkerBare, in: rest) else {
                lineStart = NSMaxRange(line)
                continue
            }
            let markerText = restNS.substring(with: markerMatch).trimmingCharacters(in: .whitespaces)
            let indentLength = (indentText as NSString).length
            let markerStart = line.location + indentLength
            let markerRange = NSRange(location: line.location, length: indentLength + (markerText as NSString).length)
            let checkboxToken = MarkdownPatterns.firstMatch(MarkdownPatterns.listCheckboxToken, in: rest)
            let taskMarker = astEntryForLine?.checkbox != nil ? checkboxToken : nil
            let checkboxRange: NSRange? = taskMarker.flatMap { match in
                guard let token = MarkdownPatterns.firstMatch(MarkdownPatterns.checkbox, in: rest, range: match) else { return nil }
                return NSRange(location: markerStart + token.location, length: 3)
            }
            let checkbox: MarkdownListItem.Checkbox? = astEntryForLine?.checkbox.map { value in
                if case .checked = value { return .checked }
                return .unchecked
            }
            let itemRange = astEntryForLine?.range
                ?? NSRange(location: line.location, length: NSMaxRange(line) - line.location)
            while let top = indentStack.last, top >= indent { indentStack.removeLast() }
            let depth = indentStack.count
            indentStack.append(indent)
            let item = MarkdownListItem(
                id: items.count, range: itemRange, markerRange: markerRange, depth: depth, checkboxRange: checkboxRange, checkbox: checkbox,
                marker: markerText)
            items.append(item)
            foundBlocks.append(MarkdownBlock(id: foundBlocks.count, range: itemRange, kind: .list))
            lineStart = NSMaxRange(line)
        }
        let imgs = data.imageEntries.compactMap { entry -> MarkdownImage? in
            guard let range = entry.range, let destination = entry.destination,
                  range.location >= 0, NSMaxRange(range) >= range.location + 2, NSMaxRange(range) <= ns.length else { return nil }
            guard ns.character(at: range.location) == 0x21, ns.character(at: range.location + 1) == 0x5B else { return nil }
            guard let labelEnd = labelEnd(in: ns, opening: range.location + 1, rangeEnd: NSMaxRange(range)),
                  hasValidLinkTail(in: ns, labelEnd: labelEnd, rangeEnd: NSMaxRange(range)) else { return nil }
            return MarkdownImage(range: range, destination: destination, alt: entry.alt)
        }
        let tables = data.tableRanges.compactMap { $0.range }.map { MarkdownTableInfo(range: $0) }
        for table in tables { foundBlocks.append(MarkdownBlock(id: foundBlocks.count, range: table.range, kind: .table)) }
        let thematicBreaks = data.thematicBreakRanges.compactMap(\.range)
        for range in thematicBreaks { foundBlocks.append(MarkdownBlock(id: foundBlocks.count, range: range, kind: .thematicBreak)) }
        for paragraph in data.paragraphRanges.compactMap(\.range) {
            foundBlocks.append(MarkdownBlock(id: foundBlocks.count, range: paragraph, kind: .paragraph))
        }
        listItems = items
        codeBlocks = codes
        images = imgs
        self.tables = tables
        self.thematicBreaks = thematicBreaks
        blocks = foundBlocks
        revealingBlockIDs = blocksRevealingSyntax(foundBlocks, spans: parsed)
    }
}

private func makeSelectionConstructList(spans: [MarkdownSpan], source: NSString) -> MarkdownSelectionConstructList {
    func isMarker(_ index: Int) -> Bool {
        index < spans.count && spans[index].kind == .syntaxMarker
    }
    func lineContent(after marker: NSRange) -> NSRange {
        let location = min(max(0, marker.location), max(0, source.length - 1))
        let line = source.lineRange(for: NSRange(location: location, length: 0))
        var end = NSMaxRange(line)
        let lineStart = line.location
        while end > lineStart {
            let unit = source.character(at: end - 1)
            if unit == 0x0A || unit == 0x0D { end -= 1 } else { break }
        }
        let start = min(max(NSMaxRange(marker), lineStart), max(lineStart, end))
        return NSRange(location: start, length: max(0, end - start))
    }
    func appendLineConstruct(_ marker: NSRange, to constructs: inout [MarkdownSelectionConstruct]) {
        constructs.append(
            MarkdownSelectionConstruct(
                opening: marker, closing: nil, content: lineContent(after: marker)))
    }
    var constructs: [MarkdownSelectionConstruct] = []
    var i = 0
    while i < spans.count {
        let span = spans[i]
        switch span.kind {
        case .strong, .emphasis, .strikethrough, .inlineCode, .link:
            if isMarker(i + 1), isMarker(i + 2) {
                let opening = spans[i + 1].range
                let closing = spans[i + 2].range
                if opening.length > 0, closing.length > 0,
                   opening.location >= 0, NSMaxRange(closing) <= source.length,
                   NSMaxRange(opening) <= closing.location {
                    constructs.append(
                        MarkdownSelectionConstruct(
                            opening: opening, closing: closing,
                            content: NSRange(
                                location: NSMaxRange(opening),
                                length: closing.location - NSMaxRange(opening))))
                }
                i += 3
                continue
            }
        case .heading:
            if isMarker(i + 1), spans[i + 1].range.location == span.range.location {
                appendLineConstruct(spans[i + 1].range, to: &constructs)
                i += 2
                continue
            }
        case .blockQuote:
            var next = i + 1
            while isMarker(next),
                  spans[next].range.location >= 0,
                  NSMaxRange(spans[next].range) <= source.length,
                  source.substring(with: spans[next].range).contains(">")
            {
                appendLineConstruct(spans[next].range, to: &constructs)
                next += 1
            }
            i = next
            continue
        default:
            break
        }
        i += 1
    }
    // Hidden markers never overlap, so at most one starts or ends at a position.
    var byOpeningEnd: [Int: Int] = [:]
    var byClosingStart: [Int: Int] = [:]
    for (index, construct) in constructs.enumerated() {
        byOpeningEnd[NSMaxRange(construct.opening)] = index
        if let closing = construct.closing { byClosingStart[closing.location] = index }
    }
    return MarkdownSelectionConstructList(constructs: constructs, byOpeningEnd: byOpeningEnd, byClosingStart: byClosingStart)
}

private func blocksRevealingSyntax(_ blocks: [MarkdownBlock], spans: [MarkdownSpan]) -> Set<Int> {
    let markers = spans.filter { $0.kind == .syntaxMarker }.map(\.range)
    let exactMarkers = Set(markers)
    var merged: [NSRange] = []
    for range in markers.filter({ $0.length > 0 }).sorted(by: { $0.location < $1.location }) {
        if let last = merged.last, range.location <= NSMaxRange(last) {
            merged[merged.count - 1] = NSRange(
                location: last.location,
                length: max(NSMaxRange(last), NSMaxRange(range)) - last.location
            )
        } else {
            merged.append(range)
        }
    }
    // Disjoint marker intervals have monotone endpoints, including nested syntax.
    return Set(
        blocks.compactMap { block in
            if exactMarkers.contains(block.range) { return block.id }
            guard block.range.length > 0 else { return nil }
            var low = 0
            var high = merged.count
            while low < high {
                let mid = (low + high) / 2
                if NSMaxRange(merged[mid]) <= block.range.location {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            return low < merged.count && merged[low].location < NSMaxRange(block.range) ? block.id : nil
        }
    )
}

/// Shared indentation metric: spaces count 1, tabs count 4 (CommonMark tab stop).
func markdownIndentWidth<S: Sequence>(_ text: S) -> Int where S.Element == Character {
    text.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
}

/// Precompiled patterns shared by the source analysis and editing layers.
enum MarkdownPatterns {
    static let listMarkerBare = try! NSRegularExpression(pattern: #"^((?:[-+*])|(?:\d+[.)]))[ \t]+"#)
    static let listCheckboxToken = try! NSRegularExpression(pattern: #"^((?:[-+*])|(?:\d+[.)]))[ \t]+(\[[ xX]\])(?:[ \t]+|$)"#)
    static let checkbox = try! NSRegularExpression(pattern: #"\[[ xX]\]"#)
    static let digits = try! NSRegularExpression(pattern: #"\d+"#)

    static func firstMatch(_ regex: NSRegularExpression, in text: String, range: NSRange? = nil) -> NSRange? {
        let search = range ?? NSRange(location: 0, length: (text as NSString).length)
        let match = regex.firstMatch(in: text, options: [], range: search)
        return match?.range
    }
}

private struct ParsedAnalysis: Sendable {
    let spans: [MarkdownSpan]
    let codeRanges: [AnalysisCollector.LocatedCode]
    let imageEntries: [AnalysisCollector.LocatedImage]
    let listEntries: [AnalysisCollector.LocatedList]
    let tableRanges: [AnalysisCollector.Located]
    let thematicBreakRanges: [AnalysisCollector.Located]
    let paragraphRanges: [AnalysisCollector.Located]
}

private struct AnalysisCollector: MarkupWalker {
    struct Located: Sendable { let range: NSRange? }
    struct LocatedCode: Sendable {
        let range: NSRange?
        let language: String?; let firstLine: String
        let lineBreaks: Int
    }
    struct LocatedImage: Sendable {
        let range: NSRange?
        let destination: String?
        let alt: String
    }
    struct LocatedList: Sendable {
        let range: NSRange?
        let checkbox: Checkbox?
    }
    let locator: SourceLocator
    var codeRanges: [LocatedCode] = []
    var imageEntries: [LocatedImage] = []
    var listEntries: [LocatedList] = []
    var tableRanges: [Located] = []
    var thematicBreakRanges: [Located] = []
    var paragraphRanges: [Located] = []
    var imageDepth = 0

    init(locator: SourceLocator) { self.locator = locator }
    mutating func visitCodeBlock(_ node: Markdown.CodeBlock) {
        // Not `isNewline`: it also matches form feeds and U+2028, which do not end a line in Markdown.
        func endsLine(_ character: Character) -> Bool { character == "\n" || character == "\r\n" || character == "\r" }
        let lineBreaks = node.code.reduce(0) { $0 + (endsLine($1) ? 1 : 0) }
        codeRanges.append(LocatedCode(range: node.range.flatMap(locator.range), language: node.language,
                                      firstLine: String(node.code.prefix { !endsLine($0) }), lineBreaks: lineBreaks))
    }
    mutating func visitImage(_ node: Markdown.Image) {
        imageDepth += 1
        defer { imageDepth -= 1 }
        // Each alt text walks everything nested in the image, so without a limit deep nesting takes quadratic time.
        if imageDepth <= 20 {
            let alt = node.plainText
            imageEntries.append(LocatedImage(range: node.range.flatMap(locator.inlineRange), destination: node.source, alt: alt))
        }
        descendInto(node)
    }
    mutating func visitListItem(_ node: Markdown.ListItem) {
        listEntries.append(LocatedList(range: node.range.flatMap(locator.range), checkbox: node.checkbox))
        descendInto(node)
    }
    mutating func visitTable(_ node: Markdown.Table) { tableRanges.append(Located(range: node.range.flatMap(locator.range))) }
    mutating func visitThematicBreak(_ node: Markdown.ThematicBreak) {
        thematicBreakRanges.append(Located(range: node.range.flatMap(locator.range)))
    }
    mutating func visitParagraph(_ node: Markdown.Paragraph) {
        let range = node.range.flatMap(locator.range)
        paragraphRanges.append(Located(range: range))
        descendInto(node)
    }
}

/// Whether the last line of a fenced block is its closing fence. Indented code has no fence, so it counts as closed.
private func codeBlockIsClosed(_ range: NSRange, isFenced: Bool, codeLineBreaks: Int, nextBlockLocation: Int?, source: NSString) -> Bool {
    guard isFenced else { return true }
    if let nextBlockLocation, NSMaxRange(range) > nextBlockLocation { return false }
    let fence = source.character(at: range.location)
    var fenceRun = 0
    while range.location + fenceRun < NSMaxRange(range), source.character(at: range.location + fenceRun) == fence { fenceRun += 1 }
    let blanks: Set<unichar> = [0x20, 0x09, 0x0A, 0x0D]
    var end = NSMaxRange(range)
    while end > range.location, blanks.contains(source.character(at: end - 1)) { end -= 1 }
    var start = end
    while start > range.location, source.character(at: start - 1) == fence { start -= 1 }
    guard end - start >= fenceRun else { return false }
    // A code line can look like the closing fence. Only the line after all code lines is the real one.
    guard sourceLineBreaks(in: NSRange(location: range.location, length: start - range.location), source: source) == codeLineBreaks + 1
    else { return false }
    var lineStart = start
    while lineStart > range.location, ![0x0A, 0x0D].contains(source.character(at: lineStart - 1)) { lineStart -= 1 }
    guard lineStart > range.location else { return false }
    return (lineStart..<start).allSatisfy { blanks.contains(source.character(at: $0)) || source.character(at: $0) == 0x3E }
}

/// The end of the line at `location`, including its line break. `NSString.lineRange` also ends lines at U+2028 and U+0085,
/// which Markdown treats as text.
private func markdownLineEnd(from location: Int, in source: NSString) -> Int {
    var end = location
    while end < source.length {
        let character = source.character(at: end)
        end += 1
        if character == 0x0A { break }
        if character == 0x0D {
            if end < source.length, source.character(at: end) == 0x0A { end += 1 }
            break
        }
    }
    return end
}

private func sourceLineBreaks(in range: NSRange, source: NSString) -> Int {
    var count = 0
    var index = max(0, range.location)
    let end = min(source.length, NSMaxRange(range))
    while index < end {
        let character = source.character(at: index)
        if character == 0x0A {
            count += 1
        } else if character == 0x0D {
            count += 1
            if index + 1 < end, source.character(at: index + 1) == 0x0A { index += 1 }
        }
        index += 1
    }
    return count
}

private func codeContentRange(_ range: NSRange, isFenced: Bool, isClosed: Bool, source: NSString) -> NSRange {
    guard range.location >= 0, NSMaxRange(range) <= source.length, range.length > 0 else {
        return NSRange(location: max(0, range.location), length: 0)
    }
    func line(at location: Int) -> NSRange { source.lineRange(for: NSRange(location: location, length: 0)) }
    let openingEnd = min(markdownLineEnd(from: range.location, in: source), NSMaxRange(range))
    let openingText = source.substring(with: NSRange(location: range.location, length: openingEnd - range.location))
    guard isFenced, let fenceCharacter = openingText.first(where: { $0 == "`" || $0 == "~" }) else { return range }
    let fenceRun = openingText.drop(while: { $0 == " " || $0 == "\t" }).prefix(while: { $0 == fenceCharacter }).count
    guard fenceRun >= 3 else { return range }
    var bodyStart = openingEnd
    if bodyStart <= range.location {
        bodyStart = range.location
    } else {
        let previous = source.character(at: bodyStart - 1)
        if previous != 0x0A && previous != 0x0D { bodyStart = range.location }
    }
    var bodyEnd = NSMaxRange(range)
    if isClosed, bodyStart < bodyEnd {
        var lastStart = bodyStart
        var cursor = bodyStart
        while cursor < bodyEnd {
            let current = line(at: cursor)
            if NSMaxRange(current) >= bodyEnd {
                lastStart = current.location
                break
            }
            cursor = NSMaxRange(current)
        }
        if lastStart >= bodyStart {
            let closeLine = NSRange(location: lastStart, length: bodyEnd - lastStart)
            let closeText = source.substring(with: closeLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if closeText.prefix(while: { $0 == fenceCharacter }).count >= fenceRun
                && closeText.allSatisfy({ $0 == fenceCharacter || $0 == " " || $0 == "\t" })
            {
                bodyEnd = lastStart
            }
        }
    }
    if bodyEnd < bodyStart { bodyEnd = bodyStart }
    return NSRange(location: bodyStart, length: bodyEnd - bodyStart)
}
