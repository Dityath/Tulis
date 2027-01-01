import Foundation

public enum MarkdownProjectionAffinity: Equatable, Sendable { case leading, trailing }

public enum MarkdownAttachment: Equatable, Sendable {
    case task(itemID: Int, checked: Bool)
    case image(imageID: Int)
    case table(tableID: Int)
    case code(codeID: Int)
    case thematicBreak
}

public struct MarkdownProjectionSegment: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text, hidden
        case attachment(MarkdownAttachment)
        case listPrefix
    }
    public let sourceRange: NSRange
    public let displayRange: NSRange
    public let kind: Kind
    public let identity: Int
}

/// A length-preserving source-to-display description. `string` is presentation only;
/// callers must retain and edit the analysis source.
public struct MarkdownProjection: Sendable {
    public let analysis: MarkdownAnalysis
    public let selection: NSRange
    public let revealAll: Bool
    public let renderImages: Bool
    public let renderTables: Bool
    public let renderedImageRanges: [NSRange]?
    public let renderedTableRanges: [NSRange]?
    public let forcedRenderedTableRanges: [NSRange]
    public let string: String
    public let segments: [MarkdownProjectionSegment]

    public init(
        analysis: MarkdownAnalysis,
        selection: NSRange,
        revealAll: Bool = false,
        renderImages: Bool = true,
        renderTables: Bool = true,
        renderedImageRanges: [NSRange]? = nil,
        renderedTableRanges: [NSRange]? = nil,
        forcedRenderedTableRanges: [NSRange] = [],
        explicitBlockEditing: Bool = false,
        editingBlockRange: NSRange? = nil
    ) {
        self.analysis = analysis
        self.selection = selection
        self.revealAll = revealAll
        self.renderImages = renderImages
        self.renderTables = renderTables
        self.renderedImageRanges = renderedImageRanges
        self.renderedTableRanges = renderedTableRanges
        self.forcedRenderedTableRanges = forcedRenderedTableRanges
        let source = analysis.source as NSString
        let selectionLocation = min(max(0, selection.location), source.length)
        let validSelection = selection.location >= 0 && selection.length >= 0 && selection.location <= source.length
        let safeSelection = validSelection
            ? NSRange(location: selectionLocation, length: min(selection.length, source.length - selectionLocation))
            : NSRange(location: selectionLocation, length: 0)
        let allowedImageRanges = renderedImageRanges.map { Set($0) }
        let allowedTableRanges = renderedTableRanges.map { Set($0) }
        let forcedTableRanges = Set(forcedRenderedTableRanges)
        func active(_ range: NSRange) -> Bool {
            if safeSelection.length > 0 { return NSIntersectionRange(range, safeSelection).length > 0 }
            return safeSelection.location >= range.location && safeSelection.location <= NSMaxRange(range)
        }
        func allowed(_ range: NSRange, _ allowlist: Set<NSRange>?) -> Bool {
            guard let allowlist else { return true }
            return allowlist.contains(range)
        }
        func editing(_ range: NSRange) -> Bool {
            guard let editingBlockRange else { return false }
            return NSIntersectionRange(range, editingBlockRange).length > 0
                || (editingBlockRange.length == 0 && range.location == editingBlockRange.location)
        }
        func renderedBlock(_ range: NSRange) -> Bool {
            explicitBlockEditing ? !editing(range) : !active(range)
        }
        var hidden: [NSRange] = []
        if !revealAll {
            // Merge active block ranges into sorted disjoint intervals, then binary search per span.
            let activeRanges = analysis.blocks.map(\.range).filter { active($0) }
            let exactRanges = Set(activeRanges)
            var merged: [NSRange] = []
            for r in activeRanges.filter({ $0.length > 0 }).sorted(by: { $0.location < $1.location }) {
                if let last = merged.last, r.location <= NSMaxRange(last) {
                    if NSMaxRange(r) > NSMaxRange(last) {
                        merged[merged.count - 1] = NSRange(location: last.location, length: NSMaxRange(r) - last.location)
                    }
                } else {
                    merged.append(r)
                }
            }
            let coversAll = merged.count == 1 && merged[0].location <= 0 && NSMaxRange(merged[0]) >= source.length
            func spanIsActive(_ span: NSRange) -> Bool {
                if span.length > 0 {
                    var low = 0
                    var high = merged.count
                    while low < high {
                        let mid = (low + high) / 2
                        if NSMaxRange(merged[mid]) <= span.location {
                            low = mid + 1
                        } else {
                            high = mid
                        }
                    }
                    if low < merged.count && merged[low].location < NSMaxRange(span) { return true }
                }
                return exactRanges.contains(span)
            }
            // Reveal delimiters whenever selection/caret is inside the syntax construct.
            if !coversAll
                || analysis.spans.contains(where: {
                    $0.kind == .syntaxMarker && ($0.range.location < 0 || NSMaxRange($0.range) > source.length)
                })
            {
                hidden = analysis.spans.filter { $0.kind == .syntaxMarker && !spanIsActive($0.range) }.map(\.range)
            }
        }
        if !revealAll {
            if renderImages {
                for image in analysis.images where allowed(image.range, allowedImageRanges) && renderedBlock(image.range) {
                    hidden.append(image.range)
                }
            }
        }
        // Tables remain a single attachment while editing elsewhere; source is revealed on selection.
        var substitutions: [(NSRange, MarkdownAttachment)] = []
        if renderImages {
            for (i, image) in analysis.images.enumerated()
            where allowed(image.range, allowedImageRanges) && renderedBlock(image.range) && !revealAll {
                substitutions.append((image.range, .image(imageID: i)))
            }
        }
        if renderTables {
            for (i, table) in analysis.tables.enumerated()
            where allowed(table.range, allowedTableRanges) && (renderedBlock(table.range) || forcedTableRanges.contains(table.range))
                && !revealAll
            {
                substitutions.append((table.range, .table(tableID: i)))
            }
        }
        if explicitBlockEditing && !revealAll {
            for (index, code) in analysis.codeBlocks.enumerated() where !editing(code.range) {
                substitutions.append((code.range, .code(codeID: index)))
            }
        }
        // Keep the complete source visible until Done, even while temporarily invalid.
        if let editingBlockRange {
            hidden.removeAll { NSIntersectionRange($0, editingBlockRange).length > 0 }
        }
        for range in analysis.thematicBreaks where !active(range) && !editing(range) && !revealAll {
            substitutions.append((range, .thematicBreak))
        }
        for item in analysis.listItems where item.checkboxRange != nil && !active(item.range) && !editing(item.range) && !revealAll {
            substitutions.append((item.checkboxRange!, .task(itemID: item.id, checked: item.checkbox == .checked)))
        }
        substitutions.sort { $0.0.location < $1.0.location }
        // Drop hidden syntax covered by a rendered attachment using a sorted sweep.
        hidden.sort { $0.location < $1.location }
        let exclusions = substitutions.map(\.0).sorted { $0.location < $1.location }
        var filteredHidden: [NSRange] = []
        var exclusionIndex = 0
        for h in hidden {
            while exclusionIndex < exclusions.count && NSMaxRange(exclusions[exclusionIndex]) <= h.location { exclusionIndex += 1 }
            if exclusionIndex == exclusions.count || NSIntersectionRange(h, exclusions[exclusionIndex]).length == 0 {
                filteredHidden.append(h)
            }
        }
        hidden = filteredHidden
        var output = ""
        var result: [MarkdownProjectionSegment] = []
        var cursor = 0
        var displayOffset = 0
        var identity = 0
        func append(_ sourceRange: NSRange, _ text: String, _ kind: MarkdownProjectionSegment.Kind) {
            let length = (text as NSString).length
            result.append(
                MarkdownProjectionSegment(
                    sourceRange: sourceRange, displayRange: NSRange(location: displayOffset, length: length), kind: kind, identity: identity
                )
            )
            output += text
            displayOffset += length
            identity += 1
        }
        // Build non-overlapping events. A hidden region disappears; an attachment becomes U+FFFC.
        var events: [(NSRange, MarkdownProjectionSegment.Kind, String)] = []
        for h in hidden { events.append((h, .hidden, "")) }
        for (r, a) in substitutions { events.append((r, .attachment(a), "\u{FFFC}")) }
        // List marker replacement keeps a readable bullet/number and nesting indentation.
        for item in analysis.listItems where !active(item.range) && !editing(item.range) && !revealAll {
            let visual = String(repeating: " ", count: item.depth * 2) + item.marker
            events.append((item.markerRange, .listPrefix, visual))
        }
        events.sort { $0.0.location == $1.0.location ? $0.0.length > $1.0.length : $0.0.location < $1.0.location }
        for (range, kind, replacement) in events {
            guard range.location >= cursor, NSMaxRange(range) <= source.length,
                range.length > 0
            else { continue }
            if range.location > cursor {
                let r = NSRange(location: cursor, length: range.location - cursor)
                append(r, source.substring(with: r), .text)
            }
            append(range, replacement, kind)
            cursor = NSMaxRange(range)
        }
        if cursor < source.length {
            let r = NSRange(location: cursor, length: source.length - cursor)
            append(r, source.substring(with: r), .text)
        }
        self.string = output
        self.segments = result
    }

    /// Hidden source positions map to their display boundary: leading chooses the
    /// boundary before the hidden region, trailing the boundary after it. Positions
    /// inside a one-character attachment map to its complete source range.
    /// Maps a display range back to canonical source. A nonempty selection includes
    /// hidden syntax at either selected edge and syntax crossed inside the selection;
    /// a caret remains zero-length and uses `affinity` at a hidden boundary.
    public func sourceRange(forDisplayRange range: NSRange, affinity: MarkdownProjectionAffinity = .leading) -> NSRange? {
        let displayLength = (string as NSString).length
        guard range.location >= 0, range.length >= 0, range.location <= displayLength,
            range.length <= displayLength - range.location
        else { return nil }
        if string.isEmpty { return NSRange(location: 0, length: 0) }
        if range.length == 0 { return sourceCaret(forDisplayOffset: range.location, affinity: affinity) }
        let hits = overlappingSegments(range, coordinate: .display).filter { segment in
            if segment.kind == .hidden {
                let position = segment.displayRange.location
                return position >= range.location && position <= NSMaxRange(range)
            }
            return NSIntersectionRange(range, segment.displayRange).length > 0
        }
        guard !hits.isEmpty else { return nil }
        let mapped = hits.map { segment -> NSRange in
            switch segment.kind {
            case .hidden, .attachment: return segment.sourceRange
            case .text where segment.sourceRange.length == segment.displayRange.length,
                .listPrefix where segment.sourceRange.length == segment.displayRange.length:
                let overlap = NSIntersectionRange(range, segment.displayRange)
                return NSRange(
                    location: segment.sourceRange.location + max(0, overlap.location - segment.displayRange.location),
                    length: overlap.length)
            default: return segment.sourceRange
            }
        }
        let start = mapped.min(by: { $0.location < $1.location })!.location
        let finish = NSMaxRange(mapped.max(by: { NSMaxRange($0) < NSMaxRange($1) })!)
        return NSRange(location: start, length: max(0, finish - start))
    }

    /// Maps a nonempty display selection to source. Hidden syntax at either edge is
    /// added only when the whole construct it delimits is selected; syntax strictly
    /// inside the selection is retained.
    public func sourceRange(forSelection displayRange: NSRange) -> NSRange? {
        let displayLength = (string as NSString).length
        guard displayRange.length > 0, displayRange.location >= 0, displayRange.location <= displayLength,
            displayRange.length <= displayLength - displayRange.location
        else { return nil }
        guard let narrow = narrowSelectionSourceRange(displayRange) else { return nil }
        if displayRange.location == 0 && NSMaxRange(displayRange) == displayLength {
            return NSRange(location: 0, length: (analysis.source as NSString).length)
        }
        let hiddenSegments = mergedIntervals(segments.filter { $0.kind == .hidden }.map(\.sourceRange))
        let markers = selectionConstructs()
        let sourceLength = (analysis.source as NSString).length
        func isActive(_ construct: SelectionConstruct) -> Bool {
            overlapsAny(construct.opening, in: hiddenSegments)
                || overlapsAny(construct.rawOpening, in: hiddenSegments)
                || construct.closing.map { overlapsAny($0, in: hiddenSegments) } ?? false
                || overlapsAny(construct.rawClosing, in: hiddenSegments)
        }
        let active = markers.constructs.map(isActive)

        struct Candidate {
            let range: NSRange
            let construct: Int?
        }
        var left: [Int: [Candidate]] = [:]
        var right: [Int: [Candidate]] = [:]
        func add(_ range: NSRange, _ construct: Int?) {
            left[NSMaxRange(range), default: []].append(Candidate(range: range, construct: construct))
            right[range.location, default: []].append(Candidate(range: range, construct: construct))
        }
        for (index, construct) in markers.constructs.enumerated() where active[index] {
            add(construct.opening, index)
            if let closing = construct.closing { add(closing, index) }
        }
        let supportedRanges = mergedIntervals(markers.supportedRanges)
        for hidden in hiddenSegments where !overlapsAny(hidden, in: supportedRanges) && hidden.length > 0 {
            add(hidden, nil)
        }

        var start = narrow.location
        var finish = NSMaxRange(narrow)
        func snapOutward() {
            var changed = true
            while changed {
                changed = false
                for (index, construct) in markers.constructs.enumerated() where active[index] {
                    for marker in [construct.opening, construct.closing].compactMap({ $0 }) {
                        if marker.location < start && start < NSMaxRange(marker) {
                            start = marker.location
                            changed = true
                        }
                        if marker.location < finish && finish < NSMaxRange(marker) {
                            finish = NSMaxRange(marker)
                            changed = true
                        }
                    }
                }
                for hidden in hiddenSegments {
                    if hidden.location < start && start < NSMaxRange(hidden) {
                        start = hidden.location
                        changed = true
                    }
                    if hidden.location < finish && finish < NSMaxRange(hidden) {
                        finish = NSMaxRange(hidden)
                        changed = true
                    }
                }
            }
        }
        snapOutward()
        var included = Set<Int>()
        func contentSelected(_ construct: SelectionConstruct) -> Bool {
            start <= construct.content.location && NSMaxRange(construct.content) <= finish
        }
        func include(_ candidate: Candidate) -> Bool {
            guard let index = candidate.construct, markers.constructs.indices.contains(index) else { return false }
            let construct = markers.constructs[index]
            guard !included.contains(index), contentSelected(construct) else { return false }
            included.insert(index)
            let newStart = min(start, construct.opening.location)
            let newFinish = construct.closing.map { max(finish, NSMaxRange($0)) } ?? max(finish, NSMaxRange(construct.opening))
            guard newStart != start || newFinish != finish else { return false }
            start = newStart
            finish = newFinish
            return true
        }

        while true {
            var progressed = false
            while let candidate = left[start]?.filter({ $0.construct.map { !included.contains($0) } ?? true })
                .max(by: { $0.range.location < $1.range.location })
            {
                guard include(candidate) else { break }
                progressed = true
            }
            while let candidate = right[finish]?.filter({ $0.construct.map { !included.contains($0) } ?? true })
                .min(by: { NSMaxRange($0.range) < NSMaxRange($1.range) })
            {
                guard include(candidate) else { break }
                progressed = true
            }
            if !progressed { break }
        }
        guard start <= finish, finish <= sourceLength else { return nil }
        return NSRange(location: start, length: finish - start)
    }

    private struct SelectionConstruct {
        let opening: NSRange
        let closing: NSRange?
        let content: NSRange
        let rawOpening: NSRange
        let rawClosing: NSRange
    }

    private struct SelectionConstructs {
        var constructs: [SelectionConstruct] = []
        var supportedRanges: [NSRange] = []
    }

    private func narrowSelectionSourceRange(_ displayRange: NSRange) -> NSRange? {
        let hits = overlappingSegments(displayRange, coordinate: .display).filter { segment in
            if segment.kind == .hidden {
                let position = segment.displayRange.location
                return position > displayRange.location && position < NSMaxRange(displayRange)
            }
            return NSIntersectionRange(displayRange, segment.displayRange).length > 0
        }
        guard !hits.isEmpty else { return nil }
        let mapped = hits.map { segment -> NSRange in
            switch segment.kind {
            case .hidden, .attachment: return segment.sourceRange
            case .text where segment.sourceRange.length == segment.displayRange.length,
                .listPrefix where segment.sourceRange.length == segment.displayRange.length:
                let overlap = NSIntersectionRange(displayRange, segment.displayRange)
                return NSRange(
                    location: segment.sourceRange.location + max(0, overlap.location - segment.displayRange.location),
                    length: overlap.length)
            default: return segment.sourceRange
            }
        }
        let start = mapped.min(by: { $0.location < $1.location })!.location
        let finish = NSMaxRange(mapped.max(by: { NSMaxRange($0) < NSMaxRange($1) })!)
        return NSRange(location: start, length: max(0, finish - start))
    }

    private struct DelimiterRunKey: Hashable {
        let character: unichar
        let start: Int
        let end: Int
    }

    private struct RawInlineMarker {
        let kind: MarkdownSpan.Kind
        let range: NSRange
        let order: Int
        let openingWidth: Int
        let closingWidth: Int
        let opening: NSRange
        let closing: NSRange
        let character: unichar?
    }

    private func selectionConstructs() -> SelectionConstructs {
        let source = analysis.source as NSString
        let spans = analysis.spans
        var result = SelectionConstructs()
        var raw: [RawInlineMarker] = []
        var i = 0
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
        func addLineConstruct(_ marker: NSRange) {
            result.supportedRanges.append(marker)
            result.constructs.append(
                SelectionConstruct(
                    opening: marker, closing: nil, content: lineContent(after: marker),
                    rawOpening: marker, rawClosing: NSRange(location: marker.location, length: 0)))
        }
        while i < spans.count {
            let span = spans[i]
            switch span.kind {
            case .strong, .emphasis, .strikethrough, .inlineCode, .link:
                if isMarker(i + 1), isMarker(i + 2) {
                    let first = spans[i + 1].range
                    let second = spans[i + 2].range
                    result.supportedRanges.append(first)
                    result.supportedRanges.append(second)
                    let character: unichar? = span.kind == .link ? nil
                        : (first.location >= 0 && first.location < source.length ? source.character(at: first.location) : nil)
                    raw.append(
                        RawInlineMarker(
                            kind: span.kind, range: span.range, order: raw.count,
                            openingWidth: first.length, closingWidth: second.length,
                            opening: first, closing: second, character: character))
                    i += 3
                    continue
                }
            case .heading:
                if isMarker(i + 1), spans[i + 1].range.location == span.range.location {
                    addLineConstruct(spans[i + 1].range)
                    i += 2
                    continue
                }
            case .blockQuote:
                var next = i + 1
                while isMarker(next) {
                    addLineConstruct(spans[next].range)
                    next += 1
                }
                i = next
                continue
            default:
                break
            }
            i += 1
        }

        var openingRuns: [Int: DelimiterRunKey] = [:]
        var closingRuns: [Int: DelimiterRunKey] = [:]
        for (index, item) in raw.enumerated() where item.kind != .link {
            guard let character = item.character,
                item.range.location >= 0, NSMaxRange(item.range) <= source.length, item.range.length > 0
            else { continue }
            let openIndex = item.range.location
            guard openIndex < source.length, source.character(at: openIndex) == character else { continue }
            var openStart = openIndex
            while openStart > 0 && source.character(at: openStart - 1) == character { openStart -= 1 }
            var openEnd = openIndex
            while openEnd < source.length && source.character(at: openEnd) == character { openEnd += 1 }
            let closeIndex = NSMaxRange(item.range) - 1
            guard closeIndex >= 0, closeIndex < source.length, source.character(at: closeIndex) == character else { continue }
            var closeStart = closeIndex
            while closeStart > 0 && source.character(at: closeStart - 1) == character { closeStart -= 1 }
            var closeEnd = closeIndex + 1
            while closeEnd < source.length && source.character(at: closeEnd) == character { closeEnd += 1 }
            guard openEnd > openStart, closeEnd > closeStart else { continue }
            openingRuns[index] = DelimiterRunKey(character: character, start: openStart, end: openEnd)
            closingRuns[index] = DelimiterRunKey(character: character, start: closeStart, end: closeEnd)
        }

        var openingAllocated: [Int: NSRange] = [:]
        var closingAllocated: [Int: NSRange] = [:]
        var openGroups: [DelimiterRunKey: [Int]] = [:]
        for (index, key) in openingRuns { openGroups[key, default: []].append(index) }
        for (key, indices) in openGroups {
            let sorted = indices.sorted { lhs, rhs in
                let l = raw[lhs], r = raw[rhs]
                if l.range.length != r.range.length { return l.range.length > r.range.length }
                return l.order < r.order
            }
            var cursor = key.start
            for index in sorted {
                let width = min(raw[index].openingWidth, max(0, key.end - cursor))
                let range = NSRange(location: cursor, length: width)
                openingAllocated[index] = range
                cursor += width
            }
        }
        var closeGroups: [DelimiterRunKey: [Int]] = [:]
        for (index, key) in closingRuns { closeGroups[key, default: []].append(index) }
        for (key, indices) in closeGroups {
            let sorted = indices.sorted { lhs, rhs in
                let l = raw[lhs], r = raw[rhs]
                if l.range.length != r.range.length { return l.range.length < r.range.length }
                return l.order > r.order
            }
            var cursor = key.start
            for index in sorted {
                let width = min(raw[index].closingWidth, max(0, key.end - cursor))
                let range = NSRange(location: cursor, length: width)
                closingAllocated[index] = range
                cursor += width
            }
        }
        for (index, item) in raw.enumerated() {
            let opening: NSRange
            let closing: NSRange
            if item.kind == .link {
                opening = item.opening
                closing = item.closing
            } else {
                guard let open = openingAllocated[index], let close = closingAllocated[index] else { continue }
                opening = open
                closing = close
            }
            guard opening.length > 0, closing.length > 0, NSMaxRange(opening) <= closing.location else { continue }
            let content = NSRange(location: NSMaxRange(opening), length: closing.location - NSMaxRange(opening))
            result.constructs.append(
                SelectionConstruct(
                    opening: opening, closing: closing, content: content,
                    rawOpening: item.opening, rawClosing: item.closing))
        }
        return result
    }

    private func mergedIntervals(_ ranges: [NSRange]) -> [NSRange] {
        var merged: [NSRange] = []
        for range in ranges.filter({ $0.length > 0 }).sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, range.location <= NSMaxRange(last) {
                if NSMaxRange(range) > NSMaxRange(last) {
                    merged[merged.count - 1] = NSRange(location: last.location, length: NSMaxRange(range) - last.location)
                }
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private func overlapsAny(_ range: NSRange, in sorted: [NSRange]) -> Bool {
        guard range.length > 0, !sorted.isEmpty else { return false }
        var low = 0
        var high = sorted.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(sorted[mid]) <= range.location {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low < sorted.count && sorted[low].location < NSMaxRange(range)
    }

    private func sourceCaret(forDisplayOffset offset: Int, affinity: MarkdownProjectionAffinity) -> NSRange? {
        let candidates = boundarySegments(at: offset, coordinate: .display)
        let hiddenAtBoundary = candidates.filter { $0.kind == .hidden && $0.displayRange.location == offset }
        if let hidden = affinity == .leading ? hiddenAtBoundary.first : hiddenAtBoundary.last {
            return NSRange(location: affinity == .leading ? hidden.sourceRange.location : NSMaxRange(hidden.sourceRange), length: 0)
        }
        guard !candidates.isEmpty else { return nil }
        let segment = affinity == .leading ? candidates.first! : candidates.last!
        let sourceOffset: Int
        switch segment.kind {
        case .hidden: sourceOffset = affinity == .leading ? segment.sourceRange.location : NSMaxRange(segment.sourceRange)
        case .attachment:
            sourceOffset = offset <= segment.displayRange.location ? segment.sourceRange.location : NSMaxRange(segment.sourceRange)
        case .listPrefix:
            sourceOffset = prefixOffset(offset, from: segment.displayRange, to: segment.sourceRange)
        case .text:
            sourceOffset = segment.sourceRange.location + min(segment.sourceRange.length, max(0, offset - segment.displayRange.location))
        }
        return NSRange(location: sourceOffset, length: 0)
    }

    /// Maps source to display. A caret inside hidden syntax remains zero-length at
    /// its displayed boundary; nonempty selections retain their visible extent.
    public func displayRange(forSourceRange range: NSRange, affinity: MarkdownProjectionAffinity = .leading) -> NSRange? {
        let sourceLength = (analysis.source as NSString).length
        guard range.location >= 0, range.length >= 0, range.location <= sourceLength,
            range.length <= sourceLength - range.location
        else { return nil }
        if sourceLength == 0 { return NSRange(location: 0, length: 0) }
        if range.length == 0 { return displayCaret(forSourceOffset: range.location, affinity: affinity) }
        let hits = overlappingSegments(range, coordinate: .source).filter { segment in
            if segment.kind == .hidden {
                let position = segment.sourceRange.location
                return NSIntersectionRange(range, segment.sourceRange).length > 0 || position == range.location
                    || position == NSMaxRange(range)
            }
            return NSIntersectionRange(range, segment.sourceRange).length > 0
        }
        guard !hits.isEmpty else { return nil }
        func mapped(_ segment: MarkdownProjectionSegment, at sourceOffset: Int, end: Bool) -> Int {
            switch segment.kind {
            case .hidden: return affinity == .leading ? segment.displayRange.location : NSMaxRange(segment.displayRange)
            case .attachment: return end ? NSMaxRange(segment.displayRange) : segment.displayRange.location
            case .text where segment.sourceRange.length == segment.displayRange.length,
                .listPrefix where segment.sourceRange.length == segment.displayRange.length:
                return segment.displayRange.location + max(0, min(segment.displayRange.length, sourceOffset - segment.sourceRange.location))
            default: return end ? NSMaxRange(segment.displayRange) : segment.displayRange.location
            }
        }
        let startHit = hits.first!
        let endHit = hits.last!
        let start = mapped(startHit, at: max(range.location, startHit.sourceRange.location), end: false)
        let finish = mapped(endHit, at: min(NSMaxRange(range), NSMaxRange(endHit.sourceRange)), end: true)
        return NSRange(location: min(start, finish), length: abs(finish - start))
    }

    private func displayCaret(forSourceOffset offset: Int, affinity: MarkdownProjectionAffinity) -> NSRange? {
        let candidates = boundarySegments(at: offset, coordinate: .source)
        let hiddenAtPosition = candidates.filter {
            $0.kind == .hidden && offset >= $0.sourceRange.location && offset <= NSMaxRange($0.sourceRange)
        }
        if let hidden = affinity == .leading ? hiddenAtPosition.first : hiddenAtPosition.last {
            return NSRange(location: affinity == .leading ? hidden.displayRange.location : NSMaxRange(hidden.displayRange), length: 0)
        }
        guard !candidates.isEmpty else { return nil }
        let segment = affinity == .leading ? candidates.first! : candidates.last!
        let displayOffset: Int
        switch segment.kind {
        case .hidden: displayOffset = segment.displayRange.location
        case .attachment:
            displayOffset = offset <= segment.sourceRange.location ? segment.displayRange.location : NSMaxRange(segment.displayRange)
        case .listPrefix:
            displayOffset = prefixOffset(offset, from: segment.sourceRange, to: segment.displayRange)
        case .text:
            displayOffset = segment.displayRange.location + min(segment.displayRange.length, max(0, offset - segment.sourceRange.location))
        }
        return NSRange(location: displayOffset, length: 0)
    }

    /// Only the indentation differs between both forms of a list prefix, so the marker aligns at the end.
    private func prefixOffset(_ offset: Int, from: NSRange, to: NSRange) -> Int {
        if offset <= from.location { return to.location }
        return max(to.location, NSMaxRange(to) - max(0, NSMaxRange(from) - offset))
    }

    private enum Coordinate { case source, display }

    /// Finds only segments intersecting a range by binary searching the monotone
    /// segment endpoints, then walking the local overlap window.
    private func overlappingSegments(_ range: NSRange, coordinate: Coordinate) -> [MarkdownProjectionSegment] {
        var low = 0
        var high = segments.count
        while low < high {
            let mid = (low + high) / 2
            let bounds = segmentRange(segments[mid], coordinate)
            if NSMaxRange(bounds) < range.location {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var result: [MarkdownProjectionSegment] = []
        var index = low
        while index < segments.count {
            let segment = segments[index]
            let bounds = segmentRange(segment, coordinate)
            if bounds.location > NSMaxRange(range) { break }
            result.append(segment)
            index += 1
        }
        return result
    }

    /// Finds segments touching a caret, including zero-width hidden syntax at the
    /// same boundary. The scan is limited to the coincident boundary group.
    private func boundarySegments(at offset: Int, coordinate: Coordinate) -> [MarkdownProjectionSegment] {
        var low = 0
        var high = segments.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(segmentRange(segments[mid], coordinate)) < offset {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var result: [MarkdownProjectionSegment] = []
        var index = low
        while index < segments.count {
            let segment = segments[index]
            let bounds = segmentRange(segment, coordinate)
            if bounds.location > offset { break }
            if offset >= bounds.location && offset <= NSMaxRange(bounds) { result.append(segment) }
            index += 1
        }
        return result
    }

    private func segmentRange(_ segment: MarkdownProjectionSegment, _ coordinate: Coordinate) -> NSRange {
        coordinate == .source ? segment.sourceRange : segment.displayRange
    }
}
