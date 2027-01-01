import AppKit
import TulisCore

@MainActor
protocol EditorTextViewHandler: AnyObject {
    func handleInsert(_ value: String, replacementRange: NSRange) -> Bool
    func handleTyping(_ value: String, replacementRange: NSRange) -> Bool
    func handleCommand(_ command: Selector) -> Bool
    func beginMarkedText(replacementRange: NSRange)
    func commitMarkedText(_ value: String)
    func beginCancelMarkedText()
    func cancelMarkedText()
    func importImage(_ data: Data, ext: String, at selection: NSRange)
    func copySelection() -> String
    func setFindVisible(_ visible: Bool)
    func beginFindReplacement()
    func endFindReplacement()
    func editorWindowDidChange()
    func editorViewportDidChange()
    func beginTableCellEditing(_ range: NSRange) -> Bool
    func publishTableCell(_ replacement: String)
    func finishTableCellEditing(keepingSelection: Bool)
    func perform(_ command: MarkdownCommand)
}

extension EditorTextViewHandler {
    func handleTyping(_ value: String, replacementRange: NSRange) -> Bool {
        handleInsert(value, replacementRange: replacementRange)
    }
    func editorViewportDidChange() {}
    func beginTableCellEditing(_ range: NSRange) -> Bool { false }
    func publishTableCell(_ replacement: String) {}
    func finishTableCellEditing(keepingSelection: Bool) {}
    func perform(_ command: MarkdownCommand) {}
}

/// Native TextKit 2 responder. It delegates mutations so attributed projection text
/// can never become document content by accident.
@MainActor
final class EditorTextView: NSTextView {
    private static let supportedDragTypes: [NSPasteboard.PasteboardType] = [
        .fileURL, .png, .tiff, NSPasteboard.PasteboardType("public.jpeg")
    ]

    weak var handler: EditorTextViewHandler?
    private var blockControls: [EditorBlockControl] = []
    private var blockToolbars: [ObjectIdentifier: EditorBlockToolbar] = [:]

    private(set) var activeTableCell: TableCellEditor?

    func beginTableCellEditing(sourceLocation: Int, row: Int, column: Int, selection: NSRange? = nil, click: NSPoint? = nil) {
        finishTableCellEditing()
        guard let control = blockControls.first(where: { $0.table?.sourceRange.location == sourceLocation }),
              let table = control.table,
              table.table.headers.indices.contains(column), row >= 0, row <= table.table.rows.count,
              handler?.beginTableCellEditing(table.sourceRange) == true else { return }
        let cell = TableCellEditor(table: table.table, sourceLocation: sourceLocation, row: row, column: column, documentView: self)
        activeTableCell = cell
        cell.onChange = { [weak self, weak cell] replacement in
            guard let self, let cell, self.activeTableCell === cell else { return }
            self.handler?.publishTableCell(replacement)
        }
        cell.onFinish = { [weak self, weak cell] direction in
            guard let self, let cell, self.activeTableCell === cell else { return }
            let count = table.table.headers.count
            let next = row * count + column + direction
            self.finishTableCellEditing()
            if direction != 0, next >= 0, next < (table.table.rows.count + 1) * count {
                self.beginTableCellEditing(sourceLocation: sourceLocation, row: next / count, column: next % count)
            }
        }
        addSubview(cell.scroll)
        layoutBlockControls()
        window?.makeFirstResponder(cell.textView)
        let length = cell.textView.string.utf16.count
        if let selection {
            let start = min(selection.location, length)
            cell.textView.setSelectedRange(NSRange(location: start, length: min(selection.length, length - start)))
        } else if let click {
            let index = min(cell.textView.characterIndexForInsertion(at: click), length)
            cell.textView.setSelectedRange(NSRange(location: index, length: 0))
        } else { cell.textView.setSelectedRange(NSRange(location: 0, length: length)) }
    }

    /// Writes the open cell's text to the source, including an unfinished composition, and leaves the cell open.
    func publishActiveTableCell() {
        guard let cell = activeTableCell else { return }
        if cell.textView.hasMarkedText() { cell.textView.unmarkText() }
        cell.publish()
    }

    /// Pass `keepingSelection` when a display range from before this call is still needed. Moving the caret would hide
    /// the Markdown syntax around it and shift every display position after it.
    func finishTableCellEditing(notify: Bool = true, keepingSelection: Bool = false) {
        guard let cell = activeTableCell else { return }
        if notify { publishActiveTableCell() }
        activeTableCell = nil
        cell.onChange = nil
        cell.onFinish = nil
        cell.textView.delegate = nil
        if window?.firstResponder === cell.textView { window?.makeFirstResponder(self) }
        cell.scroll.removeFromSuperview()
        if notify { handler?.finishTableCellEditing(keepingSelection: keepingSelection) }
    }

    func configureBlockControls(_ controls: [EditorBlockControl]) {
        blockControls = controls
        let identities = Set(controls.map(\.identity))
        for (identity, toolbar) in blockToolbars where !identities.contains(identity) {
            toolbar.removeFromSuperview()
            blockToolbars.removeValue(forKey: identity)
        }
        needsLayout = true
    }

    private func layoutBlockControls() {
        guard let manager = textLayoutManager, let content = manager.textContentManager else { return }
        let viewport = manager.textViewportLayoutController.viewportRange
        let lower = viewport.map { content.offset(from: content.documentRange.location, to: $0.location) } ?? 0
        let upper = viewport.map { content.offset(from: content.documentRange.location, to: $0.endLocation) } ?? string.utf16.count
        for toolbar in blockToolbars.values { toolbar.isHidden = true }
        for control in blockControls where control.location >= lower && control.location <= upper {
            guard let location = content.location(content.documentRange.location, offsetBy: control.location),
                  let fragment = manager.textLayoutFragment(for: location) else { continue }
            let attachment = fragment.frameForTextAttachment(at: location)
            let rect = attachment.offsetBy(dx: fragment.layoutFragmentFrame.minX + textContainerOrigin.x,
                                           dy: fragment.layoutFragmentFrame.minY + textContainerOrigin.y)
            guard rect.width > 0, rect.intersects(visibleRect) else { continue }
            let toolbar = blockToolbars[control.identity] ?? EditorBlockToolbar(preview: control.preview)
            if toolbar.superview == nil { addSubview(toolbar, positioned: .below, relativeTo: activeTableCell?.scroll); blockToolbars[control.identity] = toolbar }
            toolbar.isHidden = false
            toolbar.frame = rect
            toolbar.onCellClick = control.table.map { table in
                { [weak self] row, column, point in
                    self?.finishTableCellEditing()
                    self?.beginTableCellEditing(sourceLocation: table.sourceRange.location, row: row, column: column, click: point)
                }
            }
            let selected = selectedRange()
            toolbar.setSelected(window?.firstResponder === self && (selected.location == control.location || (selected.length > 0 && NSLocationInRange(control.location, selected))))
            if let cell = activeTableCell, control.table?.sourceRange.location == cell.sourceLocation,
               let cellRect = control.preview.cellRect(row: cell.row, column: cell.column, width: rect.width) {
                cell.setFrame(cellRect.offsetBy(dx: rect.minX, dy: rect.minY))
                toolbar.setSelected(true)
            }
        }
    }

    private var blockEditingLocation: Int?
    private var onFinishBlockEditing: (() -> Void)?
    private lazy var finishBlockButton: NSButton = {
        let button = NSButton(title: "Done", target: self, action: #selector(finishBlockEditing))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.setAccessibilityLabel("Finish editing Markdown")
        addSubview(button)
        return button
    }()

    func configureBlockEditing(location: Int?, onDone: @escaping () -> Void) {
        blockEditingLocation = location
        onFinishBlockEditing = onDone
        finishBlockButton.isHidden = location == nil
        needsLayout = true
    }

    @objc private func finishBlockEditing() { onFinishBlockEditing?() }

    override func layout() {
        super.layout()
        repositionBlockControls()
    }

    func repositionBlockControls() {
        layoutBlockControls()
        guard let offset = blockEditingLocation, let manager = textLayoutManager,
              let content = manager.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: offset),
              let fragment = manager.textLayoutFragment(for: location) else { return }
        finishBlockButton.frame = CGRect(x: textContainerOrigin.x + (textContainer?.size.width ?? 0) - 72,
                                        y: textContainerOrigin.y + fragment.layoutFragmentFrame.minY + 4,
                                        width: 68, height: 24)
    }

    private var hasPendingMarkedText = false
    private var pendingMarkedValue: String?
    private var retainedContentStorage: NSTextContentStorage?
    private var retainedCodeFragmentDelegate: CodeLayoutFragmentDelegate?
    private var isCodeFragmentDelegateEnabled = false
    private var recentlyUnmarkedValue: String?
    private var suppressNativeCommit = false
    private var ignoreStaleMarkedState = false

    override init(frame frameRect: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: textContainer)
    }

    convenience init(usingTextLayoutManager: Bool) {
        // Construct the TextKit 2 storage/layout graph before attaching the view.
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        let codeFragmentDelegate = CodeLayoutFragmentDelegate()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        contentStorage.addTextLayoutManager(layoutManager)
        layoutManager.textContainer = container
        self.init(frame: NSRect.zero, textContainer: container)
        retainedContentStorage = contentStorage
        retainedCodeFragmentDelegate = codeFragmentDelegate
    }

    func setCodeFragmentDelegateEnabled(_ enabled: Bool) {
        guard enabled != isCodeFragmentDelegateEnabled,
              let layoutManager = textLayoutManager else { return }
        layoutManager.delegate = enabled ? retainedCodeFragmentDelegate : nil
        isCodeFragmentDelegateEnabled = enabled
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            registerForDraggedTypes(Self.supportedDragTypes)
        } else {
            finishTableCellEditing()
            unregisterDraggedTypes()
            // AppKit may still have a deferred drag-registration update queued for this view.
            // Keep it alive briefly after detachment so that callback cannot target a zombie.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) { [self] in
                _ = self
            }
        }
        handler?.editorWindowDidChange()
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        super.resize(withOldSuperviewSize: oldSize)
        handler?.editorViewportDidChange()
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let value: String
        if let attributed = insertString as? NSAttributedString { value = attributed.string }
        else if let string = insertString as? String { value = string }
        else { return }
        if suppressNativeCommit { return }
        if recentlyUnmarkedValue == value {
            recentlyUnmarkedValue = nil
            return
        }
        recentlyUnmarkedValue = nil
        if isComposingNatively {
            endNativeComposition()
            handler?.commitMarkedText(value)
            return
        }
        _ = handler?.handleTyping(value, replacementRange: replacementRange)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let value = (string as? NSAttributedString)?.string ?? string as? String
        if suppressNativeCommit {
            withoutNativeCommit { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
            return
        }
        if value?.isEmpty == true {
            // Without a composition AppKit would delete the selection, for example when an input method resets itself.
            if isComposingNatively { cancelComposition() }
            return
        }
        hasPendingMarkedText = true
        ignoreStaleMarkedState = false
        recentlyUnmarkedValue = nil
        pendingMarkedValue = value
        handler?.beginMarkedText(replacementRange: replacementRange)
        withoutNativeCommit { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
    }

    override func unmarkText() {
        guard hasPendingMarkedText, !suppressNativeCommit else { super.unmarkText(); return }
        let value = pendingMarkedValue ?? ""
        endNativeComposition()
        handler?.commitMarkedText(value)
        recentlyUnmarkedValue = value
        DispatchQueue.main.async { [weak self] in
            if self?.recentlyUnmarkedValue == value { self?.recentlyUnmarkedValue = nil }
        }
    }

    override func cancelOperation(_ sender: Any?) {
        guard hasPendingMarkedText else { super.cancelOperation(sender); return }
        cancelComposition()
    }

    /// Drops AppKit's marked-text session without committing it, so a coordinator can adopt a new source.
    func discardMarkedText() {
        recentlyUnmarkedValue = nil
        endNativeComposition()
    }

    private var isComposingNatively: Bool { hasPendingMarkedText || (hasMarkedText() && !ignoreStaleMarkedState) }

    private func cancelComposition() {
        recentlyUnmarkedValue = nil
        handler?.beginCancelMarkedText()
        endNativeComposition()
        withoutNativeCommit { handler?.cancelMarkedText() }
    }

    private func endNativeComposition() {
        // AppKit may reenter this view while it ends the session. Clear the state first, so that nothing is committed
        // from there, and again afterwards.
        hasPendingMarkedText = false
        pendingMarkedValue = nil
        withoutNativeCommit { super.unmarkText() }
        hasPendingMarkedText = false
        pendingMarkedValue = nil
        ignoreStaleMarkedState = true
    }

    /// The coordinator owns the source and its history. An undo entry that AppKit registers for marked text
    /// refers to ranges that are gone after the commit, and undoing it raises an exception.
    private func withoutNativeCommit(_ body: () -> Void) {
        let wasSuppressing = suppressNativeCommit
        let wasAllowingUndo = allowsUndo
        suppressNativeCommit = true
        allowsUndo = false
        body()
        allowsUndo = wasAllowingUndo
        suppressNativeCommit = wasSuppressing
    }

    override func doCommand(by selector: Selector) {
        if handler?.handleCommand(selector) == true { return }
        super.doCommand(by: selector)
    }

    override func mouseDown(with event: NSEvent) {
        finishTableCellEditing()
        let point = convert(event.locationInWindow, from: nil)
        if toggleTaskAttachment(at: point) { return }
        super.mouseDown(with: event)
    }

    @MainActor
    func toggleTaskAttachment(at pointInView: NSPoint) -> Bool {
        let candidate = characterIndexForInsertion(at: pointInView)
        if let storage = textStorage,
           candidate != NSNotFound,
           let layoutManager = textLayoutManager,
           let contentManager = layoutManager.textContentManager {
            for index in [candidate, candidate - 1] where index >= 0 && index < storage.length {
                guard let attachment = storage.attribute(.attachment, at: index, effectiveRange: nil) as? MarkdownTaskAttachment,
                      let location = contentManager.location(contentManager.documentRange.location, offsetBy: index),
                      let fragment = layoutManager.textLayoutFragment(for: location) else { continue }
                let attachmentFrame = fragment.frameForTextAttachment(at: location)
                let frameInTextView = attachmentFrame.offsetBy(
                    dx: fragment.layoutFragmentFrame.minX + textContainerOrigin.x,
                    dy: fragment.layoutFragmentFrame.minY + textContainerOrigin.y
                )
                if frameInTextView.contains(pointInView) {
                    attachment.onToggle()
                    return true
                }
            }
        }
        return false
    }

    override func copy(_ sender: Any?) {
        let value = handler?.copySelection() ?? ""
        guard !value.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    override func cut(_ sender: Any?) {
        guard !hasMarkedText() else { super.cut(sender); return }
        copy(sender)
        _ = handler?.handleCommand(#selector(NSResponder.deleteBackward(_:)))
    }

    override func paste(_ sender: Any?) {
        pasteContent(from: NSPasteboard.general)
    }

    /// Image files first, then plain text, then bitmap data. Internal for tests.
    func pasteContent(from board: NSPasteboard) {
        if let file = imageFileURL(in: board) {
            importFile(file, at: currentSourcePlaceholder())
            return
        }
        if let value = board.string(forType: .string) {
            _ = handler?.handleInsert(value, replacementRange: NSRange(location: NSNotFound, length: 0))
            return
        }
        if let (data, ext) = imageData(in: board) {
            handler?.importImage(data, ext: ext, at: currentSourcePlaceholder())
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        shouldInterceptDrag(sender) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        shouldInterceptDrag(sender) ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard shouldInterceptDrag(sender) else { return super.performDragOperation(sender) }
        let pasteboard = sender.draggingPasteboard
        let displayOffset = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        let selection = NSRange(location: displayOffset, length: 0)
        if let file = imageFileURL(in: pasteboard) {
            importFile(file, at: selection)
            return true
        }
        if let (data, ext) = imageData(in: pasteboard) {
            handler?.importImage(data, ext: ext, at: selection)
            return true
        }
        return super.performDragOperation(sender)
    }

    // AppKit opens an undo group for these before it asks the delegate, which would leave an empty undo step.
    override func underline(_ sender: Any?) {}
    override func superscript(_ sender: Any?) {}
    override func `subscript`(_ sender: Any?) {}
    override func unscript(_ sender: Any?) {}
    override func outline(_ sender: Any?) {}
    override func alignLeft(_ sender: Any?) {}
    override func alignCenter(_ sender: Any?) {}
    override func alignRight(_ sender: Any?) {}
    override func alignJustified(_ sender: Any?) {}
    override func changeFont(_ sender: Any?) {}
    override func changeAttributes(_ sender: Any?) {}
    override func changeColor(_ sender: Any?) {}
    override func pasteFont(_ sender: Any?) {}
    override func pasteRuler(_ sender: Any?) {}

    /// Commands that only change text attributes, which a Markdown file cannot store.
    private static let attributeActions: Set<String> = [
        "underline:", "outline:", "superscript:", "subscript:", "unscript:", "changeFont:", "changeAttributes:", "changeColor:",
        "addFontTrait:", "removeFontTrait:", "modifyFont:", "orderFrontFontPanel:", "orderFrontColorPanel:",
        "alignLeft:", "alignCenter:", "alignRight:", "alignJustified:", "toggleRuler:", "copyFont:", "pasteFont:", "copyRuler:", "pasteRuler:",
    ]

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if let action = item.action, Self.attributeActions.contains(NSStringFromSelector(action)) { return false }
        if item.action == #selector(toggleBold(_:)) || item.action == #selector(toggleItalic(_:)) || item.action == #selector(makeLink(_:)) || item.action == #selector(setParagraphHeading(_:)) { return true }
        return super.validateUserInterfaceItem(item)
    }

    @objc func toggleBold(_ sender: Any?) { send(.bold) }
    @objc func toggleItalic(_ sender: Any?) { send(.italic) }
    @objc func makeLink(_ sender: Any?) { send(.link) }
    @objc func setParagraphHeading(_ sender: NSMenuItem) {
        let value = sender.tag == 0 ? MarkdownCommand.paragraph : MarkdownCommand.heading(sender.tag)
        send(value)
    }

    override func performTextFinderAction(_ sender: Any?) {
        let tag = (sender as? NSMenuItem)?.tag ?? (sender as? NSView)?.tag ?? 1
        let isReplacement = [4, 5, 6, 8].contains(tag)
        if isReplacement, isComposingNatively { return }
        if tag == 1 || tag == 12 {
            handler?.setFindVisible(true)
        } else if tag == 11 || tag == 13 {
            handler?.setFindVisible(false)
        }
        if isReplacement { handler?.beginFindReplacement() }
        super.performTextFinderAction(sender)
        if isReplacement { handler?.endFindReplacement() }
    }

    @objc func findUsingFindBar(_ sender: Any?) { performTextFinderAction(sender) }

    private func send(_ command: MarkdownCommand) {
        // The command selectors are dispatched through the same native responder path.
        handler?.perform(command)
    }

    /// Intercept only drags from other sources carrying image files or image data and no plain text.
    func shouldInterceptDrag(_ sender: NSDraggingInfo) -> Bool {
        if let source = sender.draggingSource as? NSTextView, source === self { return false }
        return shouldInterceptPasteboard(sender.draggingPasteboard)
    }

    func shouldInterceptPasteboard(_ board: NSPasteboard) -> Bool {
        if imageFileURL(in: board) != nil { return true }
        if board.types?.contains(.string) == true { return false }
        return imageData(in: board) != nil
    }

    private func imageFileURL(in board: NSPasteboard) -> URL? {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        guard let file = urls?.first, isImageExtension(file.pathExtension) else { return nil }
        return file
    }

    private func imageData(in board: NSPasteboard) -> (Data, String)? {
        let jpeg = NSPasteboard.PasteboardType("public.jpeg")
        for (type, ext) in [(NSPasteboard.PasteboardType.png, "png"), (.tiff, "tiff"), (jpeg, "jpg")] {
            if let data = board.data(forType: type) { return (data, ext) }
        }
        return nil
    }

    private static let maximumImportBytes = MarkdownAssetStore.defaultMaximumImageBytes

    private func importFile(_ url: URL, at range: NSRange) {
        let resolved = url.resolvingSymlinksInPath()
        guard let values = try? resolved.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size <= Self.maximumImportBytes,
              let data = try? Data(contentsOf: resolved, options: [.mappedIfSafe]) else { return }
        handler?.importImage(data, ext: url.pathExtension, at: range)
    }

    private func currentSourcePlaceholder() -> NSRange { selectedRange() }

    private func isImageExtension(_ ext: String) -> Bool {
        ["png", "jpg", "jpeg", "tif", "tiff", "gif", "heic", "webp"].contains(ext.lowercased())
    }
}

@MainActor
struct EditorBlockControl {
    let identity: ObjectIdentifier
    let location: Int
    let preview: MarkdownBlockPreview
    let table: MarkdownTableAttachment?
}

/// Lives in the editor rather than an attachment provider, so TextKit recycling
/// cannot remove Edit/Copy while a block's fallback image is on screen.
@MainActor
final class EditorBlockToolbar: NSView {
    let preview: MarkdownBlockPreview
    private let editButton: BlockIconButton
    var onCellClick: ((Int, Int, NSPoint) -> Void)?
    private var hoverArea: NSTrackingArea?
    private var hovered = false
    private var selected = false
    private var keyboardFocused = false
    private var copyButton: NSButton?
    override var isFlipped: Bool { true }

    init(preview: MarkdownBlockPreview) {
        self.preview = preview
        editButton = BlockIconButton(title: "Edit", target: nil, action: nil)
        super.init(frame: .zero)
        editButton.target = self
        editButton.action = #selector(edit)
        editButton.image = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: "Edit Markdown")
        editButton.imagePosition = .imageOnly
        editButton.isBordered = false
        editButton.controlSize = .small
        editButton.toolTip = "Edit Markdown"
        editButton.onFocus = { [weak self] focused in self?.keyboardFocused = focused; self?.updateVisibility() }
        editButton.setAccessibilityLabel("Edit \(preview.title) as Markdown")
        addSubview(editButton)
        if case .code = preview.content {
            let button = NSButton(title: "Copy", target: self, action: #selector(copyCode))
            button.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy code")
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.toolTip = "Copy code"
            button.controlSize = .small
            button.setAccessibilityLabel("Copy code")
            addSubview(button)
            copyButton = button
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(preview.title)
        setAccessibilityValue(preview.accessibilityText)
        updateVisibility()
    }
    required init?(coder: NSCoder) { nil }

    func setHovered(_ value: Bool) { hovered = value; updateVisibility() }
    func setSelected(_ value: Bool) { selected = value; updateVisibility() }
    private func updateVisibility() {
        editButton.alphaValue = hovered || selected || keyboardFocused ? 1 : 0
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
        if let window { setHovered(window.isKeyWindow && bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))) }
    }
    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let cell = preview.cell(at: point, width: bounds.width),
              let rect = preview.cellRect(row: cell.row, column: cell.column, width: bounds.width) else { super.mouseDown(with: event); return }
        onCellClick?(cell.row, cell.column, NSPoint(x: point.x - rect.minX, y: point.y - rect.minY))
    }
    override func layout() {
        super.layout()
        editButton.frame = CGRect(x: max(0, bounds.width - 32), y: 3, width: 28, height: 24)
        copyButton?.frame = CGRect(x: max(0, bounds.width - 64), y: 3, width: 28, height: 24)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === self {
            let local = convert(point, from: superview)
            return onCellClick != nil && preview.cell(at: local, width: bounds.width) != nil ? self : nil
        }
        return hit
    }
    @objc private func edit() { preview.onEdit() }
    @objc private func copyCode() {
        guard case .code(let source, _) = preview.content else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(source, forType: .string)
        copyButton?.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        copyButton?.setAccessibilityLabel("Copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.copyButton?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy code")
            self?.copyButton?.setAccessibilityLabel("Copy code")
        }
    }
}

@MainActor
private final class BlockIconButton: NSButton {
    var onFocus: ((Bool) -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?(true) }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { onFocus?(false) }
        return accepted
    }
}
