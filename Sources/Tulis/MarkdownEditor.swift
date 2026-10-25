import AppKit
import SwiftUI
import TulisCore

/// NSTextView is a display projection. `Coordinator.source` is the only editable document value.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var documentURL: URL? = nil
    var commandTarget: EditorCommandTarget? = nil

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, documentURL: documentURL, commandTarget: commandTarget) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = EditorTheme.canvasColor
        let view = EditorTextView(usingTextLayoutManager: true)
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.isRichText = true // required for projection-only attachments; source input remains plain text.
        view.importsGraphics = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.drawsBackground = true
        view.backgroundColor = EditorTheme.canvasColor
        view.textContainerInset = EditorTheme.canvasInsets(viewportWidth: 0)
        view.font = EditorTheme.bodyFont
        view.delegate = context.coordinator
        view.handler = context.coordinator
        scroll.documentView = view
        context.coordinator.attach(view, scrollView: scroll)
        context.coordinator.refresh()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.bind(commandTarget: commandTarget)
        context.coordinator.synchronize(source: text, documentURL: documentURL)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, EditorTextViewHandler {
        var text: Binding<String>
        var source: String
        var documentURL: URL?
        private weak var commandTarget: EditorCommandTarget?
        private var availabilityUpdateScheduled = false
        private var findBarObservation: NSKeyValueObservation?
        private weak var scrollView: NSScrollView?
        private var lastFindBarVisible = false
        private var lastCanvasWidth: CGFloat = 0
        private var pendingImageImport: (data: Data, ext: String, range: NSRange, date: Date)?
        /// True when no NSDocument save callback confirms the save, so the import is only a best-effort fallback.
        private var pendingImageImportIsUnconfirmed = false
        private var pendingSaveImport: (data: Data, ext: String, range: NSRange)?
        private static let pendingImportLifetime: TimeInterval = 60
        weak var textView: EditorTextView?
        private let presentation = EditorPresentation()
        private var projection: MarkdownProjection?
        private var analysisCache: (revision: UInt64, analysis: MarkdownAnalysis)?
        private(set) var lastRenderKey: String?
        private var isApplyingProjection = false
        private var isComposing = false
        private var isCancellingMarkedText = false
        private var markedSourceRange: NSRange?
        private var isMarkedTextActive: Bool { isComposing || markedSourceRange != nil }
        private var revealAll = false
        private(set) var editingBlockRange: NSRange?

        private var liveCellEdit: (originalRange: NSRange, range: NSRange, revision: UInt64, changed: Bool)?

        /// Current range of a table cell session's table, shared with its single undo step.
        private final class SessionRange {
            var range: NSRange
            init(_ range: NSRange) { self.range = range }
        }
        private var liveCellUndoRange: SessionRange?

        /// Shows modal alerts; replaceable so tests never block on a real modal.
        var presentAlert: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
        /// Total UTF-16 units held by registered undo payloads (replacement + replaced fragment).
        private(set) var undoPayloadUTF16Units = 0

        func beginTableCellEditing(_ range: NSRange) -> Bool {
            guard !isMarkedTextActive, projection?.analysis.source == source,
                  range.location >= 0, NSMaxRange(range) <= source.utf16.count else { return false }
            liveCellEdit = (range, range, sourceRevision, false)
            liveCellUndoRange = nil
            return true
        }

        func publishTableCell(_ replacement: String) {
            guard var edit = liveCellEdit else { return }
            let newSource = (source as NSString).replacingCharacters(in: edit.range, with: replacement)
            guard newSource != source else { return }
            if !edit.changed {
                // One undo step per session: it restores the original table fragment at the table's current range.
                let original = (source as NSString).substring(with: edit.originalRange)
                let sessionRange = SessionRange(edit.range)
                liveCellUndoRange = sessionRange
                registerUndo(replacing: original, selection: sourceSelection, rangeLength: replacement.utf16.count) { sessionRange.range }
                textView?.undoManager?.setActionName("Edit Table Cell")
                edit.changed = true
            }
            remapEditingBlock(from: source, to: newSource)
            source = newSource
            edit.range.length = replacement.utf16.count
            liveCellEdit = edit
            liveCellUndoRange?.range = edit.range
            sourceRevision &+= 1
            text.wrappedValue = newSource
            // FileDocument may snapshot now. Defer projection/layout until the
            // cell editor ends so saves never rebuild the active native control.
        }

        func finishTableCellEditing() {
            guard let edit = liveCellEdit else { return }
            liveCellEdit = nil
            refresh(preserving: NSRange(location: NSMaxRange(edit.range), length: 0))
        }

        private func blockRange(_ range: NSRange, from revision: UInt64) -> NSRange? {
            if revision == sourceRevision { return range }
            guard let edit = liveCellEdit, revision == edit.revision else { return nil }
            if range == edit.originalRange { return edit.range }
            if range.location >= NSMaxRange(edit.originalRange) {
                return NSRange(location: range.location + edit.range.length - edit.originalRange.length, length: range.length)
            }
            return NSMaxRange(range) <= edit.originalRange.location ? range : nil
        }

        func beginBlockEditing(_ range: NSRange) {
            guard !isMarkedTextActive, range.location >= 0, NSMaxRange(range) <= source.utf16.count else { return }
            textView?.finishTableCellEditing()
            editingBlockRange = range
            lastRenderKey = nil
            refresh(preserving: NSRange(location: range.location, length: 0))
            textView?.window?.makeFirstResponder(textView)
            textView?.scrollRangeToVisible(textView?.selectedRange() ?? .init(location: 0, length: 0))
        }

        func finishBlockEditing() {
            textView?.finishTableCellEditing()
            guard !isMarkedTextActive, let range = editingBlockRange else { return }
            let selection = sourceSelection
            let outside = selection.location < range.location || selection.location > NSMaxRange(range)
            editingBlockRange = nil
            lastRenderKey = nil
            refresh(preserving: outside ? selection : NSRange(location: min(NSMaxRange(range), source.utf16.count), length: 0))
            textView?.window?.makeFirstResponder(textView)
        }

        /// Track the editing region through every canonical source mutation, including
        /// IME and Undo. It must survive temporarily invalid tables/fences/image syntax.
        private func remapEditingBlock(from old: String, to new: String) {
            guard let range = editingBlockRange else { return }
            let before = old as NSString, after = new as NSString
            var prefix = 0
            while prefix < min(before.length, after.length), before.character(at: prefix) == after.character(at: prefix) { prefix += 1 }
            var suffix = 0
            while suffix < min(before.length, after.length) - prefix,
                  before.character(at: before.length - suffix - 1) == after.character(at: after.length - suffix - 1) { suffix += 1 }
            let oldEnd = before.length - suffix
            let delta = after.length - before.length
            if oldEnd < range.location {
                editingBlockRange = NSRange(location: range.location + delta, length: range.length)
            } else if prefix <= NSMaxRange(range) {
                let start = min(range.location, prefix)
                let end = max(prefix + (after.length - prefix - suffix), NSMaxRange(range) + delta)
                editingBlockRange = NSRange(location: start, length: max(0, min(after.length, end) - start))
            }
            if editingBlockRange?.length == 0 { editingBlockRange = nil }
        }

        private(set) var sourceRevision: UInt64 = 0
        private var isFindReplacementBatch = false
        private var findBatchSource: String?
        private var findBatchSelection: NSRange?
        private var findBatchAllowsUndo = true
        private var assetGeneration: UInt64 = 0
        init(text: Binding<String>, documentURL: URL?, commandTarget: EditorCommandTarget? = nil) {
            self.text = text
            self.source = text.wrappedValue
            self.documentURL = documentURL
            self.commandTarget = commandTarget
            super.init()
            commandTarget?.coordinator = self
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        func attach(_ view: EditorTextView, scrollView scroll: NSScrollView? = nil) {
            textView = view
            scrollView = scroll
            findBarObservation = nil
            NotificationCenter.default.removeObserver(self, name: NSClipView.boundsDidChangeNotification, object: nil)
            lastCanvasWidth = 0
            if let scroll {
                lastFindBarVisible = scroll.isFindBarVisible
                findBarObservation = scroll.observe(\.isFindBarVisible, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.syncFindBarVisibility() }
                }
                scroll.contentView.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(canvasBoundsDidChange(_:)),
                    name: NSClipView.boundsDidChangeNotification,
                    object: scroll.contentView
                )
                updateCanvasInsets(viewportWidth: scroll.contentView.bounds.width)
            }
            updateCommandAvailability()
        }

        @objc private func canvasBoundsDidChange(_ notification: Notification) {
            guard let clipView = notification.object as? NSClipView else { return }
            textView?.repositionBlockControls()
            updateCanvasInsets(viewportWidth: clipView.bounds.width)
        }

        private func updateCanvasInsets(viewportWidth: CGFloat) {
            guard viewportWidth.isFinite, viewportWidth > 0,
                  abs(viewportWidth - lastCanvasWidth) >= 0.5,
                  let view = textView, let scroll = scrollView else { return }
            lastCanvasWidth = viewportWidth
            let insets = EditorTheme.canvasInsets(viewportWidth: viewportWidth)
            guard view.textContainerInset != insets else { return }
            let scrollAnchor = ScrollAnchor.capture(
                view: view,
                scrollView: scroll,
                caretRange: view.selectedRange(),
                sourceLocationForDisplay: { [weak self] location in
                    guard let self, let projection = self.projection else { return nil }
                    return self.sourceRange(forDisplayRange: NSRange(location: location, length: 0),
                                            projection: projection).location
                }
            )
            view.textContainerInset = insets
            view.layoutSubtreeIfNeeded()
            scroll.contentView.layoutSubtreeIfNeeded()
            if let projection {
                scrollAnchor?.restore(view: view, scrollView: scroll) { sourceLocation in
                    projection.displayRange(forSourceRange: NSRange(location: sourceLocation, length: 0))?.location
                }
            }
        }

        func bind(commandTarget target: EditorCommandTarget?) {
            guard let target, commandTarget !== target else { return }
            commandTarget = target
            target.coordinator = self
            updateCommandAvailability()
        }

        func editorWindowDidChange() {
            presentation.invalidateAssets()
            if textView?.window != nil {
                lastCanvasWidth = 0
                editorViewportDidChange()
            }
            updateCommandAvailability()
            scheduleCompletePendingImageImport()
        }

        func editorViewportDidChange() {
            updateCanvasInsets(viewportWidth: scrollView?.contentView.bounds.width ?? 0)
        }

        /// The find bar's own Done button and Escape bypass performTextFinderAction.
        private func syncFindBarVisibility() {
            guard let scroll = scrollView else { return }
            let visible = scroll.isFindBarVisible
            guard visible != lastFindBarVisible else { return }
            lastFindBarVisible = visible
            setFindVisible(visible)
        }

        /// Deferred so @Published values never change during a SwiftUI view update.
        private func updateCommandAvailability() {
            guard commandTarget != nil, !availabilityUpdateScheduled else { return }
            availabilityUpdateScheduled = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.availabilityUpdateScheduled = false
                    self.commandTarget?.update(isActive: self.textView?.window != nil,
                                               hasSelection: self.sourceSelection.length > 0)
                }
            }
        }

        func synchronize(source value: String, documentURL newDocumentURL: URL?) {
            let sourceChanged = value != source
            let urlChanged = newDocumentURL != documentURL
            guard sourceChanged || urlChanged else { return }
            documentURL = newDocumentURL
            if sourceChanged {
                textView?.finishTableCellEditing(notify: false)
                liveCellEdit = nil
                liveCellUndoRange = nil
                if isMarkedTextActive { discardMarkedComposition() }
                editingBlockRange = nil
                pendingImageImport = nil
                pendingImageImportIsUnconfirmed = false
                pendingSaveImport = nil
                source = value
                sourceRevision &+= 1
                analysisCache = nil
                // A SwiftUI document replacement establishes a new undo baseline.
                textView?.undoManager?.removeAllActions()
            }
            if urlChanged { assetGeneration &+= 1 }
            lastRenderKey = nil
            refresh()
            if urlChanged { scheduleCompletePendingImageImport() }
        }

        func refresh(preserving selection: NSRange? = nil) {
            guard let view = textView, !isComposing, liveCellEdit == nil else { return }
            let currentSelection = selection ?? sourceSelection
            let analysis = currentAnalysis
            let renderKey = makeRenderKey(analysis: analysis, selection: currentSelection)
            if renderKey == lastRenderKey, let projection {
                self.projection = projection
                setDisplaySelection(currentSelection, in: projection, view: view)
                updateCommandAvailability()
                return
            }
            let renderRevision = sourceRevision
            let renderURL = documentURL
            let renderAssetGeneration = assetGeneration
            let rendered = presentation.render(analysis: analysis, selection: currentSelection,
                                               documentURL: documentURL, revealAll: revealAll,
                                               editingBlockRange: revealAll ? nil : editingBlockRange,
                                               onEditBlock: { [weak self] range in
                guard let self, let currentRange = self.blockRange(range, from: renderRevision) else { return }
                self.beginBlockEditing(currentRange)
            },
                                               onAssetsReady: { [weak self] in
                guard let self, self.sourceRevision == renderRevision, self.documentURL == renderURL,
                      self.assetGeneration == renderAssetGeneration else { return }
                self.lastRenderKey = nil
                self.refresh()
            }) { [weak self] range, replacement in
                self?.replaceSource(range, replacement, expectedRevision: renderRevision)
            }
            var blockControls: [EditorBlockControl] = []
            rendered.text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.text.length)) { value, range, _ in
                let preview: MarkdownBlockPreview?
                if let table = value as? MarkdownTableAttachment { preview = table.preview }
                else { preview = (value as? MarkdownBlockAttachment)?.preview }
                guard let preview, let attachment = value as? NSTextAttachment else { return }
                blockControls.append(EditorBlockControl(identity: ObjectIdentifier(attachment), location: range.location, preview: preview, table: value as? MarkdownTableAttachment))
            }
            var hasCodeDecorations = false
            if rendered.text.length > 0 {
                let fullRange = NSRange(location: 0, length: rendered.text.length)
                for key in [NSAttributedString.Key.tulisCodeBlock, .tulisInlineCode] {
                    rendered.text.enumerateAttribute(key, in: fullRange) { value, _, stop in
                        guard value != nil else { return }
                        hasCodeDecorations = true
                        stop.pointee = true
                    }
                    if hasCodeDecorations { break }
                }
            }
            view.setCodeFragmentDelegateEnabled(hasCodeDecorations)
            let scrollAnchor = ScrollAnchor.capture(
                view: view,
                scrollView: scrollView,
                caretRange: view.selectedRange(),
                sourceLocationForDisplay: { [weak self] location in
                    guard let self, let currentProjection = self.projection else { return nil }
                    return self.sourceRange(forDisplayRange: NSRange(location: location, length: 0),
                                            projection: currentProjection).location
                }
            )
            projection = rendered.projection
            lastRenderKey = renderKey
            isApplyingProjection = true
            view.textStorage?.applyIncrementally(rendered.text)
            setDisplaySelection(currentSelection, in: rendered.projection, view: view)
            view.typingAttributes = editingBlockRange == nil ? EditorTheme.baseAttributes : EditorTheme.codeBlockAttributes
            view.configureBlockControls(blockControls)
            view.configureBlockEditing(location: revealAll ? nil : editingBlockRange.flatMap {
                rendered.projection.displayRange(forSourceRange: NSRange(location: $0.location, length: 0))?.location
            }, onDone: { [weak self] in self?.finishBlockEditing() })
            isApplyingProjection = false
            if let scrollAnchor {
                // Restore the source anchor after projection layout has settled.
                view.layoutSubtreeIfNeeded()
                scrollView?.contentView.layoutSubtreeIfNeeded()
                scrollAnchor.restore(view: view, scrollView: scrollView) { sourceLocation in
                    rendered.projection.displayRange(forSourceRange: NSRange(location: sourceLocation, length: 0))?.location
                }
            }
            updateCommandAvailability()
        }

        private func setDisplaySelection(_ selection: NSRange, in projection: MarkdownProjection, view: NSTextView) {
            let displaySelection = projection.displayRange(forSourceRange: selection) ?? NSRange(location: 0, length: 0)
            let length = projection.string.utf16.count
            if displaySelection.location <= length, displaySelection.length <= length - displaySelection.location {
                guard view.selectedRange() != displaySelection else { return }
                isApplyingProjection = true
                view.setSelectedRange(displaySelection)
                isApplyingProjection = false
            }
        }

        /// Cached parse of `source`; reparsed only after the source changed.
        private var currentAnalysis: MarkdownAnalysis {
            if let cached = analysisCache, cached.revision == sourceRevision { return cached.analysis }
            let analysis = MarkdownAnalysis(source: source)
            analysisCache = (sourceRevision, analysis)
            return analysis
        }

        /// Only constructs that can change the projection when activated take part in the key.
        private func makeRenderKey(analysis: MarkdownAnalysis, selection: NSRange) -> String {
            func active(_ range: NSRange) -> Bool {
                if selection.length > 0 { return NSIntersectionRange(range, selection).length > 0 }
                return selection.location >= range.location && selection.location <= NSMaxRange(range)
            }
            var key = "\(editingBlockRange?.description ?? "")|\(sourceRevision)|\(documentURL?.absoluteString ?? "")|\(revealAll)"
            func append(_ tag: String, _ id: Int) { key += "|\(tag)\(id)" }
            let revealing = analysis.revealingBlockIDs
            for block in analysis.blocks where revealing.contains(block.id) && active(block.range) { append("b", block.id) }
            for item in analysis.listItems where active(item.range) { append("l", item.id) }
            for (index, image) in analysis.images.enumerated() where active(image.range) { append("i", index) }
            for (index, table) in analysis.tables.enumerated() where active(table.range) { append("t", index) }
            for (index, rule) in analysis.thematicBreaks.enumerated() where active(rule) { append("r", index) }
            return key
        }

        private var sourceSelection: NSRange {
            guard let view = textView, let projection else { return NSRange(location: 0, length: 0) }
            return sourceRange(forDisplayRange: view.selectedRange(), projection: projection)
        }

        private func sourceRange(forDisplayRange displayRange: NSRange, projection: MarkdownProjection) -> NSRange {
            if displayRange.length == 0 {
                return projection.sourceRange(forDisplayRange: displayRange, affinity: .trailing)
                    ?? NSRange(location: 0, length: 0)
            }
            let start = projection.sourceRange(forDisplayRange: NSRange(location: displayRange.location, length: 0), affinity: .leading)?.location
                ?? displayRange.location
            let end = projection.sourceRange(forDisplayRange: NSRange(location: NSMaxRange(displayRange), length: 0), affinity: .trailing).map(NSMaxRange)
                ?? NSMaxRange(displayRange)
            let sourceLength = (source as NSString).length
            let boundedStart = min(max(0, start), sourceLength)
            let boundedEnd = min(max(boundedStart, end), sourceLength)
            return NSRange(location: boundedStart, length: boundedEnd - boundedStart)
        }

        func textDidChange(_ notification: Notification) {
            guard let view = textView, !isApplyingProjection else { return }
            if isCancellingMarkedText { return }
            if isFindReplacementBatch { return }
            if markedSourceRange != nil { isComposing = true; return }
            isComposing = view.hasMarkedText()
            if !isComposing { refresh() }
        }

        func beginMarkedText(replacementRange: NSRange) {
            guard markedSourceRange == nil, let projection else { return }
            let displayRange = replacementRange.location == NSNotFound ? textView?.selectedRange() ?? NSRange(location: 0, length: 0) : replacementRange
            markedSourceRange = sourceRange(forDisplayRange: displayRange, projection: projection)
            isComposing = true
        }

        func commitMarkedText(_ value: String) {
            guard let range = markedSourceRange else { return }
            markedSourceRange = nil
            isComposing = false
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
            apply(EditTransaction(edits: [edit], selection: selection), preservingPendingImport: true)
            scheduleCompletePendingImageImport()
        }

        /// Cancels any in-flight IME state without committing it, then renders the caller's source.
        private func discardMarkedComposition() {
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
            guard !isApplyingProjection, !isComposing, let projection else { return isComposing }
            let sourceRange = sourceRange(forDisplayRange: affectedCharRange, projection: projection)
            let replacement = replacementString ?? ""
            apply(TextEdit(range: sourceRange, replacement: replacement),
                  selection: NSRange(location: sourceRange.location + replacement.utf16.count, length: 0))
            return false
        }

        func textView(_ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
            if isFindReplacementBatch { return true }
            if isCancellingMarkedText { return false }
            guard !isApplyingProjection, !isComposing, let projection else { return isComposing }
            guard !affectedRanges.isEmpty else { return false }
            let replacements = replacementStrings ?? []
            var pairs: [(range: NSRange, replacement: String)] = []
            for (index, value) in affectedRanges.enumerated() {
                let range = sourceRange(forDisplayRange: value.rangeValue, projection: projection)
                pairs.append((range, index < replacements.count ? replacements[index] : (replacements.count == 1 ? replacements[0] : "")))
            }
            // One transaction: EditTransaction applies edits in reverse order and commit() registers one undo.
            pairs.sort { $0.range.location < $1.range.location }
            var delta = 0
            for pair in pairs.dropLast() { delta += pair.replacement.utf16.count - pair.range.length }
            let last = pairs[pairs.count - 1]
            let caret = last.range.location + delta + last.replacement.utf16.count
            apply(EditTransaction(edits: pairs.map { TextEdit(range: $0.range, replacement: $0.replacement) },
                                  selection: NSRange(location: caret, length: 0)))
            return false
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            syncFindBarVisibility()
            guard !isApplyingProjection, !isComposing, !isFindReplacementBatch else { return }
            if pendingImageImportIsUnconfirmed { pendingImageImport = nil; pendingImageImportIsUnconfirmed = false }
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
            guard expectedRevision == sourceRevision, let projection, projection.analysis.source == source,
                  range.location >= 0, range.length >= 0, NSMaxRange(range) <= (source as NSString).length else { return }
            let postEditLength = (source as NSString).length - range.length + replacement.utf16.count
            let updatedSelection: NSRange
            if let table = projection.analysis.tables.first(where: { $0.range == range }) {
                // Programmatic edits keep the caret just after the updated table.
                let newRange = NSRange(location: table.range.location, length: replacement.utf16.count)
                let caret = min(postEditLength, NSMaxRange(newRange))
                updatedSelection = NSRange(location: caret, length: 0)
            } else if projection.analysis.listItems.contains(where: { $0.checkboxRange == range }) {
                // Keep the caret where it was, mapped through the edit; inside the marker means just after it.
                let delta = (replacement as NSString).length - range.length
                let previous = sourceSelection
                let mapped: Int
                if previous.location >= NSMaxRange(range) { mapped = previous.location + delta }
                else if previous.location > range.location { mapped = NSMaxRange(range) + delta }
                else { mapped = previous.location }
                updatedSelection = NSRange(location: min(max(0, mapped), postEditLength), length: 0)
            } else {
                updatedSelection = NSRange(location: range.location + replacement.utf16.count, length: 0)
            }
            apply(TextEdit(range: range, replacement: replacement), selection: updatedSelection)
        }

        func handleInsert(_ value: String, replacementRange: NSRange) -> Bool {
            textView?.finishTableCellEditing()
            guard !isComposing, let projection else { return false }
            let selection = replacementRange.location == NSNotFound ? sourceSelection : sourceRange(forDisplayRange: replacementRange, projection: projection)
            if let range = editingBlockRange, selection.location >= range.location, NSMaxRange(selection) <= NSMaxRange(range) {
                apply(TextEdit(range: selection, replacement: value), selection: NSRange(location: selection.location + value.utf16.count, length: 0))
                return true
            }
            if let transaction = MarkdownEditing.typedText(value, source: source, selection: selection) {
                apply(transaction)
                return true
            }
            apply(TextEdit(range: selection, replacement: value), selection: NSRange(location: selection.location + value.utf16.count, length: 0))
            return true
        }

        func handleCommand(_ command: Selector) -> Bool {
            textView?.finishTableCellEditing()
            // Let AppKit's text input client finish or cancel marked composition first.
            if isComposing || textView?.hasMarkedText() == true { return false }
            let selection = sourceSelection
            if let range = editingBlockRange, selection.location >= range.location, NSMaxRange(selection) <= NSMaxRange(range),
               command == #selector(NSResponder.insertNewline(_:)) || command == #selector(NSResponder.insertTab(_:)) {
                let value = command == #selector(NSResponder.insertNewline(_:)) ? (source.contains("\r\n") ? "\r\n" : "\n") : "\t"
                apply(TextEdit(range: selection, replacement: value), selection: NSRange(location: selection.location + value.utf16.count, length: 0))
                return true
            }
            if command == #selector(NSResponder.insertNewline(_:)) {
                if let transaction = MarkdownEditing.command(.newline, source: source, selection: selection, analysis: currentAnalysis) { apply(transaction) }
                else { apply(TextEdit(range: selection, replacement: "\n"), selection: NSRange(location: selection.location + 1, length: 0)) }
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
                          selection: NSRange(location: checkboxRange.location, length: 0))
                    return true
                }
            }
            if (command == #selector(NSResponder.deleteBackward(_:)) || command == #selector(NSResponder.deleteForward(_:))),
               let range = adjacentAttachmentSource(backward: command == #selector(NSResponder.deleteBackward(_:))) {
                apply(TextEdit(range: range, replacement: ""), selection: NSRange(location: range.location, length: 0))
                return true
            }
            if command == #selector(NSResponder.deleteBackward(_:)) {
                if let transaction = MarkdownEditing.deleteBackward(source: source, selection: selection) { apply(transaction) }
                else if selection.length > 0 { apply(TextEdit(range: selection, replacement: ""), selection: NSRange(location: selection.location, length: 0)) }
                else if selection.location > 0 {
                    let deletion = (source as NSString).rangeOfComposedCharacterSequences(for: NSRange(location: selection.location - 1, length: 1))
                    apply(TextEdit(range: deletion, replacement: ""), selection: NSRange(location: deletion.location, length: 0))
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
                    apply(transaction)
                    return true
                }
                if inList { return true }
                if command == #selector(NSResponder.insertTab(_:)), selection.length == 0 {
                    apply(TextEdit(range: selection, replacement: "\t"), selection: NSRange(location: selection.location + 1, length: 0))
                    return true
                }
                return false
            }
            return false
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
            apply(transaction)
        }

        func showFind() { textView?.findUsingFindBar(nil) }

        func importImage(_ data: Data, ext: String, at selection: NSRange) {
            guard !isMarkedTextActive else { return }
            guard textView != nil else { return }
            guard let projection else { return }
            let sourceRange = sourceRange(forDisplayRange: selection, projection: projection)
            guard let documentURL else {
                let alert = NSAlert(); alert.messageText = "Save this document before adding an image."; alert.addButton(withTitle: "Save…"); alert.addButton(withTitle: "Cancel")
                if presentAlert(alert) == .alertFirstButtonReturn {
                    if let document = textView?.window.flatMap({ NSDocumentController.shared.document(for: $0) }) {
                        // Armed only once the save actually succeeds (see document(_:didSave:contextInfo:)).
                        pendingSaveImport = (data, ext, sourceRange)
                        document.save(withDelegate: self, didSave: #selector(document(_:didSave:contextInfo:)), contextInfo: nil)
                    } else {
                        pendingImageImport = (data, ext, sourceRange, Date())
                        pendingImageImportIsUnconfirmed = true
                        NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
                    }
                }
                return
            }
            do {
                let asset = try MarkdownAssetStore().importImage(data: data, fileExtension: ext, documentURL: documentURL)
                presentation.invalidateAssets()
                apply(TextEdit(range: sourceRange, replacement: asset.markdown), selection: NSRange(location: sourceRange.location + asset.markdown.utf16.count, length: 0))
            } catch {
                let alert = NSAlert(); alert.messageText = "Could not add this image."; alert.informativeText = "The document was left unchanged."; _ = presentAlert(alert)
            }
        }

        @objc func document(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
            guard let saved = pendingSaveImport else { return }
            pendingSaveImport = nil
            guard didSave, document.fileURL != nil else { return }
            pendingImageImport = (saved.data, saved.ext, saved.range, Date())
            pendingImageImportIsUnconfirmed = false
            scheduleCompletePendingImageImport()
        }

        /// Runs on the next main turn so the import never writes state during a SwiftUI view update.
        private func scheduleCompletePendingImageImport() {
            guard pendingImageImport != nil else { return }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.completePendingImageImport() }
            }
        }

        private static func range(_ range: NSRange, after edit: TextEdit) -> NSRange? {
            if NSMaxRange(edit.range) <= range.location {
                let location = range.location + edit.replacement.utf16.count - edit.range.length
                return NSRange(location: location, length: range.length)
            }
            if NSMaxRange(range) <= edit.range.location { return range }
            return nil
        }

        func completePendingImageImport() {
            guard let pending = pendingImageImport else { return }
            guard documentURL != nil, !isMarkedTextActive else { return }
            pendingImageImport = nil
            pendingImageImportIsUnconfirmed = false
            guard Date().timeIntervalSince(pending.date) < Self.pendingImportLifetime,
                  NSMaxRange(pending.range) <= (source as NSString).length,
                  let projection, let view = textView else { return }
            // importImage maps display ranges; convert the saved source range back.
            let display = projection.displayRange(forSourceRange: pending.range) ?? view.selectedRange()
            importImage(pending.data, ext: pending.ext, at: display)
        }

        private func apply(_ transaction: EditTransaction, preservingPendingImport: Bool = false) {
            // IME composition owns the source until it commits or cancels; external edits are rejected.
            guard !isMarkedTextActive else { return }
            if !preservingPendingImport {
                pendingImageImport = nil
                pendingImageImportIsUnconfirmed = false
                pendingSaveImport = nil
            }
            guard let result = transaction.apply(to: source) else { return }
            if result.source == source {
                refresh(preserving: result.selection)
                return
            }
            commit(result.source, selection: result.selection)
        }

        private func apply(_ edit: TextEdit, selection: NSRange) {
            apply(EditTransaction(edits: [edit], selection: selection))
        }

        private func commit(_ newSource: String, selection: NSRange, previousSelection: NSRange? = nil) {
            guard let change = SourceDiff.change(from: source, to: newSource), textView?.undoManager != nil else { return }
            registerUndo(change.inverse, selection: previousSelection ?? sourceSelection)
            textView?.undoManager?.setActionName("Edit Markdown")
            remapEditingBlock(from: source, to: newSource)
            source = newSource
            sourceRevision &+= 1
            text.wrappedValue = newSource
            refresh(preserving: selection)
        }

        /// Registers an undo step that applies `edit` and restores `selection`.
        private func registerUndo(_ edit: TextEdit, selection: NSRange) {
            registerUndo(replacing: edit.replacement, selection: selection, rangeLength: edit.range.length) { edit.range }
        }

        private func registerUndo(replacing replacement: String, selection: NSRange, rangeLength: Int, range: @escaping () -> NSRange) {
            undoPayloadUTF16Units += replacement.utf16.count + rangeLength
            textView?.undoManager?.registerUndo(withTarget: self) { target in
                target.restore(applying: TextEdit(range: range(), replacement: replacement), selection: selection)
            }
        }

        /// Applies an undo/redo edit and registers its inverse, so history only ever holds fragments.
        private func restore(applying edit: TextEdit, selection: NSRange) {
            let cell = textView?.activeTableCell
            let cellSelection = cell?.textView.selectedRange()
            textView?.finishTableCellEditing(notify: false)
            liveCellEdit = nil
            guard let result = EditTransaction(edits: [edit], selection: selection).apply(to: source) else { return }
            let fragment = (source as NSString).substring(with: edit.range)
            registerUndo(TextEdit(range: NSRange(location: edit.range.location, length: edit.replacement.utf16.count),
                                  replacement: fragment), selection: sourceSelection)
            remapEditingBlock(from: source, to: result.source)
            source = result.source
            sourceRevision &+= 1
            text.wrappedValue = result.source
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
                commit(replacement, selection: selection, previousSelection: oldSelection)
            } else {
                refresh(preserving: selection)
            }
        }

        func copySelection() -> String {
            guard projection != nil else { return "" }
            let range = sourceSelection
            guard NSMaxRange(range) <= (source as NSString).length else { return "" }
            return (source as NSString).substring(with: range)
        }
    }
}
