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
        weak var commandTarget: EditorCommandTarget?
        private var availabilityUpdateScheduled = false
        private var findBarObservation: NSKeyValueObservation?
        private weak var scrollView: NSScrollView?
        private var lastFindBarVisible = false
        private var lastCanvasWidth: CGFloat = 0
        var pendingImageImport: (data: Data, ext: String, range: NSRange, date: Date)?
        /// True when no NSDocument save callback confirms the save, so the import is only a best-effort fallback.
        var pendingImageImportIsUnconfirmed = false
        var pendingSaveImport: (data: Data, ext: String, range: NSRange)?
        static let pendingImportLifetime: TimeInterval = 60
        weak var textView: EditorTextView?
        let presentation = EditorPresentation()
        var projection: MarkdownProjection?
        private var analysisCache: (revision: UInt64, analysis: MarkdownAnalysis)?
        var lastRenderKey: String?
        var isApplyingProjection = false
        var isComposing = false
        var isCancellingMarkedText = false
        var markedSourceRange: NSRange?
        var isMarkedTextActive: Bool { isComposing || markedSourceRange != nil }
        var revealAll = false
        var editingBlockRange: NSRange?
        /// Set while `editingBlockRange` was opened by typing in the block. The Edit button leaves it nil.
        var automaticBlock: EditableBlock?

        struct EditableBlock {
            enum Kind { case code, image, table }
            let kind: Kind
            let range: NSRange
            /// The last caret position that belongs to the block. An unclosed fence also owns the blank lines below it.
            let end: Int
        }

        var liveCellEdit: (originalRange: NSRange, range: NSRange, revision: UInt64, changed: Bool)?

        /// Current range of a table cell session's table, shared with its single undo step.
        final class SessionRange {
            var range: NSRange
            /// Changes after the first one, which the document counts separately although they share one Undo step.
            var extraChanges = 0
            init(_ range: NSRange) { self.range = range }
        }
        var liveCellUndoRange: SessionRange?

        final class TypingStep {
            var range: NSRange
            var caret: Int
            var endsInWhitespace: Bool
            /// See `SessionRange.extraChanges`.
            var extraChanges = 0
            init(range: NSRange, caret: Int, endsInWhitespace: Bool) {
                self.range = range
                self.caret = caret
                self.endsInWhitespace = endsInWhitespace
            }
        }
        var typingStep: TypingStep?

        enum CommitUndo {
            case sourceDiff
            case typingStart(TypingStep, original: String, replacementLength: Int)
            case typingExtend(TypingStep, replacementLength: Int)
        }

        /// Shows modal alerts; replaceable so tests never block on a real modal.
        var presentAlert: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
        /// Total UTF-16 units held by registered undo payloads (replacement + replaced fragment).
        var undoPayloadUTF16Units = 0

        var sourceRevision: UInt64 = 0
        var isFindReplacementBatch = false
        var findBatchSource: String?
        var findBatchSelection: NSRange?
        var findBatchAllowsUndo = true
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
        func syncFindBarVisibility() {
            guard let scroll = scrollView else { return }
            let visible = scroll.isFindBarVisible
            guard visible != lastFindBarVisible else { return }
            lastFindBarVisible = visible
            setFindVisible(visible)
        }

        /// Deferred so @Published values never change during a SwiftUI view update.
        func updateCommandAvailability() {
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
            typingStep = nil
            documentURL = newDocumentURL
            if sourceChanged {
                textView?.finishTableCellEditing(notify: false)
                liveCellEdit = nil
                liveCellUndoRange = nil
                if isMarkedTextActive { discardMarkedComposition() }
                editingBlockRange = nil
                automaticBlock = nil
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
            view.setCodeFragmentDelegateEnabled(rendered.hasCodeDecorations)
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
            // Compares attributes only inside `rendered.attributeDirtyRange` when provably safe.
            view.textStorage?.applyIncrementally(rendered)
            setDisplaySelection(currentSelection, in: rendered.projection, view: view)
            view.typingAttributes = editingBlockRange == nil ? EditorTheme.baseAttributes : EditorTheme.codeBlockAttributes
            view.configureBlockControls(rendered.blockControls)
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

        func setDisplaySelection(_ selection: NSRange, in projection: MarkdownProjection, view: NSTextView) {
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
        var currentAnalysis: MarkdownAnalysis {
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

        var sourceSelection: NSRange {
            guard let view = textView, let projection else { return NSRange(location: 0, length: 0) }
            return sourceRange(forDisplayRange: view.selectedRange(), projection: projection)
        }

        func sourceRange(forDisplayRange displayRange: NSRange, projection: MarkdownProjection) -> NSRange {
            if displayRange.length == 0 {
                return projection.sourceRange(forDisplayRange: displayRange, affinity: .trailing)
                    ?? NSRange(location: 0, length: 0)
            }
            let mapped = projection.sourceRange(forSelection: displayRange)
            let start = mapped?.location
                ?? projection.sourceRange(forDisplayRange: NSRange(location: displayRange.location, length: 0), affinity: .leading)?.location
                ?? displayRange.location
            let end = mapped.map(NSMaxRange)
                ?? projection.sourceRange(forDisplayRange: NSRange(location: NSMaxRange(displayRange), length: 0), affinity: .trailing).map(NSMaxRange)
                ?? NSMaxRange(displayRange)
            let sourceLength = (source as NSString).length
            let boundedStart = min(max(0, start), sourceLength)
            let boundedEnd = min(max(boundedStart, end), sourceLength)
            return NSRange(location: boundedStart, length: boundedEnd - boundedStart)
        }
    }
}
