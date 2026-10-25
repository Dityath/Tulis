import Foundation

public struct SourceChange: Equatable, Sendable {
    /// Edit that turns the old source into the new source (range in old-source UTF-16 offsets).
    public let forward: TextEdit
    /// Edit that turns the new source back into the old source (range in new-source UTF-16 offsets).
    public let inverse: TextEdit
}

public enum SourceDiff {
    /// nil when the strings are equal (by UTF-16 content).
    public static func change(from old: String, to new: String) -> SourceChange? {
        let oldString = old as NSString
        let newString = new as NSString
        let oldLength = oldString.length
        let newLength = newString.length
        guard oldLength != newLength || !oldString.isEqual(to: new) else { return nil }

        var oldUnits = [unichar](repeating: 0, count: oldLength)
        var newUnits = [unichar](repeating: 0, count: newLength)
        if oldLength > 0 { oldString.getCharacters(&oldUnits, range: NSRange(location: 0, length: oldLength)) }
        if newLength > 0 { newString.getCharacters(&newUnits, range: NSRange(location: 0, length: newLength)) }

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
                      oldBuffer[oldLength - 1 - suffix] == newBuffer[newLength - 1 - suffix] { suffix += 1 }
            }
        }

        // A changed edge must be a boundary in both strings; widen equally so the
        // forward and inverse edits remain exact inverses and never split graphemes.
        while prefix > 0 && (!oldString.isBoundary(at: prefix) || !newString.isBoundary(at: prefix)) { prefix -= 1 }
        while suffix > 0 {
            let oldStart = oldLength - suffix
            let newStart = newLength - suffix
            if oldString.isBoundary(at: oldStart) && newString.isBoundary(at: newStart) { break }
            suffix -= 1
        }

        let oldRange = NSRange(location: prefix, length: oldLength - prefix - suffix)
        let newRange = NSRange(location: prefix, length: newLength - prefix - suffix)
        return SourceChange(
            forward: TextEdit(range: oldRange, replacement: newString.substring(with: newRange)),
            inverse: TextEdit(range: newRange, replacement: oldString.substring(with: oldRange))
        )
    }
}

private extension NSString {
    func isBoundary(at offset: Int) -> Bool {
        guard offset > 0, offset < length else { return true }
        let range = rangeOfComposedCharacterSequence(at: offset)
        return range.location == offset
    }
}
