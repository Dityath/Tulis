import AppKit

extension NSTextStorage {
    /// Above this many changed lines a full line diff is cheaper than replacing
    /// the middle, because it keeps unchanged lines and their attachments in place.
    private static let maxDirectLineReplacement = 64

    /// Makes the storage equal to `target` while editing only the lines and attribute
    /// runs that differ. TextKit 2 keeps layout fragments and attachment views for
    /// everything untouched, so unchanged content neither flickers nor scrolls.
    func applyIncrementally(_ target: NSAttributedString) {
        let oldText = string as NSString
        let newText = target.string as NSString

        // A keystroke changes one line, so trimming the common prefix and suffix
        // reduces the edit to a single delete/insert pair. Comparing UTF-16 code
        // units avoids materializing and normalizing thousands of line strings.
        let (prefix, suffix) = Self.commonEdges(old: oldText, new: newText)

        // Attribute-only refreshes (selection changes) keep the source unchanged;
        // there is nothing to splice, only attributes to compare.
        let textUnchanged = prefix == oldText.length && prefix == newText.length
        let oldStart = textUnchanged ? oldText.length : Self.lineStart(in: oldText, at: prefix)
        let newStart = textUnchanged ? newText.length : Self.lineStart(in: newText, at: prefix)
        // Expand the old change to whole lines, then move the new boundary by the
        // same delta. The common suffix is identical in both strings, so a shared
        // shift keeps `old[oldEnd...] == new[newEnd...]`. Computing each end from
        // its own line ends would drop text the new string still contains whenever
        // the two lengths differ (for example when a heading marker disappears).
        let oldEnd = textUnchanged ? oldText.length : Self.lineEnd(in: oldText, upTo: oldText.length - suffix)
        let newEnd = textUnchanged
            ? newText.length
            : min(newText.length, max(newStart, oldEnd + newText.length - oldText.length))
        let oldMiddle = NSRange(location: oldStart, length: max(0, oldEnd - oldStart))
        let newMiddle = NSRange(location: newStart, length: max(0, newEnd - newStart))
        let removedCount = Self.lineCount(in: oldText, range: oldMiddle)
        let insertedCount = Self.lineCount(in: newText, range: newMiddle)
        let directReplacement = removedCount <= Self.maxDirectLineReplacement
            && insertedCount <= Self.maxDirectLineReplacement

        var difference: CollectionDifference<String>?
        var oldLines: [NSRange] = []
        var newLines: [NSRange] = []
        if !directReplacement {
            // Wide multi-line edits fall back to the line diff, which keeps
            // unchanged lines and their attachments in place.
            oldLines = Self.lineRanges(in: oldText)
            newLines = Self.lineRanges(in: newText)
            let oldKeys = oldLines.map { oldText.substring(with: $0) }
            let newKeys = newLines.map { newText.substring(with: $0) }
            difference = newKeys.difference(from: oldKeys)
        }

        beginEditing()
        if directReplacement {
            // The changed lines are contiguous, so one range edit per side is
            // enough; lines outside the range keep their attachment objects.
            if oldMiddle.length > 0 {
                deleteCharacters(in: oldMiddle)
            }
            if newMiddle.length > 0 {
                insert(target.attributedSubstring(from: newMiddle), at: newMiddle.location)
            }
        } else if let difference {
            // Removals first, from the end so earlier ranges stay valid; afterwards the
            // storage holds only the kept lines, in order. Ascending insertions then land
            // at their final locations because every preceding line is already present.
            for change in difference.removals.reversed() {
                guard case .remove(let offset, _, _) = change else { continue }
                deleteCharacters(in: oldLines[offset])
            }
            for change in difference.insertions {
                guard case .insert(let offset, _, _) = change else { continue }
                let range = newLines[offset]
                insert(target.attributedSubstring(from: range), at: range.location)
            }
        }
        syncAttributes(with: target)
        endEditing()
    }

    /// Lengths of the common leading and trailing UTF-16 unit runs.
    private static func commonEdges(old: NSString, new: NSString) -> (Int, Int) {
        let oldLength = old.length
        let newLength = new.length
        guard oldLength > 0, newLength > 0 else { return (0, 0) }
        var oldUnits = [unichar](repeating: 0, count: oldLength)
        var newUnits = [unichar](repeating: 0, count: newLength)
        old.getCharacters(&oldUnits, range: NSRange(location: 0, length: oldLength))
        new.getCharacters(&newUnits, range: NSRange(location: 0, length: newLength))

        let limit = min(oldLength, newLength)
        var prefix = 0
        oldUnits.withUnsafeBufferPointer { oldBuffer in
            newUnits.withUnsafeBufferPointer { newBuffer in
                while prefix < limit, oldBuffer[prefix] == newBuffer[prefix] { prefix += 1 }
            }
        }
        var suffix = 0
        let maxSuffix = limit - prefix
        oldUnits.withUnsafeBufferPointer { oldBuffer in
            newUnits.withUnsafeBufferPointer { newBuffer in
                while suffix < maxSuffix,
                      oldBuffer[oldLength - 1 - suffix] == newBuffer[newLength - 1 - suffix] {
                    suffix += 1
                }
            }
        }
        return (prefix, suffix)
    }

    /// Offset just after the last newline at or before `index`.
    private static func lineStart(in text: NSString, at index: Int) -> Int {
        guard index > 0 else { return 0 }
        let limit = min(index, text.length)
        guard limit > 0 else { return 0 }
        let newline = text.range(
            of: "\n",
            options: [.backwards],
            range: NSRange(location: 0, length: limit)
        )
        return newline.location == NSNotFound ? 0 : NSMaxRange(newline)
    }

    /// Offset at the end of the line containing the unit before `index`.
    private static func lineEnd(in text: NSString, upTo index: Int) -> Int {
        guard index > 0 else { return 0 }
        guard index < text.length else { return text.length }
        return NSMaxRange(text.lineRange(for: NSRange(location: index - 1, length: 0)))
    }

    /// Number of whole lines in `range`; a final unterminated line counts once.
    private static func lineCount(in text: NSString, range: NSRange) -> Int {
        guard range.length > 0 else { return 0 }
        var units = [unichar](repeating: 0, count: range.length)
        text.getCharacters(&units, range: range)
        var count = 0
        units.withUnsafeBufferPointer { buffer in
            for unit in buffer where unit == 0x0A { count += 1 }
        }
        if NSMaxRange(range) == text.length, units[units.count - 1] != 0x0A {
            count += 1
        }
        return count
    }

    /// Rewrites attributes only where a run differs; attachments compare by identity.
    /// Walks the union of both run boundaries so each range is inspected once.
    private func syncAttributes(with target: NSAttributedString) {
        let limit = min(length, target.length)
        var index = 0
        var currentRange = NSRange(location: 0, length: 0)
        var wantedRange = NSRange(location: 0, length: 0)
        var current: [NSAttributedString.Key: Any]?
        var wanted: [NSAttributedString.Key: Any]?

        while index < limit {
            if current == nil {
                current = attributes(at: index, effectiveRange: &currentRange)
            }
            if wanted == nil {
                wanted = target.attributes(at: index, effectiveRange: &wantedRange)
            }
            let end = min(NSMaxRange(currentRange), min(NSMaxRange(wantedRange), limit))
            if let current, let wanted,
               !(current as NSDictionary).isEqual(to: wanted) {
                setAttributes(wanted, range: NSRange(location: index, length: end - index))
            }
            index = end
            if index >= NSMaxRange(currentRange) { current = nil }
            if index >= NSMaxRange(wantedRange) { wanted = nil }
        }
    }

    /// Line ranges including their terminator; a trailing empty line is omitted.
    private static func lineRanges(in text: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var location = 0
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            ranges.append(line)
            location = NSMaxRange(line)
        }
        return ranges
    }
}
