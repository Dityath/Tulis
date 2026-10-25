import AppKit
import TulisCore

/// A single native text editor over the selected cell. Other cells remain rendered.
/// The document owns Undo; this control only publishes committed cell text.
@MainActor
final class TableCellEditor: NSObject, NSTextViewDelegate {
    let sourceLocation: Int
    let row: Int
    let column: Int
    let scroll = NSScrollView()
    let textView = TableCellTextView()
    private var model: MarkdownTable
    var onChange: ((String) -> Void)?
    var onFinish: ((Int) -> Void)?

    init(table: MarkdownTable, sourceLocation: Int, row: Int, column: Int, documentView: EditorTextView) {
        self.model = table
        self.sourceLocation = sourceLocation
        self.row = row
        self.column = column
        super.init()
        textView.documentView = documentView
        textView.isRichText = false
        textView.allowsUndo = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 10, height: 8)
        textView.font = .systemFont(ofSize: 14, weight: row == 0 ? .semibold : .regular)
        textView.backgroundColor = .textBackgroundColor
        textView.string = row == 0 ? table.headers[column] : table.rows[row - 1][column]
        textView.delegate = self
        textView.onFinish = { [weak self] direction in self?.onFinish?(direction) }
        textView.onCommit = { [weak self] in self?.publish() }
        textView.setAccessibilityLabel(row == 0 ? "Table header, column \(column + 1)" : "Table cell, row \(row), column \(column + 1)")
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.wantsLayer = true
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = NSColor.controlAccentColor.cgColor
    }

    func setFrame(_ rect: NSRect) {
        scroll.frame = rect
        textView.setFrameSize(NSSize(width: rect.width, height: max(rect.height, textView.frame.height)))
    }

    func textDidChange(_ notification: Notification) { publish() }

    func publish() {
        guard !textView.hasMarkedText() else { return }
        let value = TableCellTextView.normalizedCellText(textView.string)
        let changed = row == 0 ? model.setHeader(column: column, text: value)
            : model.setCell(row: row - 1, column: column, text: value)
        if changed { onChange?(model.serialized()) }
    }

    func textDidEndEditing(_ notification: Notification) {
        publish()
        // AppKit must finish its responder transition before the overlay is removed.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.textView.window?.firstResponder !== self.textView else { return }
            self.onFinish?(0)
        }
    }
}

@MainActor
final class TableCellTextView: NSTextView {
    fileprivate static func normalizedCellText(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    }
    weak var documentView: EditorTextView?
    var onFinish: ((Int) -> Void)?
    var onCommit: (() -> Void)?
    // A native text view registers its own edits whenever this is non-nil,
    // even with allowsUndo disabled. Route explicit Undo/Redo actions to the
    // document instead, avoiding a second, incompatible undo history.
    override var undoManager: UndoManager? { nil }
    @objc func undo(_ sender: Any?) { documentView?.undoManager?.undo() }
    @objc func redo(_ sender: Any?) { documentView?.undoManager?.redo() }
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) { return documentView?.undoManager?.canUndo == true }
        if item.action == #selector(redo(_:)) { return documentView?.undoManager?.canRedo == true }
        return super.validateUserInterfaceItem(item)
    }

    override func doCommand(by selector: Selector) {
        guard !hasMarkedText() else { super.doCommand(by: selector); return }
        switch selector {
        case #selector(NSResponder.insertTab(_:)): onFinish?(1)
        case #selector(NSResponder.insertBacktab(_:)): onFinish?(-1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:)): onFinish?(0)
        default: super.doCommand(by: selector)
        }
    }

    override func unmarkText() { super.unmarkText(); onCommit?() }

    override func paste(_ sender: Any?) {
        guard let string = NSPasteboard.general.string(forType: .string) else { return }
        insertText(Self.normalizedCellText(string), replacementRange: selectedRange())
    }
}
