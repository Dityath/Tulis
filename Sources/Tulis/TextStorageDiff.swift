import AppKit

extension NSTextStorage {
    /// Makes the storage equal to `target` while editing only the lines and attribute
    /// runs that differ. TextKit 2 keeps layout fragments and attachment views for
    /// everything untouched, so unchanged content neither flickers nor scrolls.
    func applyIncrementally(_ target: NSAttributedString) {
        let oldLines = Self.lineRanges(in: string as NSString)
        let newString = target.string as NSString
        let newLines = Self.lineRanges(in: newString)
        let oldText = string as NSString
        let oldKeys = oldLines.map { oldText.substring(with: $0) }
        let newKeys = newLines.map { newString.substring(with: $0) }
        let difference = newKeys.difference(from: oldKeys)

        beginEditing()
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
        syncAttributes(with: target)
        endEditing()
    }

    /// Rewrites attributes only where a run differs; attachments compare by identity.
    private func syncAttributes(with target: NSAttributedString) {
        let full = NSRange(location: 0, length: target.length)
        target.enumerateAttributes(in: full) { wanted, runRange, _ in
            var stale: [NSRange] = []
            enumerateAttributes(in: runRange) { current, subrange, _ in
                if !(current as NSDictionary).isEqual(to: wanted) { stale.append(subrange) }
            }
            for range in stale { setAttributes(wanted, range: range) }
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
