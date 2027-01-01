import Foundation

/// A replacement expressed in UTF-16 source offsets.
public struct TextEdit: Equatable, Sendable {
    public let range: NSRange
    public let replacement: String
    public init(range: NSRange, replacement: String) { self.range = range; self.replacement = replacement }
}

/// An atomic group of source replacements and the resulting UTF-16 selection.
public struct EditTransaction: Equatable, Sendable {
    public let edits: [TextEdit]
    public let selection: NSRange
    public init(edits: [TextEdit], selection: NSRange) { self.edits = edits; self.selection = selection }

    public func apply(to source: String) -> (source: String, selection: NSRange)? {
        let ns = source as NSString
        guard edits.allSatisfy({ valid($0.range, length: ns.length) }) else { return nil }
        let sorted = edits.sorted { $0.range.location > $1.range.location }
        for pair in zip(sorted, sorted.dropFirst()) where NSMaxRange(pair.1.range) > pair.0.range.location { return nil }
        let result = NSMutableString(string: source)
        for edit in sorted {
            result.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        let value = result as String
        guard valid(selection, length: (value as NSString).length) else { return nil }
        return (value, selection)
    }
}

/// Literal UTF-16 equality. Unlike `String ==`, this does not apply canonical equivalence.
private func sameUTF16(_ a: String, _ b: String) -> Bool {
    a.utf16.count == b.utf16.count && a.utf16.elementsEqual(b.utf16)
}

private func valid(_ range: NSRange, length: Int) -> Bool {
    range.location != NSNotFound && range.location >= 0 && range.length >= 0 && range.location <= length && range.length <= length - range.location
}

public enum MarkdownCommand: Equatable, Sendable {
    case bold, italic, link, heading(Int), paragraph, newline, indent, outdent, toggleTask
}

/// Pure source based editing operations. All public ranges use UTF-16 offsets.
public enum MarkdownEditing {
    private enum Re {
        static let marker = try! NSRegularExpression(pattern: #"^(\s*)([-+*]|\d+[.)])\s+(?:\[[ xX]\]\s+)?"#)
        static let task = try! NSRegularExpression(pattern: #"^\s*[-+*]\s+\[[ xX]\]"#)
        static let checked = try! NSRegularExpression(pattern: #"^\s*[-+*]\s+\[[xX]\]"#)
        static let ordered = try! NSRegularExpression(pattern: #"^\s*\d+[.)]"#)
        static let bareMarker = try! NSRegularExpression(pattern: #"^(\s*)([-+*]|\d+[.)])[ \t]+"#)
        static func match(_ regex: NSRegularExpression, _ text: String) -> Range<String.Index>? {
            guard let r = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length))?.range else { return nil }
            return Range(r, in: text)
        }
    }

    struct Line: Equatable {
        var start: Int; var end: Int; var contentEnd: Int; var text: String
        var marker: String? { Re.match(Re.marker, text).map { String(text[$0]) } }
        var task: Bool { Re.match(Re.task, text) != nil }
        var checked: Bool { Re.match(Re.checked, text) != nil }
        var indent: Int { markdownIndentWidth(text.prefix(while: { $0 == " " || $0 == "\t" })) }
        var emptyItem: Bool { guard let marker else { return false }; return text.dropFirst(marker.count).trimmingCharacters(in: .whitespaces).isEmpty }
    }

    public static func command(_ command: MarkdownCommand, source: String, selection: NSRange, analysis: MarkdownAnalysis? = nil) -> EditTransaction? {
        let ns = source as NSString
        guard valid(selection, length: ns.length) else { return nil }
        switch command {
        case .bold: return toggleInline("**", source, selection)
        case .italic: return toggleInline("*", source, selection)
        case .link: return link(source, selection)
        case .heading(let level):
            guard (1...6).contains(level) else { return nil }
            return heading(level, source, selection)
        case .paragraph: return heading(0, source, selection)
        case .toggleTask: return toggleTask(source, selection, analysis: analysis)
        case .newline: return newline(source, selection, analysis: analysis)
        case .indent: return shiftList(source, selection, out: false, analysis: analysis)
        case .outdent: return shiftList(source, selection, out: true, analysis: analysis)
        }
    }

    public static func typedText(_ text: String, source: String, selection: NSRange) -> EditTransaction? {
        let ns = source as NSString
        guard valid(selection, length: ns.length), !text.isEmpty else { return nil }
        if selection.length == 0, [")", "]"].contains(text), selection.location < ns.length,
           ns.substring(with: NSRange(location: selection.location, length: 1)) == text {
            return EditTransaction(edits: [], selection: NSRange(location: selection.location + 1, length: 0))
        }
        if selection.length == 0, text == "**", !isEscaped(ns, at: selection.location) {
            return EditTransaction(edits: [TextEdit(range: selection, replacement: "****")], selection: NSRange(location: selection.location + 2, length: 0))
        }
        if selection.length == 0, text == "*", selection.location > 0, selection.location < ns.length,
           ns.substring(with: NSRange(location: selection.location - 1, length: 1)) == "*",
           ns.substring(with: NSRange(location: selection.location, length: 1)) == "*",
           !isEscaped(ns, at: selection.location),
           isEmptyStrongPairContext(ns, caret: selection.location) {
            let pair = NSRange(location: selection.location - 1, length: 2)
            return EditTransaction(edits: [TextEdit(range: pair, replacement: "****")], selection: NSRange(location: pair.location + 2, length: 0))
        }
        // Second `*` typed right after a literal line-start `*` expands to an empty strong pair.
        if selection.length == 0, text == "*", selection.location > 0,
           ns.substring(with: NSRange(location: selection.location - 1, length: 1)) == "*",
           linePrefix(ns, upTo: selection.location - 1).allSatisfy({ $0 == " " || $0 == "\t" }),
           selection.location == ns.length || ns.substring(with: NSRange(location: selection.location, length: 1)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let star = NSRange(location: selection.location - 1, length: 1)
            return EditTransaction(edits: [TextEdit(range: star, replacement: "****")], selection: NSRange(location: star.location + 2, length: 0))
        }
        if text.count == 1, let c = text.first, let close = closer(for: c), !isEscaped(ns, at: selection.location) {
            let next = selection.location < ns.length ? ns.substring(with: NSRange(location: selection.location, length: 1)) : ""
            if selection.length == 0, String(c) == close, next == close { return EditTransaction(edits: [], selection: NSRange(location: selection.location + 1, length: 0)) }
            if shouldPair(c, source: ns, at: selection.location, wrapping: selection.length > 0) {
                let opening = String(c), replacement = opening + (selection.length == 0 ? close : "")
                if selection.length > 0 {
                    guard let range = Range(selection, in: source) else { return nil }
                    let selected = String(source[range])
                    return EditTransaction(edits: [TextEdit(range: selection, replacement: opening + selected + close)], selection: NSRange(location: selection.location + 1, length: selection.length))
                }
                return EditTransaction(edits: [TextEdit(range: selection, replacement: replacement)], selection: NSRange(location: selection.location + 1, length: 0))
            }
        }
        return nil
    }

    public static func deleteBackward(source: String, selection: NSRange) -> EditTransaction? {
        let ns = source as NSString
        guard valid(selection, length: ns.length), selection.length == 0, selection.location > 0 else { return nil }
        for pair in ["**", "*", "`", "(", "[", "\""] {
            let width = (pair as NSString).length
            if selection.location >= width, selection.location + width <= ns.length,
               ns.substring(with: NSRange(location: selection.location - width, length: width)) == pair,
               ns.substring(with: NSRange(location: selection.location, length: width)) == matching(pair) {
                let r = NSRange(location: selection.location - width, length: width * 2)
                return EditTransaction(edits: [TextEdit(range: r, replacement: "")], selection: NSRange(location: r.location, length: 0))
            }
        }
        return nil
    }

    private static func toggleInline(_ delimiter: String, _ source: String, _ selection: NSRange) -> EditTransaction? {
        let ns = source as NSString
        guard selection.length > 0 else { return nil }
        let width = delimiter.utf16.count
        if delimiter.allSatisfy({ $0 == "*" }) {
            // Count the full run of asterisks around the selection (1 = italic, 2 = bold, 3 = both).
            var before = 0, after = 0
            while selection.location - before > 0, ns.substring(with: NSRange(location: selection.location - before - 1, length: 1)) == "*" { before += 1 }
            while NSMaxRange(selection) + after < ns.length, ns.substring(with: NSRange(location: NSMaxRange(selection) + after, length: 1)) == "*" { after += 1 }
            let run = min(before, after)
            // A run of exactly two means bold only, so italic must add rather than strip.
            if run >= width, !(width == 1 && run == 2) {
                let edits = [TextEdit(range: NSRange(location: NSMaxRange(selection), length: width), replacement: ""), TextEdit(range: NSRange(location: selection.location - width, length: width), replacement: "")]
                return EditTransaction(edits: edits, selection: NSRange(location: selection.location - width, length: selection.length))
            }
        } else {
            let before = selection.location >= width ? ns.substring(with: NSRange(location: selection.location - width, length: width)) : ""
            let after = NSMaxRange(selection) + width <= ns.length ? ns.substring(with: NSRange(location: NSMaxRange(selection), length: width)) : ""
            if before == delimiter, after == delimiter {
                let edits = [TextEdit(range: NSRange(location: NSMaxRange(selection), length: width), replacement: ""), TextEdit(range: NSRange(location: selection.location - width, length: width), replacement: "")]
                return EditTransaction(edits: edits, selection: NSRange(location: selection.location - width, length: selection.length))
            }
        }
        let edits = [TextEdit(range: NSRange(location: selection.location, length: 0), replacement: delimiter), TextEdit(range: NSRange(location: NSMaxRange(selection), length: 0), replacement: delimiter)]
        return EditTransaction(edits: edits, selection: NSRange(location: selection.location + width, length: selection.length))
    }

    private static func link(_ source: String, _ selection: NSRange) -> EditTransaction? {
        guard let range = Range(selection, in: source) else { return nil }
        let selected = String(source[range])
        let parsed = MarkdownAnalysis(source: selected)
        let links = parsed.spans.filter { $0.kind == .link }
        if selected.hasPrefix("["), links.count == 1, links[0].range == NSRange(location: 0, length: selection.length) {
            let tail = parsed.spans.last(where: { $0.kind == .syntaxMarker && $0.range.location >= 1 && NSMaxRange($0.range) == selection.length })
            let ns = selected as NSString
            var labelEnd = tail?.range.location ?? 1
            // The parser gives line breaks no range, so the marker can start before a break that ends the label.
            while labelEnd < ns.length, ns.character(at: labelEnd) != 0x5D { labelEnd += 1 }
            let label = ns.substring(with: NSRange(location: 1, length: labelEnd - 1))
            return EditTransaction(edits: [TextEdit(range: selection, replacement: label)], selection: NSRange(location: selection.location, length: label.utf16.count))
        }
        if !links.isEmpty { return nil }
        let isURL = selected.contains("://") || selected.hasPrefix("mailto:")
        let label = selected.isEmpty || isURL ? "label" : selected
        let destination = isURL ? selected : "url"
        let replacement = "[\(label)](\(destination))"
        let labelStart = selection.location + 1
        return EditTransaction(edits: [TextEdit(range: selection, replacement: replacement)], selection: NSRange(location: labelStart, length: label.utf16.count))
    }

    private static func heading(_ level: Int, _ source: String, _ selection: NSRange) -> EditTransaction? {
        guard let lines = lines(in: source, selection: selection), !lines.isEmpty else { return nil }
        var edits: [TextEdit] = []
        for line in lines {
            let old = line.text
            let indentation = String(old.prefix(while: { $0 == " " || $0 == "\t" }))
            let afterIndent = old.index(old.startIndex, offsetBy: indentation.count)
            let headingPrefix = old[afterIndent...].range(of: #"^#{1,6}[ \t]+"#, options: .regularExpression)
            let oldPrefix = headingPrefix.map { indentation + String(old[afterIndent..<$0.upperBound]) } ?? indentation
            let newPrefix = indentation + (level == 0 ? "" : String(repeating: "#", count: level) + " ")
            if oldPrefix != newPrefix {
                edits.append(TextEdit(range: NSRange(location: line.start, length: oldPrefix.utf16.count), replacement: newPrefix))
            }
        }
        guard !edits.isEmpty else { return nil }
        let start = map(selection.location, through: edits, startBoundary: true)
        let end = map(NSMaxRange(selection), through: edits, startBoundary: false)
        return EditTransaction(edits: edits, selection: NSRange(location: start, length: max(0, end - start)))
    }

    private static func toggleTask(_ source: String, _ selection: NSRange, analysis suppliedAnalysis: MarkdownAnalysis?) -> EditTransaction? {
        guard let line = lines(in: source, selection: selection)?.first,
              let marker = line.marker,
              let item = listItem(for: line, in: matching(suppliedAnalysis, source)) else { return nil }
        let ns = source as NSString
        if let checkbox = item.checkboxRange {
            let wasChecked = ns.substring(with: checkbox).lowercased() == "[x]"
            return EditTransaction(edits: [TextEdit(range: checkbox, replacement: wasChecked ? "[ ]" : "[x]")], selection: selection)
        }
        return EditTransaction(edits: [TextEdit(range: NSRange(location: line.start + marker.utf16.count, length: 0), replacement: "[ ] ")], selection: NSRange(location: selection.location + 4, length: selection.length))
    }

    private static func newline(_ source: String, _ selection: NSRange, analysis suppliedAnalysis: MarkdownAnalysis?) -> EditTransaction? {
        guard let line = lines(in: source, selection: selection)?.first,
              let marker = line.marker else { return nil }
        let analysis = matching(suppliedAnalysis, source)
        guard listItem(for: line, in: analysis) != nil else { return nil }
        let ns = source as NSString
        let eol = ns.substring(with: NSRange(location: line.contentEnd, length: line.end - line.contentEnd))
        let ending: String
        if !eol.isEmpty {
            ending = eol
        } else if line.start >= 2, ns.character(at: line.start - 2) == 0x0D, ns.character(at: line.start - 1) == 0x0A {
            ending = "\r\n"
        } else if line.start >= 1, ns.character(at: line.start - 1) == 0x0D {
            ending = "\r"
        } else {
            ending = "\n"
        }
        let itemBody = String(line.text.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        if line.emptyItem {
            let depth = line.indent
            if depth > 0 {
                let all = allLines(source)
                let columns = all.firstIndex(where: { $0.start == line.start }).map { outdentColumns(for: line, all: all, index: $0) } ?? 2
                let reduced = removeIndentLevel(marker, columns: columns)
                let markerRange = NSRange(location: line.start, length: marker.utf16.count)
                let new = reduced + itemBody
                return EditTransaction(edits: [TextEdit(range: markerRange, replacement: new)], selection: NSRange(location: line.start + new.utf16.count, length: 0))
            }
            let markerRange = NSRange(location: line.start, length: marker.utf16.count)
            return EditTransaction(edits: [TextEdit(range: markerRange, replacement: "")], selection: NSRange(location: line.start, length: 0))
        }
        let insertAt = selection.location
        let atLineStart = selection.length == 0 && selection.location == line.start
        let orderedMarker = Re.match(Re.ordered, marker) != nil
        if atLineStart, orderedMarker,
           let digits = Re.match(MarkdownPatterns.digits, marker),
           let current = Int(marker[digits]),
           let delimiter = marker[digits.upperBound...].first(where: { $0 == "." || $0 == ")" }) {
            let indentation = String(marker.prefix(while: { $0 == " " || $0 == "\t" }))
            let markerRange = NSRange(location: line.start, length: marker.utf16.count)
            let firstMarker = "\(indentation)\(current)\(delimiter) "
            let replacement = firstMarker + ending + "\(indentation)\(current + 1)\(delimiter) "
            var edits = [TextEdit(range: markerRange, replacement: replacement)]
            let all = allLines(source)
            edits.append(contentsOf: orderedSiblingRenumberEdits(after: line, startingAt: current + 2, all: all, analysis: analysis, from: NSMaxRange(selection)))
            return EditTransaction(edits: edits, selection: NSRange(location: line.start + firstMarker.utf16.count, length: 0))
        }
        let continuation = atLineStart && orderedMarker ? marker : nextMarker(marker)
        let addition = atLineStart ? continuation + ending : ending + continuation
        var edits = [TextEdit(range: selection, replacement: addition)]
        if Re.match(Re.ordered, marker) != nil,
           let numberRange = Re.match(MarkdownPatterns.digits, marker),
           let current = Int(marker[numberRange]) {
            let all = allLines(source)
            edits.append(contentsOf: orderedSiblingRenumberEdits(after: line, startingAt: current + 2, all: all, analysis: analysis, from: NSMaxRange(selection)))
        }
        let caret = insertAt + (atLineStart ? continuation.utf16.count : addition.utf16.count)
        return EditTransaction(edits: edits, selection: NSRange(location: caret, length: 0))
    }

    private static func shiftList(_ source: String, _ selection: NSRange, out: Bool, analysis suppliedAnalysis: MarkdownAnalysis?) -> EditTransaction? {
        guard let chosen = lines(in: source, selection: selection), let first = chosen.first,
              first.marker != nil else { return nil }
        let analysis = matching(suppliedAnalysis, source)
        guard listItem(for: first, in: analysis) != nil else { return nil }
        let all = allLines(source)
        guard let index = all.firstIndex(where: { $0.start == first.start }) else { return nil }
        let baseIndent = first.indent
        var subtree = [first]
        for line in all.dropFirst(index + 1) {
            if line.text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            guard line.indent > baseIndent else { break }
            subtree.append(line)
        }
        if out && baseIndent == 0 { return nil }
        var indentColumns = 2
        if !out {
            // Nearest earlier non-blank line at or above this indent; children and continuation lines are deeper and skipped.
            guard index > 0, let previous = all[..<index].reversed().first(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && $0.indent <= baseIndent }),
                  previous.marker != nil, previous.indent == baseIndent, listItem(for: previous, in: analysis) != nil else { return nil }
            indentColumns = childIndentColumns(of: previous)
        }
        let outColumns = out ? outdentColumns(for: first, all: all, index: index) : 0
        var newIndentations: [Int: String] = [:]
        for (offset, line) in subtree.enumerated() {
            let indentation = String(line.text.prefix(while: { $0 == " " || $0 == "\t" }))
            let lineIndex = all.firstIndex(where: { $0.start == line.start }) ?? (index + offset)
            newIndentations[lineIndex] = out ? removeIndent(indentation, columns: outColumns)
                                             : String(repeating: " ", count: indentColumns) + indentation
        }
        let numbering = renumbering(all: all, analysis: analysis, movedIndex: index, newIndentations: newIndentations, restartOldLevel: out)
        // A renumber that changes marker width shifts that item's deeper lines so they stay nested.
        var widthShift: [Int: Int] = [:]
        for (lineIndex, number) in numbering {
            guard let info = orderedInfo(all[lineIndex]), info.number != number else { continue }
            let delta = String(number).utf16.count - info.digits.length
            guard delta != 0 else { continue }
            let owner = all[lineIndex]
            var k = lineIndex + 1
            while k < all.count {
                if all[k].text.trimmingCharacters(in: .whitespaces).isEmpty { k += 1; continue }
                guard all[k].indent > owner.indent else { break }
                widthShift[k, default: 0] += delta
                k += 1
            }
        }
        var edits: [TextEdit] = []
        for lineIndex in Set(newIndentations.keys).union(widthShift.keys).sorted() {
            let line = all[lineIndex]
            let currentIndent = String(line.text.prefix(while: { $0 == " " || $0 == "\t" }))
            var replacement = newIndentations[lineIndex] ?? currentIndent
            if let shift = widthShift[lineIndex] {
                replacement = shift > 0 ? String(repeating: " ", count: shift) + replacement
                                        : removeIndent(replacement, columns: -shift)
            }
            let prefixLen = currentIndent.utf16.count
            if lineIndex == index, let info = orderedInfo(line), let number = numbering[lineIndex], info.digits.location == prefixLen {
                edits.append(TextEdit(range: NSRange(location: line.start, length: NSMaxRange(info.digits)), replacement: replacement + String(number)))
            } else if replacement != currentIndent {
                edits.append(TextEdit(range: NSRange(location: line.start, length: prefixLen), replacement: replacement))
            }
        }
        for (lineIndex, number) in numbering where newIndentations[lineIndex] == nil {
            let line = all[lineIndex]
            guard let info = orderedInfo(line), info.number != number else { continue }
            edits.append(TextEdit(range: NSRange(location: line.start + info.digits.location, length: info.digits.length), replacement: String(number)))
        }
        edits.sort { $0.range.location < $1.range.location }
        func moved(_ position: Int, inclusive: Bool) -> Int {
            var delta = 0, floor = 0
            for edit in edits where edit.range.location < position || (inclusive && edit.range.location == position) {
                floor = edit.range.location + delta
                delta += edit.replacement.utf16.count - edit.range.length
            }
            return max(floor, position + delta)
        }
        let newStart = moved(selection.location, inclusive: true)
        let newEnd = max(newStart, moved(NSMaxRange(selection), inclusive: selection.length == 0))
        return edits.isEmpty ? nil : EditTransaction(edits: edits, selection: NSRange(location: newStart, length: newEnd - newStart))
    }

    private static let orderedItemRegex = try! NSRegularExpression(pattern: #"^[ \t]*(\d{1,9})([.)])[ \t]"#)

    private static func orderedInfo(_ line: Line) -> (digits: NSRange, number: Int, delimiter: String)? {
        let ns = line.text as NSString
        guard let match = orderedItemRegex.firstMatch(in: line.text, range: NSRange(location: 0, length: ns.length)),
              let number = Int(ns.substring(with: match.range(at: 1))) else { return nil }
        return (match.range(at: 1), number, ns.substring(with: match.range(at: 2)))
    }

    /// Ordered numbers (by line index) after a list item shifts levels: the moved item's new sibling run and the run it left.
    private static func renumbering(all: [Line], analysis: MarkdownAnalysis, movedIndex: Int, newIndentations: [Int: String], restartOldLevel: Bool) -> [Int: Int] {
        var virtualIndent = all.map { $0.indent }
        for (lineIndex, indentation) in newIndentations { virtualIndent[lineIndex] = markdownIndentWidth(Substring(indentation)) }
        var result: [Int: Int] = [:]
        func isBlank(_ i: Int) -> Bool { all[i].text.trimmingCharacters(in: .whitespaces).isEmpty }
        func run(around target: Int, restart: Bool) {
            guard let targetInfo = orderedInfo(all[target]) else { return }
            let level = virtualIndent[target]
            var head = target
            var i = target - 1
            while i >= 0 {
                if isBlank(i) || virtualIndent[i] > level { i -= 1; continue }
                guard virtualIndent[i] == level, listItem(for: all[i], in: analysis) != nil,
                      let info = orderedInfo(all[i]), info.delimiter == targetInfo.delimiter else { break }
                head = i; i -= 1
            }
            // Lines before the moved item keep their numbers (they only provide the base); edits start at the moved item.
            var members = [head]
            var j = head + 1
            while j < all.count {
                if isBlank(j) || virtualIndent[j] > level { j += 1; continue }
                guard virtualIndent[j] == level, listItem(for: all[j], in: analysis) != nil,
                      let info = orderedInfo(all[j]), info.delimiter == targetInfo.delimiter else { break }
                members.append(j)
                j += 1
            }
            var expected = 0
            for (position, member) in members.enumerated() {
                if position == 0 {
                    expected = (member == movedIndex || restart) ? 1 : (orderedInfo(all[member])?.number ?? 1)
                } else if member < movedIndex {
                    expected = orderedInfo(all[member])?.number ?? expected + 1
                } else {
                    expected += 1
                }
                if member >= movedIndex { result[member] = expected }
            }
        }
        run(around: movedIndex, restart: false)
        // The run the item left: first non-blank line after its subtree, if it was a sibling.
        let lastMoved = newIndentations.keys.max() ?? movedIndex
        if let follower = all.indices.first(where: { $0 > lastMoved && !isBlank($0) }),
           listItem(for: all[follower], in: analysis) != nil, orderedInfo(all[follower]) != nil,
           virtualIndent[follower] == all[movedIndex].indent {
            run(around: follower, restart: restartOldLevel)
        }
        return result
    }

    /// The lines touched by `selection`, computed locally; equivalent to filtering `allLines(_:)`.
    /// A caret selects its containing line (at end of text: the last real line, or the trailing empty line after a final newline);
    /// a range selects every line it overlaps and never the trailing empty line.
    static func lines(in source: String, selection: NSRange) -> [Line]? {
        let ns = source as NSString
        let length = ns.length
        guard valid(selection, length: length) else { return nil }
        var result: [Line] = []
        if selection.length == 0 {
            if selection.location < length {
                result.append(makeLine(ns, ns.lineRange(for: NSRange(location: selection.location, length: 0))))
            } else {
                if length > 0, ns.character(at: length - 1) != 0x0A {
                    result.append(makeLine(ns, ns.lineRange(for: NSRange(location: length - 1, length: 0))))
                } else {
                    result.append(Line(start: length, end: length, contentEnd: length, text: ""))
                }
            }
            return result
        }
        let lastEnd = NSMaxRange(ns.lineRange(for: NSRange(location: NSMaxRange(selection) - 1, length: 0)))
        var start = ns.lineRange(for: NSRange(location: selection.location, length: 0)).location
        while start < lastEnd {
            let full = ns.lineRange(for: NSRange(location: start, length: 0))
            result.append(makeLine(ns, full))
            start = NSMaxRange(full)
        }
        return result
    }

    /// A supplied analysis is only trusted when it was built from exactly `source`.
    /// Compares UTF-16 content literally: Swift `String ==` uses canonical equivalence,
    /// which would accept e.g. precomposed "é" for decomposed "e\u{301}" despite different offsets.
    private static func matching(_ analysis: MarkdownAnalysis?, _ source: String) -> MarkdownAnalysis {
        if let analysis, sameUTF16(analysis.source, source) { return analysis }
        return MarkdownAnalysis(source: source)
    }

    private static func allLines(_ source: String) -> [Line] {
        let ns = source as NSString
        var result: [Line] = []; var start = 0
        while start < ns.length {
            let full = ns.lineRange(for: NSRange(location: start, length: 0))
            result.append(makeLine(ns, full))
            start = NSMaxRange(full)
        }
        if ns.length == 0 || (ns.length > 0 && ns.character(at: ns.length - 1) == 0x0A) { result.append(Line(start: ns.length, end: ns.length, contentEnd: ns.length, text: "")) }
        return result
    }

    private static func makeLine(_ ns: NSString, _ full: NSRange) -> Line {
        var contentEnd = NSMaxRange(full)
        while contentEnd > full.location {
            let character = ns.character(at: contentEnd - 1)
            guard character == 0x0A || character == 0x0D else { break }
            contentEnd -= 1
        }
        return Line(start: full.location, end: NSMaxRange(full), contentEnd: contentEnd,
                    text: ns.substring(with: NSRange(location: full.location, length: contentEnd - full.location)))
    }

    private static func listItem(for line: Line, in analysis: MarkdownAnalysis) -> MarkdownListItem? {
        analysis.listItems.first { $0.markerRange.location == line.start }
    }

    private static func orderedSiblingRenumberEdits(after line: Line, startingAt start: Int, all: [Line], analysis: MarkdownAnalysis, from minLocation: Int = 0) -> [TextEdit] {
        guard let currentMarker = line.marker,
              let currentNumberRange = Re.match(MarkdownPatterns.digits, currentMarker) else { return [] }
        let delimiter = currentMarker[currentNumberRange.upperBound...].first(where: { $0 == "." || $0 == ")" })
        guard let delimiter else { return [] }
        guard let index = all.firstIndex(where: { $0.start == line.start }) else { return [] }
        var expected = start
        var edits: [TextEdit] = []
        for candidate in all.dropFirst(index + 1) {
            if candidate.text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            // Lines inside the replaced selection are deleted by the main edit; renumber against what remains.
            if candidate.start < minLocation { continue }
            if listItem(for: candidate, in: analysis) != nil {
                if candidate.indent > line.indent { continue }
                guard candidate.indent == line.indent, let marker = candidate.marker,
                      Re.match(Re.ordered, marker) != nil,
                      let digits = Re.match(MarkdownPatterns.digits, marker),
                      marker[digits.upperBound...].first(where: { $0 == "." || $0 == ")" }) == delimiter else { break }
                let sourceDigits = MarkdownPatterns.digits.firstMatch(in: candidate.text, options: [], range: NSRange(location: 0, length: (candidate.text as NSString).length))?.range ?? NSRange(location: NSNotFound, length: 0)
                guard sourceDigits.location != NSNotFound else { break }
                let replacement = String(expected)
                let existing = (candidate.text as NSString).substring(with: sourceDigits)
                if existing != replacement {
                    edits.append(TextEdit(range: NSRange(location: candidate.start + sourceDigits.location, length: sourceDigits.length), replacement: replacement))
                }
                expected += 1
            } else if candidate.indent <= line.indent {
                break
            }
        }
        return edits
    }

    private static func map(_ position: Int, through edits: [TextEdit], startBoundary: Bool) -> Int {
        var delta = 0
        for edit in edits.sorted(by: { $0.range.location < $1.range.location }) {
            let start = edit.range.location
            let end = NSMaxRange(edit.range)
            let change = edit.replacement.utf16.count - edit.range.length
            if edit.range.length == 0 {
                if start < position || (start == position && startBoundary) { delta += change }
            } else if position < start {
                break
            } else if position <= end {
                return start + delta + edit.replacement.utf16.count
            } else {
                delta += change
            }
        }
        return max(0, position + delta)
    }

    private static func nextMarker(_ marker: String) -> String {
        if let task = marker.range(of: #"\[[xX ]\]"#, options: .regularExpression) {
            return marker.replacingCharacters(in: task, with: "[ ]")
        }
        if let m = Re.match(MarkdownPatterns.digits, marker), let number = Int(marker[m]) { return marker.replacingCharacters(in: m, with: String(number + 1)) }
        return marker
    }
    private static func removeIndentLevel(_ marker: String, columns: Int) -> String {
        let prefix = String(marker.prefix(while: { $0 == " " || $0 == "\t" }))
        return removeIndent(prefix, columns: columns) + String(marker.dropFirst(prefix.count))
    }
    /// Removes about `columns` columns of leading indentation (a tab counts as one whole level).
    private static func removeIndent(_ indentation: String, columns: Int) -> String {
        var removed = 0
        var rest = Substring(indentation)
        while removed < columns, let first = rest.first {
            removed += first == "\t" ? 4 : 1
            rest = rest.dropFirst()
        }
        return String(rest)
    }
    /// Columns a child of this list item must be indented: the marker width plus following space for
    /// ordered items (CommonMark content offset), two for bullets.
    private static func childIndentColumns(of line: Line) -> Int {
        guard Re.match(Re.ordered, line.text) != nil,
              let range = Re.match(Re.bareMarker, line.text) else { return 2 }
        return max(2, markdownIndentWidth(line.text[range].drop(while: { $0 == " " || $0 == "\t" })) )
    }
    /// How many columns to strip when outdenting the item at `index`, based on its parent's content offset.
    private static func outdentColumns(for line: Line, all: [Line], index: Int) -> Int {
        let base = line.indent
        for candidate in all[..<index].reversed() {
            if candidate.text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if candidate.indent < base {
                guard candidate.marker != nil else { break }
                return max(1, min(childIndentColumns(of: candidate), base - candidate.indent))
            }
        }
        return min(2, base)
    }
    private static func closer(for c: Character) -> String? {
        switch c { case "*", "`", "\"": return String(c); case "(": return ")"; case "[": return "]"; default: return nil }
    }
    private static func matching(_ s: String) -> String { ["(": ")", "[": "]"].first(where: { $0.key == s })?.value ?? s }
    private static func shouldPair(_ c: Character, source: NSString, at i: Int, wrapping: Bool) -> Bool {
        let prefix = linePrefix(source, upTo: i)
        let previousChar = i > 0 ? source.substring(with: NSRange(location: i - 1, length: 1)) : ""
        if c == "`" {
            if !wrapping, previousChar == "`" { return false }
            return true
        }
        if c == "\"", !wrapping, let ch = previousChar.first, ch.isLetter || ch.isNumber { return false }
        if c == "*" {
            if !wrapping, prefix.allSatisfy({ $0 == " " || $0 == "\t" }) { return false }
            guard i > 0 else { return true }
            let previous = source.substring(with: NSRange(location: i - 1, length: 1))
            return previous.trimmingCharacters(in: .whitespaces).isEmpty || ["(", "[", "{"].contains(previous)
        }
        return ["(", "[", "\""].contains(c)
    }
    private static func linePrefix(_ source: NSString, upTo i: Int) -> String {
        let start = source.lineRange(for: NSRange(location: min(i, source.length), length: 0)).location
        return source.substring(with: NSRange(location: start, length: max(0, i - start)))
    }
    private static func isEmptyStrongPairContext(_ source: NSString, caret: Int) -> Bool {
        let before = caret >= 2 ? source.substring(with: NSRange(location: caret - 2, length: 1)) : ""
        let after = caret + 1 < source.length ? source.substring(with: NSRange(location: caret + 1, length: 1)) : ""
        let beforeAllowed = before.isEmpty || before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ["(", "[", "{"].contains(before)
        let afterAllowed = after.isEmpty || after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || [")", "]", "}", ".", ",", "!", "?", ":", ";"].contains(after)
        return beforeAllowed && afterAllowed
    }
    private static func isEscaped(_ source: NSString, at i: Int) -> Bool { var n = 0; var p = i - 1; while p >= 0 && source.substring(with: NSRange(location: p, length: 1)) == "\\" { n += 1; p -= 1 }; return n % 2 == 1 }
}
