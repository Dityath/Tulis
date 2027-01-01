import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

/// Stands in for the SwiftUI document that owns the Markdown text. Like `FileDocumentConfiguration.document`,
/// it registers its own Undo action, which restores the whole text, whenever the text is set.
@MainActor
final class HardeningSourceBox {
    var value: String
    var undoManager: () -> UndoManager? = { nil }
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.set($0) }) }

    private func set(_ newValue: String) {
        let old = value
        guard old != newValue else { return }
        value = newValue
        undoManager()?.registerUndo(withTarget: self) { $0.set(old) }
    }
}

@MainActor
final class HardeningAlertLog {
    var messages: [String] = []
}

/// The production editor (EditorTextView driven by MarkdownEditor.Coordinator) in an
/// offscreen window, assembled like the audit repro harness that is known to load the document.
@MainActor
struct HardeningEditor {
    static let noReplacement = NSRange(location: NSNotFound, length: 0)

    let box: HardeningSourceBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow
    let scroll: NSScrollView
    let alerts: HardeningAlertLog

    /// `caret` is a source offset. Throws when the editor did not load `source`, so a broken
    /// setup fails the test instead of being counted as a known issue.
    init(_ source: String, caret: Int = 0, documentURL: URL? = nil) throws {
        _ = NSApplication.shared
        box = HardeningSourceBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: documentURL)
        let log = HardeningAlertLog()
        alerts = log
        // A real NSAlert is modal and would block the run on the owner's Mac.
        coordinator.presentAlert = { alert in
            log.messages.append(alert.messageText)
            return .alertSecondButtonReturn
        }
        view.handler = coordinator
        view.delegate = coordinator
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        scroll = NSScrollView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(scroll)
        TestWindowRetainer.retain(view)
        view.textContainer?.widthTracksTextView = true
        scroll.documentView = view
        // Asked each time, because a test can put the window into a document later.
        box.undoManager = { [weak view] in view?.undoManager }
        view.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: 480)
        view.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        coordinator.attach(view, scrollView: scroll)
        // attach() alone leaves the view empty, and checks against an empty editor pass for the wrong reason.
        coordinator.refresh(preserving: NSRange(location: caret, length: 0))
        window.makeFirstResponder(view)
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()

        let projection = try #require(coordinator.projection, "the editor never rendered the document")
        try #require(view.string == projection.string, "display \(view.string.debugDescription) is not the rendered projection")
        try #require(coordinator.source == source && box.value == source, "the editor did not load \(source.debugDescription)")
        try #require(source.isEmpty || !view.string.isEmpty, "the editor shows nothing for \(source.debugDescription)")
        try #require(view.undoManager != nil, "the editor has no undo manager")
        try #require(coordinator.sourceSelection == NSRange(location: caret, length: 0),
                     "caret is at \(coordinator.sourceSelection), expected \(caret)")
    }

    var source: String { coordinator.source }
    var undoManager: UndoManager { view.undoManager! }

    /// Attached to failing expectations so the Mac log shows what the editor held.
    var state: String {
        "source=\(source.debugDescription) binding=\(box.value.debugDescription) display=\(view.string.debugDescription) selection=\(coordinator.sourceSelection) marked=\(view.hasMarkedText()) composing=\(coordinator.isMarkedTextActive)"
    }

    /// Types one character at a time, the way keystrokes arrive.
    func type(_ text: String) {
        for character in text { view.insertText(String(character), replacementRange: Self.noReplacement) }
    }

    /// Inserts `text` in one call, the way a paste or an input-method commit arrives.
    func insert(_ text: String) {
        view.insertText(text, replacementRange: Self.noReplacement)
    }

    func command(_ selector: Selector) {
        view.doCommand(by: selector)
    }

    func displayRange(of text: String) throws -> NSRange {
        let range = (view.string as NSString).range(of: text)
        try #require(range.location != NSNotFound, "\(text.debugDescription) is not on screen; display=\(view.string.debugDescription)")
        return range
    }

    func select(displayed text: String) throws {
        view.setSelectedRange(try displayRange(of: text))
    }

    /// Pastes through a private pasteboard; the general one belongs to the owner.
    func paste(_ text: String) {
        let board = NSPasteboard(name: NSPasteboard.Name("tulis-hardening-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString(text, forType: .string)
        view.pasteContent(from: board)
    }

    func openCell(row: Int, column: Int, table index: Int = 0) throws -> TableCellEditor {
        let tables = MarkdownAnalysis(source: source).tables
        try #require(tables.indices.contains(index), "no table \(index) in \(source.debugDescription)")
        view.beginTableCellEditing(sourceLocation: tables[index].range.location, row: row, column: column)
        return try #require(view.activeTableCell, "the cell editor did not open; \(state)")
    }

    func typeAtEnd(of cell: TableCellEditor, _ text: String) {
        cell.textView.insertText(text, replacementRange: NSRange(location: cell.textView.string.utf16.count, length: 0))
    }

    /// Runs `body` as one user event. The end of an event-loop turn is what closes an undo group in the app;
    /// opening a group by hand would leave an empty undo step behind whenever `body` registers nothing.
    func event(_ body: () throws -> Void) rethrows {
        try body()
        RunLoop.main.run(mode: .default, before: .distantPast)
    }
}

struct HardeningFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("tulis-hardening-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    var document: URL { url.appendingPathComponent("note.md") }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

enum HardeningImages {
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p1sAAAAASUVORK5CYII=")!

    static func jpeg() throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 3,
                                                hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(rep.representation(using: .jpeg, properties: [:]))
    }

    static func writePDF(to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 64, height: 64)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
    }
}

/// Polls while yielding the main actor, so image decodes and main-queue work can finish.
@MainActor
func hardeningWait(timeout: Duration = .seconds(60), until condition: () -> Bool) async throws -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}
