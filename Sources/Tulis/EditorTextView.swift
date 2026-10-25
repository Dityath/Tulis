import AppKit
import TulisCore

@MainActor
protocol EditorTextViewHandler: AnyObject {
    func handleInsert(_ value: String, replacementRange: NSRange) -> Bool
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
}

extension EditorTextViewHandler {
    func editorViewportDidChange() {}
}

/// Native TextKit 2 responder. It delegates mutations so attributed projection text
/// can never become document content by accident.
@MainActor
final class EditorTextView: NSTextView {
    private static let supportedDragTypes: [NSPasteboard.PasteboardType] = [
        .fileURL, .png, .tiff, NSPasteboard.PasteboardType("public.jpeg")
    ]

    weak var handler: EditorTextViewHandler?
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
        if hasPendingMarkedText || (hasMarkedText() && !ignoreStaleMarkedState) {
            hasPendingMarkedText = false
            pendingMarkedValue = nil
            handler?.commitMarkedText(value)
            return
        }
        recentlyUnmarkedValue = nil
        _ = handler?.handleInsert(value, replacementRange: replacementRange)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if suppressNativeCommit {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            return
        }
        hasPendingMarkedText = true
        ignoreStaleMarkedState = false
        if let attributed = string as? NSAttributedString {
            pendingMarkedValue = attributed.string
        } else if let plain = string as? String {
            pendingMarkedValue = plain
        } else if let plain = string as? NSString {
            pendingMarkedValue = plain as String
        } else {
            pendingMarkedValue = nil
        }
        handler?.beginMarkedText(replacementRange: replacementRange)
        let wasSuppressing = suppressNativeCommit
        suppressNativeCommit = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        suppressNativeCommit = wasSuppressing
    }

    override func unmarkText() {
        guard hasPendingMarkedText else { super.unmarkText(); return }
        let value = pendingMarkedValue ?? ""
        hasPendingMarkedText = false
        pendingMarkedValue = nil
        let wasSuppressing = suppressNativeCommit
        suppressNativeCommit = true
        super.unmarkText()
        suppressNativeCommit = wasSuppressing
        // AppKit may reenter setMarkedText("") while finishing the native session.
        hasPendingMarkedText = false
        pendingMarkedValue = nil
        ignoreStaleMarkedState = true
        handler?.commitMarkedText(value)
        recentlyUnmarkedValue = value
        DispatchQueue.main.async { [weak self] in
            if self?.recentlyUnmarkedValue == value { self?.recentlyUnmarkedValue = nil }
        }
    }

    override func cancelOperation(_ sender: Any?) {
        guard hasPendingMarkedText else { super.cancelOperation(sender); return }
        hasPendingMarkedText = false
        pendingMarkedValue = nil
        recentlyUnmarkedValue = nil
        let wasSuppressing = suppressNativeCommit
        suppressNativeCommit = true
        handler?.beginCancelMarkedText()
        super.unmarkText()
        handler?.cancelMarkedText()
        suppressNativeCommit = wasSuppressing
        // Discard any empty marked update AppKit emitted from unmarkText.
        hasPendingMarkedText = false
        pendingMarkedValue = nil
        ignoreStaleMarkedState = true
    }

    /// Drops AppKit's marked-text session without committing it, so a coordinator can adopt a new source.
    func discardMarkedText() {
        hasPendingMarkedText = false
        pendingMarkedValue = nil
        recentlyUnmarkedValue = nil
        let wasSuppressing = suppressNativeCommit
        suppressNativeCommit = true
        super.unmarkText()
        suppressNativeCommit = wasSuppressing
        hasPendingMarkedText = false
        pendingMarkedValue = nil
        ignoreStaleMarkedState = true
    }

    override func doCommand(by selector: Selector) {
        if handler?.handleCommand(selector) == true { return }
        super.doCommand(by: selector)
    }

    override func mouseDown(with event: NSEvent) {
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

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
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
        if tag == 1 || tag == 12 {
            handler?.setFindVisible(true)
        } else if tag == 11 || tag == 13 {
            handler?.setFindVisible(false)
        }
        let isReplacement = [4, 5, 6, 8].contains(tag)
        if isReplacement { handler?.beginFindReplacement() }
        super.performTextFinderAction(sender)
        if isReplacement { handler?.endFindReplacement() }
    }

    @objc func findUsingFindBar(_ sender: Any?) { performTextFinderAction(sender) }

    private func send(_ command: MarkdownCommand) {
        // The command selectors are dispatched through the same native responder path.
        if let target = handler as? MarkdownEditor.Coordinator { target.perform(command) }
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
