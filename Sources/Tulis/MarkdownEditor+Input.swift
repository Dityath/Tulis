import AppKit
import TulisCore

/// Text view delegate callbacks, typed input, commands and marked text (IME).
extension MarkdownEditor.Coordinator {
    func textDidChange(_ notification: Notification) {
        guard let view = textView, !isApplyingProjection else { return }
        if isCancellingMarkedText { return }
        if isFindReplacementBatch { return }
        if markedSourceRange != nil { isComposing = true; return }
        isComposing = view.hasMarkedText()
        if !isComposing { refresh() }
    }

    func beginMarkedText(replacementRange: NSRange) {
        guard markedSourceRange == nil else { return }
        typingStep = nil
        textView?.finishTableCellEditing(keepingSelection: replacementRange.location != NSNotFound)
        guard let projection else { return }
        let displayRange = replacementRange.location == NSNotFound ? textView?.selectedRange() ?? NSRange(location: 0, length: 0) : replacementRange
        markedSourceRange = sourceRange(forDisplayRange: displayRange, projection: projection)
        isComposing = true
    }

    func commitMarkedText(_ value: String) {
        guard let range = markedSourceRange else { return }
        markedSourceRange = nil
        isComposing = false
        // The screen still shows the marked text, also when the commit leaves the source unchanged.
        lastRenderKey = nil
        // AppKit unmarks before Undo/Redo runs; the composition is dropped, not committed into history.
        if let manager = textView?.undoManager, manager.isUndoing || manager.isRedoing { return }
        let edit = TextEdit(range: range, replacement: value)
        let selection = NSRange(location: range.location + value.utf16.count, length: 0)
        if let pending = pendingImageImport {
            if let mappedRange = Self.range(pending.range, after: edit) {
                pendingImageImport = (pending.data, pending.ext, mappedRange, pending.date)
            } else {
                pendingImageImport = nil
                pendingImageImportIsUnconfirmed = false
            }
        }
        if let pending = pendingSaveImport {
            pendingSaveImport = Self.range(pending.range, after: edit).map {
                (pending.data, pending.ext, $0)
            }
        }
        apply(EditTransaction(edits: [edit], selection: selection), preservingPendingImport: true, openBlock: true)
        scheduleCompletePendingImageImport()
    }

    /// Cancels any in-flight IME state without committing it, then renders the caller's source.
    func discardMarkedComposition() {
        textView?.discardMarkedText()
        markedSourceRange = nil
        isComposing = false
        isCancellingMarkedText = false
        lastRenderKey = nil
    }

    func cancelMarkedText() {
        let range = markedSourceRange ?? sourceSelection
        markedSourceRange = nil
        isComposing = false
        isCancellingMarkedText = false
        lastRenderKey = nil
        refresh(preserving: NSRange(location: range.location, length: 0))
        scheduleCompletePendingImageImport()
    }

    func beginCancelMarkedText() { isCancellingMarkedText = true }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if isFindReplacementBatch { return true }
        if isCancellingMarkedText { return false }
        guard !isApplyingProjection, !isComposing else { return isComposing }
        guard let replacement = replacementString else { return false }
        self.textView?.finishTableCellEditing(keepingSelection: true)
        guard let projection else { return false }
        let sourceRange = sourceRange(forDisplayRange: affectedCharRange, projection: projection)
        apply(TextEdit(range: sourceRange, replacement: replacement),
              selection: NSRange(location: sourceRange.location + replacement.utf16.count, length: 0), openBlock: true)
        return false
    }

    func textView(_ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        if isFindReplacementBatch { return true }
        if isCancellingMarkedText { return false }
        guard !isApplyingProjection, !isComposing else { return isComposing }
        guard let replacements = replacementStrings, replacements.count >= affectedRanges.count else { return false }
        guard !affectedRanges.isEmpty else { return false }
        self.textView?.finishTableCellEditing(keepingSelection: true)
        guard let projection else { return false }
        var pairs: [(range: NSRange, replacement: String)] = []
        for (index, value) in affectedRanges.enumerated() {
            let range = sourceRange(forDisplayRange: value.rangeValue, projection: projection)
            pairs.append((range, replacements[index]))
        }
        // One transaction: EditTransaction applies edits in reverse order and commit() registers one undo.
        pairs.sort { $0.range.location < $1.range.location }
        var delta = 0
        for pair in pairs.dropLast() { delta += pair.replacement.utf16.count - pair.range.length }
        let last = pairs[pairs.count - 1]
        let caret = last.range.location + delta + last.replacement.utf16.count
        apply(EditTransaction(edits: pairs.map { TextEdit(range: $0.range, replacement: $0.replacement) },
                              selection: NSRange(location: caret, length: 0)), openBlock: true)
        return false
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        syncFindBarVisibility()
        guard !isApplyingProjection, !isComposing, !isFindReplacementBatch else { return }
        if let step = typingStep {
            let selection = sourceSelection
            if selection.length != 0 || selection.location != step.caret { typingStep = nil }
        }
        if pendingImageImportIsUnconfirmed { pendingImageImport = nil; pendingImageImportIsUnconfirmed = false }
        if automaticBlock != nil, !editingBlockContains(sourceSelection) {
            let selection = sourceSelection
            editingBlockRange = nil
            automaticBlock = nil
            lastRenderKey = nil
            refresh(preserving: selection)
            updateCommandAvailability()
            return
        }
        refresh()
        updateCommandAvailability()
    }

    func textView(_ textView: NSTextView, clickedOn attachmentCell: any NSTextAttachmentCellProtocol, in cellFrame: NSRect, at characterIndex: Int) {
        guard let storage = textView.textStorage,
              characterIndex >= 0, characterIndex < storage.length,
              let attachment = storage.attribute(.attachment, at: characterIndex, effectiveRange: nil) as? MarkdownTaskAttachment else { return }
        attachment.onToggle()
    }

    func replaceSource(_ range: NSRange, _ replacement: String, expectedRevision: UInt64) {
        // Renderer callbacks carry source ranges captured from this render.
        guard expectedRevision == sourceRevision || expectedRevision == liveCellEdit?.revision else { return }
        textView?.publishActiveTableCell()
        // A table rendered before the open cell was typed into would overwrite that typing.
        let isStaleTable = expectedRevision != sourceRevision && range == liveCellEdit?.originalRange
        guard !isStaleTable, let targetRange = blockRange(range, from: expectedRevision) else { return }
        textView?.finishTableCellEditing()
        guard let projection, projection.analysis.source == source,
              targetRange.location >= 0, targetRange.length >= 0, NSMaxRange(targetRange) <= (source as NSString).length else { return }
        let postEditLength = (source as NSString).length - targetRange.length + replacement.utf16.count
        let updatedSelection: NSRange
        if let table = projection.analysis.tables.first(where: { $0.range == targetRange }) {
            // Programmatic edits keep the caret just after the updated table.
            let newRange = NSRange(location: table.range.location, length: replacement.utf16.count)
            let caret = min(postEditLength, NSMaxRange(newRange))
            updatedSelection = NSRange(location: caret, length: 0)
        } else if projection.analysis.listItems.contains(where: { $0.checkboxRange == targetRange }) {
            // Keep the caret where it was, mapped through the edit; inside the marker means just after it.
            let delta = (replacement as NSString).length - targetRange.length
            let previous = sourceSelection
            let mapped: Int
            if previous.location >= NSMaxRange(targetRange) { mapped = previous.location + delta }
            else if previous.location > targetRange.location { mapped = NSMaxRange(targetRange) + delta }
            else { mapped = previous.location }
            updatedSelection = NSRange(location: min(max(0, mapped), postEditLength), length: 0)
        } else {
            updatedSelection = NSRange(location: targetRange.location + replacement.utf16.count, length: 0)
        }
        apply(TextEdit(range: targetRange, replacement: replacement), selection: updatedSelection)
    }

    func handleInsert(_ value: String, replacementRange: NSRange) -> Bool {
        insert(value, replacementRange: replacementRange, typingCharacter: nil)
    }

    func handleTyping(_ value: String, replacementRange: NSRange) -> Bool {
        guard value.count == 1, replacementRange.location == NSNotFound, !isMarkedTextActive,
              let character = value.first else {
            return handleInsert(value, replacementRange: replacementRange)
        }
        return insert(value, replacementRange: replacementRange, typingCharacter: character)
    }

    private func insert(_ value: String, replacementRange: NSRange, typingCharacter: Character?) -> Bool {
        textView?.finishTableCellEditing(keepingSelection: replacementRange.location != NSNotFound)
        guard !isComposing, let projection else { return false }
        let selection = replacementRange.location == NSNotFound ? sourceSelection : sourceRange(forDisplayRange: replacementRange, projection: projection)
        if takesLiteralInput(at: selection) {
            apply(TextEdit(range: selection, replacement: value), selection: NSRange(location: selection.location + value.utf16.count, length: 0), openBlock: true, typingCharacter: typingCharacter)
            return true
        }
        if let transaction = MarkdownEditing.typedText(value, source: source, selection: selection) {
            apply(transaction, openBlock: true, typingCharacter: typingCharacter)
            return true
        }
        apply(TextEdit(range: selection, replacement: value), selection: NSRange(location: selection.location + value.utf16.count, length: 0), openBlock: true, typingCharacter: typingCharacter)
        return true
    }

    func handleCommand(_ command: Selector) -> Bool {
        textView?.finishTableCellEditing()
        // Let AppKit's text input client finish or cancel marked composition first.
        if isComposing || textView?.hasMarkedText() == true { return false }
        let selection = sourceSelection
        if takesLiteralInput(at: selection),
           command == #selector(NSResponder.insertNewline(_:)) || command == #selector(NSResponder.insertTab(_:)) {
            let value = command == #selector(NSResponder.insertNewline(_:)) ? lineBreak(at: selection.location) : "\t"
            apply(TextEdit(range: selection, replacement: value), selection: NSRange(location: selection.location + value.utf16.count, length: 0), openBlock: true)
            return true
        }
        if command == #selector(NSResponder.insertNewline(_:)) {
            if let transaction = MarkdownEditing.command(.newline, source: source, selection: selection, analysis: currentAnalysis) { apply(transaction, openBlock: true) }
            else {
                let value = lineBreak(at: selection.location)
                apply(TextEdit(range: selection, replacement: value), selection: NSRange(location: selection.location + value.utf16.count, length: 0), openBlock: true)
            }
            return true
        }
        if selection.length == 0,
           command == #selector(NSResponder.deleteBackward(_:)) || command == #selector(NSResponder.deleteForward(_:)) {
            let analysis = currentAnalysis
            let backward = command == #selector(NSResponder.deleteBackward(_:))
            if let checkboxRange = analysis.listItems.compactMap(\.checkboxRange).first(where: { range in
                selection.location == (backward ? NSMaxRange(range) : range.location)
            }) {
                apply(TextEdit(range: checkboxRange, replacement: ""),
                      selection: NSRange(location: checkboxRange.location, length: 0), openBlock: true)
                return true
            }
        }
        if (command == #selector(NSResponder.deleteBackward(_:)) || command == #selector(NSResponder.deleteForward(_:))),
           let range = adjacentAttachmentSource(backward: command == #selector(NSResponder.deleteBackward(_:))) {
            apply(TextEdit(range: range, replacement: ""), selection: NSRange(location: range.location, length: 0), openBlock: true)
            return true
        }
        if command == #selector(NSResponder.deleteBackward(_:)) {
            // Brackets are not paired in code, so they are not deleted in pairs there either.
            if !takesLiteralInput(at: selection), let transaction = MarkdownEditing.deleteBackward(source: source, selection: selection) { apply(transaction, openBlock: true) }
            else if selection.length > 0 { apply(TextEdit(range: selection, replacement: ""), selection: NSRange(location: selection.location, length: 0), openBlock: true) }
            else if selection.location > 0 {
                let deletion = (source as NSString).rangeOfComposedCharacterSequences(for: NSRange(location: selection.location - 1, length: 1))
                apply(TextEdit(range: deletion, replacement: ""), selection: NSRange(location: deletion.location, length: 0), openBlock: true)
            }
            return true
        }
        if command == #selector(NSResponder.insertTab(_:)) || command == #selector(NSResponder.insertBacktab(_:)) {
            let analysis = currentAnalysis
            let inList = analysis.listItems.contains { item in
                selection.length == 0
                    ? selection.location >= item.range.location && selection.location <= NSMaxRange(item.range)
                    : NSIntersectionRange(selection, item.range).length > 0
            }
            if let transaction = MarkdownEditing.command(command == #selector(NSResponder.insertTab(_:)) ? .indent : .outdent, source: source, selection: selection, analysis: analysis) {
                apply(transaction, openBlock: true)
                return true
            }
            if inList { return true }
            if command == #selector(NSResponder.insertTab(_:)), selection.length == 0 {
                apply(TextEdit(range: selection, replacement: "\t"), selection: NSRange(location: selection.location + 1, length: 0), openBlock: true)
                return true
            }
            return false
        }
        return false
    }

    private func lineBreak(at location: Int) -> String {
        let ns = source as NSString
        let length = ns.length
        let point = min(max(0, location), length)
        var lineStart = point
        while lineStart > 0 {
            let previous = ns.character(at: lineStart - 1)
            if previous == 0x0A { break }
            if previous == 0x0D {
                if lineStart < length, ns.character(at: lineStart) == 0x0A { lineStart += 1 }
                break
            }
            lineStart -= 1
        }
        if lineStart >= 2, ns.character(at: lineStart - 2) == 0x0D, ns.character(at: lineStart - 1) == 0x0A { return "\r\n" }
        if lineStart >= 1 {
            let previous = ns.character(at: lineStart - 1)
            if previous == 0x0D { return "\r" }
            if previous == 0x0A { return "\n" }
        }
        var index = lineStart
        while index < length {
            let character = ns.character(at: index)
            if character == 0x0D {
                if index + 1 < length, ns.character(at: index + 1) == 0x0A { return "\r\n" }
                return "\r"
            }
            if character == 0x0A { return "\n" }
            index += 1
        }
        return "\n"
    }

    /// Whole source range of a rendered image/table/rule directly before or after an empty caret.
    private func adjacentAttachmentSource(backward: Bool) -> NSRange? {
        guard let view = textView, let projection else { return nil }
        let display = view.selectedRange()
        guard display.length == 0 else { return nil }
        for segment in projection.segments {
            guard case .attachment(let kind) = segment.kind else { continue }
            switch kind {
            case .image, .table, .code, .thematicBreak: break
            case .task: continue
            }
            let edge = backward ? NSMaxRange(segment.displayRange) : segment.displayRange.location
            if edge == display.location, segment.displayRange.length > 0 {
                let length = (source as NSString).length
                guard NSMaxRange(segment.sourceRange) <= length else { return nil }
                return segment.sourceRange
            }
        }
        return nil
    }

    func perform(_ command: MarkdownCommand) {
        textView?.finishTableCellEditing()
        guard let transaction = MarkdownEditing.command(command, source: source, selection: sourceSelection, analysis: currentAnalysis) else { return }
        apply(transaction, openBlock: true)
    }

    func copySelection() -> String {
        guard projection != nil else { return "" }
        let range = sourceSelection
        guard NSMaxRange(range) <= (source as NSString).length else { return "" }
        return (source as NSString).substring(with: range)
    }

    func showFind() { textView?.findUsingFindBar(nil) }
}
