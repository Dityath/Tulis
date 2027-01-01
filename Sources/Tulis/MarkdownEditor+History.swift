import AppKit
import TulisCore

/// Applying edits, undo/redo fragments and the find/replace batch.
extension MarkdownEditor.Coordinator {
    func apply(_ transaction: EditTransaction, preservingPendingImport: Bool = false, openBlock: Bool = false, typingCharacter: Character? = nil) {
        // IME composition owns the source until it commits or cancels; external edits are rejected.
        guard !isMarkedTextActive else { return }
        if typingCharacter == nil { typingStep = nil }
        if !preservingPendingImport {
            pendingImageImport = nil
            pendingImageImportIsUnconfirmed = false
            pendingSaveImport = nil
        }
        guard let result = transaction.apply(to: source) else { return }
        if result.source == source {
            if transaction.edits.isEmpty {
                typingStep?.caret = result.selection.location
                typingStep?.endsInWhitespace = false
            } else {
                // The key replaced a selection with the same text, which is not a continuation of the word before it.
                typingStep = nil
            }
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
        guard let typingCharacter else {
            commit(result.source, selection: result.selection, openBlock: openBlock)
            return
        }
        guard textView?.undoManager != nil else { return }
        if transaction.edits.count == 1 {
            let edit = transaction.edits[0]
            let previousSelection = sourceSelection
            let whitespace = typingCharacter.isWhitespace
            if let step = typingStep,
               previousSelection.length == 0,
               previousSelection.location == step.caret,
               edit.range.location >= step.range.location,
               NSMaxRange(edit.range) <= NSMaxRange(step.range),
               !(step.endsInWhitespace && !whitespace),
               document?.hasUnautosavedChanges != false,
               textView?.undoManager?.canUndo == true {
                step.range.length += edit.replacement.utf16.count - edit.range.length
                step.caret = result.selection.location
                step.endsInWhitespace = whitespace
                commit(result.source, selection: result.selection, openBlock: openBlock,
                       undoEntry: .typingExtend(step, replacementLength: edit.replacement.utf16.count))
                return
            }
            let original = (source as NSString).substring(with: edit.range)
            let step = TypingStep(range: NSRange(location: edit.range.location, length: edit.replacement.utf16.count),
                                  caret: result.selection.location,
                                  endsInWhitespace: whitespace)
            typingStep = step
            commit(result.source, selection: result.selection, previousSelection: previousSelection, openBlock: openBlock,
                   undoEntry: .typingStart(step, original: original, replacementLength: edit.replacement.utf16.count))
            return
        }
        typingStep = nil
        commit(result.source, selection: result.selection, openBlock: openBlock)
    }

    func apply(_ edit: TextEdit, selection: NSRange, openBlock: Bool = false, typingCharacter: Character? = nil) {
        apply(EditTransaction(edits: [edit], selection: selection), openBlock: openBlock, typingCharacter: typingCharacter)
    }

    func commit(_ newSource: String, selection: NSRange, previousSelection: NSRange? = nil, openBlock: Bool = false, undoEntry: CommitUndo = .sourceDiff) {
        guard let change = SourceDiff.change(from: source, to: newSource), textView?.undoManager != nil else { return }
        let oldSource = source
        // A block that was opened with Edit stays open while the caret is elsewhere, and must not stop a new block from opening.
        let editsElsewhere = automaticBlock == nil && !editingBlockContains(previousSelection ?? sourceSelection)
        let oldAnalysis = openBlock && editsElsewhere ? currentAnalysis : nil
        var registersUndo = true
        switch undoEntry {
        case .sourceDiff:
            typingStep = nil
            registerUndo(change.inverse, selection: previousSelection ?? sourceSelection)
            textView?.undoManager?.setActionName("Edit Markdown")
        case let .typingStart(step, original, replacementLength):
            registerUndo(replacing: original, selection: previousSelection ?? sourceSelection, rangeLength: replacementLength,
                         extraChanges: { step.extraChanges }) { step.range }
            textView?.undoManager?.setActionName("Edit Markdown")
        case let .typingExtend(step, replacementLength):
            undoPayloadUTF16Units += replacementLength
            step.extraChanges += 1
            registersUndo = false
        }
        if automaticBlock == nil { remapEditingBlock(from: oldSource, to: newSource) }
        source = newSource
        sourceRevision &+= 1
        publishSource(registersUndo: registersUndo)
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

    /// Hands the source to the document. SwiftUI would register an Undo action of its own for this, which replaces the
    /// whole text from outside the editor and so clears the history. The editor registers every step itself.
    func publishSource(registersUndo: Bool) {
        let undoManager = textView?.undoManager
        undoManager?.disableUndoRegistration()
        text.wrappedValue = source
        undoManager?.enableUndoRegistration()
        // The document learns about changes from Undo, so it has to be told about one that joins an earlier step.
        // `restore` takes these extra changes back. Otherwise Undo past a save could end at "no unsaved changes".
        if !registersUndo { document?.updateChangeCount(.changeDone) }
    }

    private var document: NSDocument? { textView?.window?.windowController?.document as? NSDocument }

    /// Registers an undo step that applies `edit` and restores `selection`.
    func registerUndo(_ edit: TextEdit, selection: NSRange, extraChanges: Int = 0) {
        registerUndo(replacing: edit.replacement, selection: selection, rangeLength: edit.range.length,
                     extraChanges: { extraChanges }) { edit.range }
    }

    func registerUndo(replacing replacement: String, selection: NSRange, rangeLength: Int,
                      extraChanges: @escaping () -> Int, range: @escaping () -> NSRange) {
        undoPayloadUTF16Units += replacement.utf16.count + rangeLength
        textView?.undoManager?.registerUndo(withTarget: self) { target in
            target.restore(applying: TextEdit(range: range(), replacement: replacement), selection: selection, extraChanges: extraChanges())
        }
    }

    /// Applies an undo/redo edit and registers its inverse, so history only ever holds fragments.
    func restore(applying edit: TextEdit, selection: NSRange, extraChanges: Int) {
        typingStep = nil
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
                              replacement: fragment), selection: previousSelection, extraChanges: extraChanges)
        let openedByButton = editingBlockRange != nil && automaticBlock == nil
        if openedByButton {
            remapEditingBlock(from: source, to: result.source)
        } else {
            editingBlockRange = nil
            automaticBlock = nil
        }
        source = result.source
        sourceRevision &+= 1
        publishSource(registersUndo: true)
        let change: NSDocument.ChangeType = textView?.undoManager?.isUndoing == true ? .changeUndone : .changeRedone
        for _ in 0..<extraChanges { document?.updateChangeCount(change) }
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
