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
        var unclosedCodeRanges: [NSRange] = analysis.codeBlocks.compactMap { code in
            guard !code.isClosed else { return nil }
            let range = code.range
            guard range.location >= 0, range.location < source.length, NSMaxRange(range) <= source.length else { return range }
            let lineStart = source.lineRange(for: NSRange(location: range.location, length: 0)).location
            return NSRange(location: lineStart, length: max(0, NSMaxRange(range) - lineStart))
        }
        unclosedCodeRanges.sort { $0.location < $1.location }
        var mergedUnclosed: [NSRange] = []
        for range in unclosedCodeRanges where range.length > 0 {
            if let last = mergedUnclosed.last, range.location <= NSMaxRange(last) {
                if NSMaxRange(range) > NSMaxRange(last) {
                    mergedUnclosed[mergedUnclosed.count - 1] = NSRange(location: last.location, length: NSMaxRange(range) - last.location)
                }
            } else {
                mergedUnclosed.append(range)
            }
        }
        unclosedCodeRanges = mergedUnclosed
        func inUnclosedCode(_ range: NSRange) -> Bool {
            guard range.length > 0, !unclosedCodeRanges.isEmpty else { return false }
            var low = 0
            var high = unclosedCodeRanges.count
            while low < high {
                let mid = (low + high) / 2
                if NSMaxRange(unclosedCodeRanges[mid]) <= range.location {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            return low < unclosedCodeRanges.count && unclosedCodeRanges[low].location < NSMaxRange(range)
        }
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
        if !unclosedCodeRanges.isEmpty {
            hidden.removeAll { inUnclosedCode($0) }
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
            for (index, code) in analysis.codeBlocks.enumerated() where code.isClosed && !editing(code.range) {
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
        if !unclosedCodeRanges.isEmpty {
            substitutions.removeAll { inUnclosedCode($0.0) }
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
        for item in analysis.listItems where !active(item.range) && !editing(item.range) && !revealAll && !inUnclosedCode(item.markerRange) {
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
        return mappedDisplayRange(range, includeBoundaryHidden: true)
    }

    /// Maps a nonempty display selection to source. Hidden syntax at either edge is
    /// added only when the whole construct it delimits is selected; syntax strictly
    /// inside the selection is retained.
    public func sourceRange(forSelection displayRange: NSRange) -> NSRange? {
        let displayLength = (string as NSString).length
        guard displayRange.length > 0, displayRange.location >= 0, displayRange.location <= displayLength,
            displayRange.length <= displayLength - displayRange.location
        else { return nil }
        let sourceLength = (analysis.source as NSString).length
        if displayRange.location == 0 && NSMaxRange(displayRange) == displayLength {
            return NSRange(location: 0, length: sourceLength)
        }
        guard let narrow = mappedDisplayRange(displayRange, includeBoundaryHidden: false) else { return nil }
        let list = analysis.selectionConstructs
        var start = narrow.location
        var finish = NSMaxRange(narrow)
        func contentSelected(_ construct: MarkdownSelectionConstruct) -> Bool {
            start <= construct.content.location && NSMaxRange(construct.content) <= finish
        }
        func include(_ index: Int) -> Bool {
            let construct = list.constructs[index]
            let newStart = min(start, construct.opening.location)
            let newFinish = construct.closing.map { max(finish, NSMaxRange($0)) }
                ?? max(finish, NSMaxRange(construct.content))
            guard newStart != start || newFinish != finish else { return false }
            start = newStart
            finish = newFinish
            return true
        }
        while true {
            var progressed = false
            if let index = list.byOpeningEnd[start] {
                let construct = list.constructs[index]
                if isHiddenSyntax(construct.opening), contentSelected(construct), include(index) {
                    progressed = true
                }
            }
            if let index = list.byClosingStart[finish] {
                let construct = list.constructs[index]
                if let closing = construct.closing, isHiddenSyntax(closing), contentSelected(construct), include(index) {
                    progressed = true
                }
            }
            if !progressed { break }
        }
        guard start <= finish, finish <= sourceLength else { return nil }
        return NSRange(location: start, length: finish - start)
    }

    private func mappedDisplayRange(_ range: NSRange, includeBoundaryHidden: Bool) -> NSRange? {
        let hits = overlappingSegments(range, coordinate: .display).filter { segment in
            if segment.kind == .hidden {
                let position = segment.displayRange.location
                return includeBoundaryHidden
                    ? position >= range.location && position <= NSMaxRange(range)
                    : position > range.location && position < NSMaxRange(range)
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

    private func isHiddenSyntax(_ range: NSRange) -> Bool {
        guard range.length > 0 else { return false }
        var low = 0
        var high = segments.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(segments[mid].sourceRange) <= range.location {
                low = mid + 1
            } else {
                high = mid
            }
        }
        guard low < segments.count else { return false }
        let segment = segments[low]
        return segment.kind == .hidden && segment.sourceRange.location <= range.location
            && NSMaxRange(segment.sourceRange) >= NSMaxRange(range)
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
