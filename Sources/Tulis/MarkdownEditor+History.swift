import AppKit
import TulisCore

/// Applying edits, undo/redo fragments and the find/replace batch.
extension MarkdownEditor.Coordinator {
    func apply(_ transaction: EditTransaction, preservingPendingImport: Bool = false, openBlock: Bool = false) {
        // IME composition owns the source until it commits or cancels; external edits are rejected.
        guard !isMarkedTextActive else { return }
        if !preservingPendingImport {
            pendingImageImport = nil
            pendingImageImportIsUnconfirmed = false
            pendingSaveImport = nil
        }
        guard let result = transaction.apply(to: source) else { return }
        if result.source == source {
            if automaticBlock != nil {
                if openBlock {
                    updateAutomaticBlock(selection: result.selection)
                } else {
                    keepAutomaticBlockIfSame(selection: result.selection, oldSource: source, newSource: source)
                }
            }
            refresh(preserving: result.selection)
            return
        }
        commit(result.source, selection: result.selection, openBlock: openBlock)
    }

    func apply(_ edit: TextEdit, selection: NSRange, openBlock: Bool = false) {
        apply(EditTransaction(edits: [edit], selection: selection), openBlock: openBlock)
    }

    func commit(_ newSource: String, selection: NSRange, previousSelection: NSRange? = nil, openBlock: Bool = false) {
        guard let change = SourceDiff.change(from: source, to: newSource), textView?.undoManager != nil else { return }
        let oldSource = source
        let oldAnalysis = openBlock && editingBlockRange == nil ? currentAnalysis : nil
        registerUndo(change.inverse, selection: previousSelection ?? sourceSelection)
        textView?.undoManager?.setActionName("Edit Markdown")
        if automaticBlock == nil { remapEditingBlock(from: oldSource, to: newSource) }
        source = newSource
        sourceRevision &+= 1
        text.wrappedValue = newSource
        if automaticBlock != nil {
            if openBlock {
                updateAutomaticBlock(selection: selection)
            } else {
                keepAutomaticBlockIfSame(selection: selection, oldSource: oldSource, newSource: newSource)
            }
        } else if let oldAnalysis {
            openBlockBeingTyped(selection: selection, oldAnalysis: oldAnalysis, change: change)
        }
        refresh(preserving: selection)
    }

    /// Registers an undo step that applies `edit` and restores `selection`.
    func registerUndo(_ edit: TextEdit, selection: NSRange) {
        registerUndo(replacing: edit.replacement, selection: selection, rangeLength: edit.range.length) { edit.range }
    }

    func registerUndo(replacing replacement: String, selection: NSRange, rangeLength: Int, range: @escaping () -> NSRange) {
        undoPayloadUTF16Units += replacement.utf16.count + rangeLength
        textView?.undoManager?.registerUndo(withTarget: self) { target in
            target.restore(applying: TextEdit(range: range(), replacement: replacement), selection: selection)
        }
    }

    /// Applies an undo/redo edit and registers its inverse, so history only ever holds fragments.
    func restore(applying edit: TextEdit, selection: NSRange) {
        // Undo during a composition drops the composed characters, which are not part of the source yet.
        let previousSelection = markedSourceRange ?? sourceSelection
        if isMarkedTextActive { discardMarkedComposition() }
        let cell = textView?.activeTableCell
        let cellSelection = cell?.textView.selectedRange()
        textView?.finishTableCellEditing(notify: false)
        liveCellEdit = nil
        guard let result = EditTransaction(edits: [edit], selection: selection).apply(to: source) else {
            assertionFailure("Undo edit does not fit the current source")
            return
        }
        let fragment = (source as NSString).substring(with: edit.range)
        registerUndo(TextEdit(range: NSRange(location: edit.range.location, length: edit.replacement.utf16.count),
                              replacement: fragment), selection: previousSelection)
        let openedByButton = editingBlockRange != nil && automaticBlock == nil
        if openedByButton {
            remapEditingBlock(from: source, to: result.source)
        } else {
            editingBlockRange = nil
            automaticBlock = nil
        }
        source = result.source
        sourceRevision &+= 1
        text.wrappedValue = result.source
        if cell == nil, !openedByButton { openBlockAfterHistory(selection: selection) }
        refresh(preserving: selection)
        if let cell {
            textView?.beginTableCellEditing(sourceLocation: cell.sourceLocation, row: cell.row, column: cell.column, selection: cellSelection)
        }
    }

    func setFindVisible(_ visible: Bool) {
        textView?.finishTableCellEditing()
        guard revealAll != visible else { return }
        if isFindReplacementBatch { revealAll = visible; return }
        let currentSelection = sourceSelection
        revealAll = visible
        refresh(preserving: currentSelection)
    }

    func beginFindReplacement() {
        guard !isFindReplacementBatch else { return }
        guard !isMarkedTextActive, textView?.hasMarkedText() != true else { return }
        if !revealAll { setFindVisible(true) }
        isFindReplacementBatch = true
        findBatchSource = source
        findBatchSelection = sourceSelection
        findBatchAllowsUndo = textView?.allowsUndo ?? true
        textView?.allowsUndo = false
    }

    func endFindReplacement() {
        guard isFindReplacementBatch else { return }
        isFindReplacementBatch = false
        let oldSource = findBatchSource ?? source
        let oldSelection = findBatchSelection ?? NSRange(location: 0, length: 0)
        findBatchSource = nil
        findBatchSelection = nil
        guard let view = textView else { return }
        view.allowsUndo = findBatchAllowsUndo
        let replacement = view.string
        let selection = view.selectedRange()
        if replacement != oldSource {
            if replacement.contains("\u{FFFC}") && !oldSource.contains("\u{FFFC}") {
                refresh(preserving: oldSelection)
                return
            }
            commit(replacement, selection: selection, previousSelection: oldSelection)
        } else {
            refresh(preserving: selection)
        }
    }
}
