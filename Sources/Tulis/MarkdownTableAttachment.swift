@preconcurrency import AppKit
import TulisCore

@MainActor
final class MarkdownTableAttachment: NSTextAttachment {
    private struct FallbackImageSnapshot: Equatable {
        let revision: UInt64
        let width: CGFloat
        let height: CGFloat
    }

    private var fallbackImageSnapshot: FallbackImageSnapshot?

    let session: MarkdownTableSession
    nonisolated let preferredHeight: CGFloat

    init(session: MarkdownTableSession) {
        self.session = session
        self.preferredHeight = Self.height(for: session.table)
        super.init(data: nil, ofType: nil)
        allowsTextAttachmentView = true
        bounds = CGRect(x: 0, y: -4, width: 680, height: preferredHeight)
        updateFallbackImageIfNeeded()
    }

    required init?(coder: NSCoder) { nil }

    override func viewProvider(for parentView: NSView?, location: NSTextLocation, textContainer: NSTextContainer?) -> NSTextAttachmentViewProvider? {
        let provider = MarkdownTableAttachmentProvider(
            textAttachment: self,
            parentView: parentView,
            textLayoutManager: textContainer?.textLayoutManager,
            location: location
        )
        provider.tracksTextAttachmentViewBounds = true
        return provider
    }

    var sourceRange: NSRange { session.sourceRange }
    var table: MarkdownTable { session.table }
    var focusedCellToken: TableCellFocusToken? { session.gridView?.focusedCellToken }

    func restoreFocus(_ token: TableCellFocusToken?) { session.gridView?.restoreFocus(token) }

    /// Each view provider gets its own container around the session's shared grid.
    /// TextKit 2 may tear down a replaced provider's view after the new provider has
    /// loaded; removing the old container then leaves the reparented grid in place.
    func makeHostView() -> NSView {
        let host = TableHostView(frame: CGRect(x: 0, y: 0, width: bounds.width, height: preferredHeight))
        host.addSubview(session.gridView ?? MarkdownTableGridView(session: session))
        return host
    }

    func replace(with updated: MarkdownTable) {
        session.commit(updated)
        updateFallbackImageIfNeeded()
    }

    /// Keep the image route useful when TextKit temporarily detaches the provider.
    /// Retain only this attachment's current fallback image. Caret-only renders
    /// can reuse it when the table's semantic content and geometry are unchanged.
    func updateFallbackImageIfNeeded() {
        let width: CGFloat = 680
        let height = preferredHeight
        let snapshot = FallbackImageSnapshot(
            revision: session.fallbackRevision,
            width: width,
            height: height
        )
        if fallbackImageSnapshot == snapshot, image != nil {
            return
        }

        let tableSnapshot = table
        let headers = tableSnapshot.headers
        let rows = tableSnapshot.rows
        let alignments = tableSnapshot.alignments
        let fullRowCount = max(1, rows.count + 1)
        let columnCount = max(1, headers.count)
        let size = NSSize(width: width, height: height)
        let rendered = NSImage(size: size, flipped: false) { rect in
            NSColor.textBackgroundColor.setFill()
            rect.fill()

            let tableRect = rect.insetBy(dx: 1, dy: 1)
            let columnWidth = tableRect.width / CGFloat(columnCount)
            let maximumRowCount = max(1, Int(tableRect.height / 34))
            let rowCount = min(fullRowCount, maximumRowCount)
            let rowHeight = tableRect.height / CGFloat(rowCount)
            let stroke = NSColor.separatorColor
            stroke.setStroke()
            let gridPath = NSBezierPath()
            gridPath.lineWidth = 1
            for column in 0...columnCount {
                let x = tableRect.minX + CGFloat(column) * columnWidth
                gridPath.move(to: NSPoint(x: x, y: tableRect.minY))
                gridPath.line(to: NSPoint(x: x, y: tableRect.maxY))
            }
            for row in 0...rowCount {
                let y = tableRect.minY + CGFloat(row) * rowHeight
                gridPath.move(to: NSPoint(x: tableRect.minX, y: y))
                gridPath.line(to: NSPoint(x: tableRect.maxX, y: y))
            }
            gridPath.stroke()

            let font = NSFont.systemFont(ofSize: 12)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.labelColor,
            ]
            for row in 0..<rowCount {
                for column in 0..<columnCount {
                    let value = row == 0
                        ? headers[column]
                        : rows[row - 1][column]
                    let cell = NSRect(
                        x: tableRect.minX + CGFloat(column) * columnWidth + 5,
                        y: tableRect.minY + CGFloat(rowCount - row - 1) * rowHeight + 3,
                        width: max(0, columnWidth - 10),
                        height: max(0, rowHeight - 6)
                    )
                    var cellAttributes = attributes
                    if column < alignments.count {
                        let paragraph = NSMutableParagraphStyle()
                        switch alignments[column] {
                        case .none, .left: paragraph.alignment = .left
                        case .center: paragraph.alignment = .center
                        case .right: paragraph.alignment = .right
                        }
                        cellAttributes[.paragraphStyle] = paragraph
                    }
                    (value as NSString).draw(in: cell, withAttributes: cellAttributes)
                }
            }
            return true
        }
        image = rendered
        fallbackImageSnapshot = snapshot
    }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation, textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        let proposedWidth = proposedLineFragment.width
        let containerWidth = textContainer?.size.width ?? 0
        let width = [containerWidth, proposedWidth].first(where: { $0.isFinite && $0 > 120 }) ?? 680
        return CGRect(x: 0, y: -4, width: width, height: preferredHeight)
    }

    static func height(for table: MarkdownTable) -> CGFloat {
        min(420, CGFloat(table.rows.count + 1) * 34 + 48)
    }
}

@MainActor
final class MarkdownTableSession {
    private(set) var sourceRange: NSRange
    private(set) var table: MarkdownTable
    private(set) var fallbackRevision: UInt64 = 0
    private var onReplaceSource: (NSRange, String) -> Void
    fileprivate var gridView: MarkdownTableGridView?
    var onCellChange: ((String) -> Void)?
    var onCellEndEditing: (() -> Void)?

    func changeCell(_ table: MarkdownTable) {
        guard let onCellChange else { commit(table); return }
        guard table.headers != self.table.headers || table.rows != self.table.rows
                || table.alignments != self.table.alignments else { return }
        self.table = table
        fallbackRevision &+= 1
        onCellChange(table.serialized())
    }

    init(table: MarkdownTable, sourceRange: NSRange, onReplaceSource: @escaping (NSRange, String) -> Void) {
        self.table = table
        self.sourceRange = sourceRange
        self.onReplaceSource = onReplaceSource
    }

    func update(table: MarkdownTable, sourceRange: NSRange, onReplaceSource: @escaping (NSRange, String) -> Void) {
        self.sourceRange = sourceRange
        self.onReplaceSource = onReplaceSource
        // Parsing the just-serialized source resets MarkdownTable's private source
        // baseline. Keep the live controls when user-visible cells are unchanged,
        // while retaining the new baseline so a later edit that restores an old
        // cell still serializes against the current canonical source.
        if self.table.headers == table.headers,
           self.table.rows == table.rows,
           self.table.alignments == table.alignments {
            self.table = table
            return
        }
        self.table = table
        fallbackRevision &+= 1
        gridView?.replaceModel(table, rebuild: true)
    }

    func commit(_ table: MarkdownTable, rebuild: Bool = false) {
        onCellEndEditing?()
        guard table != self.table else { return }
        let semanticContentChanged = self.table.headers != table.headers
            || self.table.rows != table.rows
            || self.table.alignments != table.alignments
        self.table = table
        if semanticContentChanged { fallbackRevision &+= 1 }
        if rebuild { gridView?.replaceModel(table, rebuild: true) }
        onReplaceSource(sourceRange, table.serialized())
    }
}

struct TableCellFocusToken: Equatable, Sendable {
    /// `-1` identifies a header cell; nonnegative values address data rows.
    let row: Int
    let column: Int
    let selection: NSRange?
}

private final class MarkdownTableAttachmentProvider: NSTextAttachmentViewProvider {
    override func loadView() {
        super.loadView()
        let box = TableProviderReference(self)
        MainActor.assumeIsolated {
            guard let provider = box.value,
                  let attachment = provider.textAttachment as? MarkdownTableAttachment else { return }
            provider.view = attachment.makeHostView()
        }
    }
}

/// Keeps the hosted grid filling the provider's bounds.
private final class TableHostView: NSView {
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        subview.frame = bounds
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        for subview in subviews { subview.frame = bounds }
    }
}

/// `loadView` is called by AppKit on the main thread. The weak box keeps the
/// provider out of the actor transfer while its view is assembled synchronously.
private final class TableProviderReference: @unchecked Sendable {
    weak var value: MarkdownTableAttachmentProvider?
    init(_ value: MarkdownTableAttachmentProvider) { self.value = value }
}

@MainActor
fileprivate final class MarkdownTableGridView: NSView, NSTextFieldDelegate {
    private weak var session: MarkdownTableSession?
    private var model: MarkdownTable
    private var fields: [ObjectIdentifier: (row: Int, column: Int)] = [:]
    private let grid = NSGridView()
    private var selectedRow: Int?
    private var selectedColumn: Int?
    private weak var gridScrollView: NSScrollView?
    private weak var removeRowButton: NSButton?
    private weak var removeColumnButton: NSButton?
    private var positionedAtInitialTop = false

    var focusedCellToken: TableCellFocusToken? {
        guard let selectedColumn else { return nil }
        let selection = grid.subviews.lazy.compactMap { self.findField(in: $0)?.currentEditor() as? NSTextView }.first?.selectedRange()
        return TableCellFocusToken(row: selectedRow ?? -1, column: selectedColumn, selection: selection)
    }

    init(session: MarkdownTableSession) {
        self.session = session
        self.model = session.table
        super.init(frame: CGRect(x: 0, y: 0, width: 680, height: MarkdownTableAttachment.height(for: session.table)))
        session.gridView = self
        build()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard !positionedAtInitialTop,
              let scroll = gridScrollView,
              scroll.contentView.bounds.height > 0 else { return }
        let clipView = scroll.contentView
        let top = max(0, grid.frame.height - clipView.bounds.height)
        clipView.scroll(to: NSPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(clipView)
        positionedAtInitialTop = true
    }

    private func build() {
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor

        let toolbar = NSStackView()
        toolbar.orientation = .horizontal
        toolbar.spacing = 6
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        let addRow = button(title: "Row +", accessibilityTitle: "Add row", action: #selector(addRow))
        let removeRow = button(title: "Row −", accessibilityTitle: "Remove selected row", action: #selector(removeRow))
        let addColumn = button(title: "Column +", accessibilityTitle: "Add column", action: #selector(addColumn))
        let removeColumn = button(title: "Column −", accessibilityTitle: "Remove selected column", action: #selector(removeColumn))
        removeRow.isEnabled = !model.rows.isEmpty
        removeColumn.isEnabled = model.headers.count > 1
        removeRowButton = removeRow
        removeColumnButton = removeColumn
        toolbar.addArrangedSubview(addRow)
        toolbar.addArrangedSubview(removeRow)
        toolbar.addArrangedSubview(NSView())
        toolbar.addArrangedSubview(addColumn)
        toolbar.addArrangedSubview(removeColumn)

        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 0
        grid.columnSpacing = 0
        grid.xPlacement = .fill
        grid.yPlacement = .fill
        grid.setContentHuggingPriority(.defaultLow, for: .horizontal)
        rebuildGrid()

        let scroll = NSScrollView()
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = model.rows.count > 8
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = grid
        scroll.translatesAutoresizingMaskIntoConstraints = false
        gridScrollView = scroll

        addSubview(toolbar)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            toolbar.heightAnchor.constraint(equalToConstant: 26),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
    }

    private func rebuildGrid() {
        fields.removeAll()
        let columns = model.headers.indices.map { column -> NSView in
            let header = NSTextField(string: model.headers[column])
            header.font = .systemFont(ofSize: 13, weight: .semibold)
            header.isBordered = false
            header.drawsBackground = false
            header.delegate = self
            header.setAccessibilityLabel("Table header, column \(column + 1)")
            fields[ObjectIdentifier(header)] = (-1, column)

            let alignment = NSPopUpButton(frame: .zero, pullsDown: false)
            alignment.addItems(withTitles: ["Default", "Left", "Center", "Right"])
            alignment.selectItem(at: alignmentIndex(model.alignments[column]))
            alignment.tag = column
            alignment.target = self
            alignment.action = #selector(changeAlignment(_:))
            alignment.setAccessibilityLabel("Alignment for column \(column + 1)")
            alignment.toolTip = "Column alignment"

            let stack = NSStackView(views: [header, alignment])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 3
            stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
            return borderedCell(stack)
        }
        var rows: [[NSView]] = [columns]
        for row in model.rows.indices {
            rows.append(model.headers.indices.map { column in
                let field = NSTextField(string: model.rows[row][column])
                field.isBordered = false
                field.drawsBackground = false
                field.delegate = self
                field.setAccessibilityLabel("Table cell, row \(row + 1), column \(column + 1)")
                fields[ObjectIdentifier(field)] = (row, column)
                return borderedCell(field)
            })
        }
        for row in rows { grid.addRow(with: row) }
        grid.frame = CGRect(x: 0, y: 0, width: CGFloat(model.headers.count) * 150, height: CGFloat(model.rows.count + 1) * 38)
    }

    private func button(title: String, accessibilityTitle: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.setAccessibilityLabel(accessibilityTitle)
        button.toolTip = accessibilityTitle
        return button
    }

    private func borderedCell(_ content: NSView) -> NSView {
        let cell = NSView()
        cell.wantsLayer = true
        cell.layer?.borderWidth = 0.5
        cell.layer?.borderColor = NSColor.separatorColor.cgColor
        content.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 5),
            content.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -5),
            content.topAnchor.constraint(equalTo: cell.topAnchor, constant: 3),
            content.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -3),
            cell.widthAnchor.constraint(greaterThanOrEqualToConstant: 150),
            cell.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
        ])
        return cell
    }

    func controlTextDidChange(_ notification: Notification) {
        publishCell(notification)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        publishCell(notification)
        session?.onCellEndEditing?()
    }

    private func publishCell(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let location = fields[ObjectIdentifier(field)] else { return }
        var updated = model
        let value = field.currentEditor()?.string ?? field.stringValue
        let changed = location.row < 0
            ? updated.setHeader(column: location.column, text: value)
            : updated.setCell(row: location.row, column: location.column, text: value)
        guard changed else { return }
        model = updated
        session?.changeCell(updated)
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let location = fields[ObjectIdentifier(field)] else { return }
        selectedRow = location.row < 0 ? nil : location.row
        selectedColumn = location.column
        updateControlAvailability()
    }

    func restoreFocus(_ token: TableCellFocusToken?) {
        guard let token, model.headers.indices.contains(token.column) else { return }
        let boundedRow = token.row < 0 ? -1 : min(token.row, max(0, model.rows.count - 1))
        guard let targetField = fieldView(row: boundedRow, column: token.column) else { return }
        window?.makeFirstResponder(targetField)
        guard let selection = token.selection, let editor = targetField.currentEditor() as? NSTextView else { return }
        let length = editor.string.utf16.count
        let location = min(max(0, selection.location), length)
        let selectionLength = min(max(0, selection.length), length - location)
        editor.setSelectedRange(NSRange(location: location, length: selectionLength))
    }

    private func fieldView(row: Int, column: Int) -> NSTextField? {
        for subview in grid.subviews {
            if let field = findField(in: subview), fields[ObjectIdentifier(field)]?.row == row, fields[ObjectIdentifier(field)]?.column == column { return field }
        }
        return nil
    }

    private func findField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField { return field }
        for child in view.subviews { if let found = findField(in: child) { return found } }
        return nil
    }

    func replaceModel(_ table: MarkdownTable, rebuild: Bool) {
        model = table
        updateControlAvailability()
        if rebuild {
            for index in stride(from: grid.numberOfRows - 1, through: 0, by: -1) { grid.removeRow(at: index) }
            rebuildGrid()
        }
        gridScrollView?.hasVerticalScroller = model.rows.count > 8
        frame.size.height = MarkdownTableAttachment.height(for: table)
        needsLayout = true
    }

    @objc private func addRow() { var updated = model; guard updated.insertRow(at: updated.rows.count) else { return }; selectedRow = updated.rows.count - 1; commit(updated, rebuild: true) }
    @objc private func removeRow() { var updated = model; guard !updated.rows.isEmpty, updated.removeRow(at: selectedRow ?? (updated.rows.count - 1)) else { return }; selectedRow = updated.rows.isEmpty ? nil : min(selectedRow ?? updated.rows.count - 1, updated.rows.count - 1); commit(updated, rebuild: true) }
    @objc private func addColumn() { var updated = model; guard updated.insertColumn(at: updated.headers.count) else { return }; selectedColumn = updated.headers.count - 1; commit(updated, rebuild: true) }
    @objc private func removeColumn() { var updated = model; let column = selectedColumn ?? updated.headers.count - 1; guard updated.headers.count > 1, updated.removeColumn(at: column) else { return }; selectedColumn = min(column, updated.headers.count - 1); commit(updated, rebuild: true) }

    @objc private func changeAlignment(_ sender: NSPopUpButton) {
        let values: [TableAlignment] = [.none, .left, .center, .right]
        guard values.indices.contains(sender.indexOfSelectedItem) else { return }
        var updated = model
        guard updated.setAlignment(values[sender.indexOfSelectedItem], column: sender.tag) else { return }
        selectedColumn = sender.tag
        commit(updated, rebuild: true)
    }

    private func commit(_ updated: MarkdownTable, rebuild: Bool = false) {
        guard updated != model else { return }
        model = updated
        session?.commit(updated, rebuild: rebuild)
        updateControlAvailability()
    }

    private func updateControlAvailability() {
        removeRowButton?.isEnabled = !model.rows.isEmpty
        removeColumnButton?.isEnabled = model.headers.count > 1
    }

    private func alignmentIndex(_ alignment: TableAlignment) -> Int {
        switch alignment { case .none: return 0; case .left: return 1; case .center: return 2; case .right: return 3 }
    }
}
