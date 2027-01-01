import AppKit
import TulisCore

/// Table cell sessions and block (Markdown source) editing.
extension MarkdownEditor.Coordinator {
    func beginTableCellEditing(_ range: NSRange) -> Bool {
        guard !isMarkedTextActive, projection?.analysis.source == source,
              range.location >= 0, NSMaxRange(range) <= source.utf16.count else { return false }
        if let automatic = automaticBlock,
           !(automatic.kind == .table && automatic.range.location <= range.location
             && NSMaxRange(range) <= NSMaxRange(automatic.range)) {
            let selection = sourceSelection
            editingBlockRange = nil
            automaticBlock = nil
            lastRenderKey = nil
            refresh(preserving: selection)
        }
        typingStep = nil
        liveCellEdit = (range, range, sourceRevision, false)
        liveCellUndoRange = nil
        return true
    }

    func publishTableCell(_ replacement: String) {
        guard var edit = liveCellEdit else { return }
        typingStep = nil
        let newSource = (source as NSString).replacingCharacters(in: edit.range, with: replacement)
        guard newSource != source else { return }
        let change = TextEdit(range: edit.range, replacement: replacement)
        if let pending = pendingImageImport {
            if let mapped = Self.range(pending.range, after: change) {
                pendingImageImport = (pending.data, pending.ext, mapped, pending.date)
            } else {
                pendingImageImport = nil
                pendingImageImportIsUnconfirmed = false
            }
        }
        if let pending = pendingSaveImport {
            pendingSaveImport = Self.range(pending.range, after: change).map {
                (pending.data, pending.ext, $0)
            }
        }
        let registersUndo = !edit.changed
        if registersUndo {
            // One undo step per session: it restores the original table fragment at the table's current range.
            let original = (source as NSString).substring(with: edit.originalRange)
            let sessionRange = SessionRange(edit.range)
            liveCellUndoRange = sessionRange
            registerUndo(replacing: original, selection: sourceSelection, rangeLength: replacement.utf16.count,
                         extraChanges: { sessionRange.extraChanges }) { sessionRange.range }
            textView?.undoManager?.setActionName("Edit Table Cell")
            edit.changed = true
        } else {
            liveCellUndoRange?.extraChanges += 1
        }
        if automaticBlock == nil { remapEditingBlock(from: source, to: newSource) }
        source = newSource
        edit.range.length = replacement.utf16.count
        liveCellEdit = edit
        liveCellUndoRange?.range = edit.range
        sourceRevision &+= 1
        publishSource(registersUndo: registersUndo)
        // FileDocument may snapshot now. Defer projection/layout until the
        // cell editor ends so saves never rebuild the active native control.
    }

    func finishTableCellEditing(keepingSelection: Bool = false) {
        guard let edit = liveCellEdit else { return }
        var selection = NSRange(location: NSMaxRange(edit.range), length: 0)
        if keepingSelection {
            // The projection is from before the cell was typed into, and so are its source positions.
            func moved(_ position: Int) -> Int {
                if position <= edit.originalRange.location { return position }
                return max(NSMaxRange(edit.range), position + edit.range.length - edit.originalRange.length)
            }
            let previous = sourceSelection
            let start = moved(previous.location)
            selection = NSRange(location: start, length: max(0, moved(NSMaxRange(previous)) - start))
        }
        liveCellEdit = nil
        liveCellUndoRange = nil
        refresh(preserving: selection)
    }

    func blockRange(_ range: NSRange, from revision: UInt64) -> NSRange? {
        if revision == sourceRevision { return range }
        guard let edit = liveCellEdit, revision == edit.revision else { return nil }
        if range == edit.originalRange { return edit.range }
        if range.location >= NSMaxRange(edit.originalRange) {
            return NSRange(location: range.location + edit.range.length - edit.originalRange.length, length: range.length)
        }
        return NSMaxRange(range) <= edit.originalRange.location ? range : nil
    }

    private func codeBlockOwnedEnd(_ code: MarkdownCodeBlock, source: NSString) -> Int {
        var end = NSMaxRange(code.range)
        guard !code.isClosed else { return end }
        while end < source.length, [0x0A, 0x0D, 0x20, 0x09].contains(source.character(at: end)) { end += 1 }
        return end
    }

    private func tableOwnedEnd(_ table: MarkdownTableInfo, source: NSString) -> Int {
        var end = NSMaxRange(table.range)
        guard end >= 0, end < source.length else { return end }
        let character = source.character(at: end)
        if character == 0x0A {
            end += 1
        } else if character == 0x0D {
            end += 1
            if end < source.length, source.character(at: end) == 0x0A { end += 1 }
        }
        return end
    }

    private func blockFits(_ block: EditableBlock, _ selection: NSRange, strictlyInside: Bool) -> Bool {
        let caret = NSMaxRange(selection)
        guard block.range.location <= selection.location, block.range.location < caret else { return false }
        if strictlyInside { return block.range.location < selection.location && caret < NSMaxRange(block.range) }
        return caret <= block.end
    }

    /// The smallest code block, image or table that the end of `selection` is in.
    private func editableBlock(around selection: NSRange, in analysis: MarkdownAnalysis, strictlyInside: Bool) -> EditableBlock? {
        let source = analysis.source as NSString
        let blocks = analysis.codeBlocks.map { EditableBlock(kind: .code, range: $0.range, end: codeBlockOwnedEnd($0, source: source)) }
            + analysis.images.map { EditableBlock(kind: .image, range: $0.range, end: NSMaxRange($0.range)) }
            + analysis.tables.map { EditableBlock(kind: .table, range: $0.range, end: tableOwnedEnd($0, source: source)) }
        return blocks.filter { blockFits($0, selection, strictlyInside: strictlyInside) }
            .min { $0.range.length < $1.range.length }
    }

    private func remappedRange(_ range: NSRange, from old: String, to new: String) -> NSRange {
        let before = old as NSString, after = new as NSString
        var prefix = 0
        while prefix < min(before.length, after.length), before.character(at: prefix) == after.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < min(before.length, after.length) - prefix,
              before.character(at: before.length - suffix - 1) == after.character(at: after.length - suffix - 1) { suffix += 1 }
        let oldEnd = before.length - suffix
        let delta = after.length - before.length
        if oldEnd < range.location {
            return NSRange(location: range.location + delta, length: range.length)
        } else if prefix <= NSMaxRange(range) {
            let start = min(range.location, prefix)
            let end = max(prefix + (after.length - prefix - suffix), NSMaxRange(range) + delta)
            return NSRange(location: start, length: max(0, min(after.length, end) - start))
        }
        return range
    }

    /// Whether the same block with the same text existed before an edit outside of it.
    private func existed(_ block: EditableBlock, before change: SourceChange, in oldAnalysis: MarkdownAnalysis) -> Bool {
        let editStart = change.forward.range.location
        let editEnd = editStart + change.forward.replacement.utf16.count
        var oldRange = block.range
        if block.range.location >= editEnd {
            oldRange.location += change.forward.range.length - change.forward.replacement.utf16.count
        } else if NSMaxRange(block.range) > editStart {
            return false
        }
        switch block.kind {
        case .code: return oldAnalysis.codeBlocks.contains { $0.range == oldRange }
        case .image: return oldAnalysis.images.contains { $0.range == oldRange }
        case .table: return oldAnalysis.tables.contains { $0.range == oldRange }
        }
    }

    /// Keeps a block open as source while the user types it. Folding it would move the caret out of the text being typed.
    func openBlockBeingTyped(selection: NSRange, oldAnalysis: MarkdownAnalysis, change: SourceChange) {
        guard let block = editableBlock(around: selection, in: currentAnalysis, strictlyInside: false),
              !existed(block, before: change, in: oldAnalysis) else { return }
        // An edit from outside can change the block that is open through Edit. That one stays open until Done.
        if let open = editingBlockRange,
           open.location == block.range.location || NSUnionRange(open, block.range) == open { return }
        showAutomaticBlock(block)
    }

    func updateAutomaticBlock(selection: NSRange) {
        showAutomaticBlock(editableBlock(around: selection, in: currentAnalysis, strictlyInside: false))
    }

    /// Keeps an automatically opened block only through edits that leave that same block around the caret.
    func keepAutomaticBlockIfSame(selection: NSRange, oldSource: String, newSource: String) {
        guard let old = automaticBlock else { return }
        let range = remappedRange(old.range, from: oldSource, to: newSource)
        let analysis = currentAnalysis
        let source = analysis.source as NSString
        let candidate: EditableBlock?
        switch old.kind {
        case .code:
            candidate = analysis.codeBlocks.first { $0.range == range }.map {
                EditableBlock(kind: .code, range: $0.range, end: codeBlockOwnedEnd($0, source: source))
            }
        case .image:
            candidate = analysis.images.first { $0.range == range }.map {
                EditableBlock(kind: .image, range: $0.range, end: NSMaxRange($0.range))
            }
        case .table:
            candidate = analysis.tables.first { $0.range == range }.map {
                EditableBlock(kind: .table, range: $0.range, end: tableOwnedEnd($0, source: source))
            }
        }
        showAutomaticBlock(candidate.flatMap { blockFits($0, selection, strictlyInside: false) ? $0 : nil })
    }

    /// A caret cannot stand inside a folded block, so Undo and Redo open the block that they return to.
    func openBlockAfterHistory(selection: NSRange) {
        showAutomaticBlock(editableBlock(around: selection, in: currentAnalysis, strictlyInside: true))
    }

    private func showAutomaticBlock(_ block: EditableBlock?) {
        automaticBlock = block
        editingBlockRange = block?.range
    }

    func editingBlockContains(_ selection: NSRange) -> Bool {
        guard let range = editingBlockRange else { return false }
        return selection.location >= range.location && NSMaxRange(selection) <= (automaticBlock?.end ?? NSMaxRange(range))
    }

    /// Code takes every key as it is. Images and tables that are being typed keep bracket pairing and list continuation.
    func takesLiteralInput(at selection: NSRange) -> Bool {
        if editingBlockContains(selection) && (automaticBlock == nil || automaticBlock?.kind == .code) { return true }
        let analysis = currentAnalysis
        guard !analysis.codeBlocks.isEmpty else { return false }
        let source = analysis.source as NSString
        return analysis.codeBlocks.contains { code in
            guard !code.isClosed, code.range.location <= selection.location else { return false }
            return NSMaxRange(selection) <= codeBlockOwnedEnd(code, source: source)
        }
    }

    func beginBlockEditing(_ range: NSRange) {
        typingStep = nil
        guard !isMarkedTextActive, range.location >= 0, NSMaxRange(range) <= source.utf16.count else { return }
        textView?.finishTableCellEditing()
        editingBlockRange = range
        automaticBlock = nil
        lastRenderKey = nil
        refresh(preserving: NSRange(location: range.location, length: 0))
        textView?.window?.makeFirstResponder(textView)
        textView?.scrollRangeToVisible(textView?.selectedRange() ?? .init(location: 0, length: 0))
    }

    func finishBlockEditing() {
        typingStep = nil
        textView?.finishTableCellEditing()
        guard !isMarkedTextActive, let range = editingBlockRange else { return }
        let selection = sourceSelection
        let outside = selection.location < range.location || selection.location > NSMaxRange(range)
        editingBlockRange = nil
        automaticBlock = nil
        lastRenderKey = nil
        refresh(preserving: outside ? selection : NSRange(location: min(NSMaxRange(range), source.utf16.count), length: 0))
        textView?.window?.makeFirstResponder(textView)
    }

    /// Track the editing region through every canonical source mutation, including
    /// IME and Undo. It must survive temporarily invalid tables/fences/image syntax.
    func remapEditingBlock(from old: String, to new: String) {
        guard let range = editingBlockRange else { return }
        let mapped = remappedRange(range, from: old, to: new)
        editingBlockRange = mapped.length > 0 ? mapped : nil
    }
}
