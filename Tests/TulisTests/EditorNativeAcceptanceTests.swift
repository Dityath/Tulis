import AppKit
import SwiftUI
import Testing
@testable import Tulis

@MainActor
private final class SourceBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> {
        Binding(get: { self.value }, set: { self.value = $0 })
    }
}

@MainActor
private struct NativeEditorHarness {
    let box: SourceBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow

    init(_ source: String, documentURL: URL? = nil) {
        _ = NSApplication.shared
        box = SourceBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: documentURL)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView?.addSubview(view)
        coordinator.refresh(preserving: NSRange(location: (source as NSString).length, length: 0))
    }

    func displayRange(of text: String) -> NSRange {
        (view.string as NSString).range(of: text)
    }

    func attachment(atDisplayIndex index: Int) -> NSTextAttachment? {
        guard let attributed = contentStorage?.attributedString, index >= 0, index < attributed.length else { return nil }
        return attributed.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment
    }

    func firstAttachment() -> NSTextAttachment? {
        guard let attributed = contentStorage?.attributedString else { return nil }
        for index in 0..<attributed.length {
            if let attachment = attributed.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment { return attachment }
        }
        return nil
    }

    private var contentStorage: NSTextContentStorage? {
        view.textLayoutManager?.textContentManager as? NSTextContentStorage
    }
}

private let nativeAcceptancePNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p1sAAAAASUVORK5CYII=")!

@Suite("Native editor acceptance", .serialized)
@MainActor
struct EditorNativeAcceptanceTests {
    @Test func realTextViewTypingPreservesExactUnicodeMarkdownSource() {
        let h = NativeEditorHarness("")
        #expect(viewUsesTextKit2(h.view))
        for character in ["*", "*", "🙂", "e\u{301}", "*", "*"] {
            h.view.insertText(character, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        #expect(h.box.value == "**🙂e\u{301}**")
        #expect(!(h.box.value as NSString).contains("\u{FFFC}"))
    }

    @Test func nativeNewlineTabAndBacktabEditListSource() {
        let h = NativeEditorHarness("- parent\n- child\n- next")
        h.view.setSelectedRange(NSRange(location: h.displayRange(of: "child").location + 5, length: 0))
        h.view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.box.value == "- parent\n- child\n- \n- next")

        let indentHarness = NativeEditorHarness("- parent\n- child\n- next")
        indentHarness.view.setSelectedRange(NSRange(location: indentHarness.displayRange(of: "child").location, length: 0))
        indentHarness.view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(indentHarness.box.value == "- parent\n  - child\n- next")
        indentHarness.view.setSelectedRange(NSRange(location: indentHarness.displayRange(of: "child").location, length: 0))
        indentHarness.view.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        #expect(indentHarness.box.value == "- parent\n- child\n- next")
    }

    @Test func formattingUndoRedoSurvivesProjectionOnlySelectionChanges() {
        let h = NativeEditorHarness("before bold after")
        let word = h.displayRange(of: "bold")
        h.view.setSelectedRange(word)
        h.view.toggleBold(nil)
        #expect(h.box.value == "before **bold** after")
        h.view.setSelectedRange(h.displayRange(of: "before"))
        #expect(h.box.value == "before **bold** after")
        h.view.undoManager?.undo()
        #expect(h.box.value == "before bold after")
        h.view.undoManager?.redo()
        #expect(h.box.value == "before **bold** after")
    }

    @Test func findRevealAndCloseRestoreSourceProjectionAndSelection() {
        let h = NativeEditorHarness("**bold** tail")
        h.view.setSelectedRange(h.displayRange(of: "bold"))
        h.coordinator.setFindVisible(true)
        #expect(h.view.string == "**bold** tail")
        h.view.setSelectedRange(NSRange(location: 0, length: 0))
        h.coordinator.setFindVisible(false)
        #expect(h.view.selectedRange() == NSRange(location: 0, length: 0))
        #expect(h.box.value == "**bold** tail")
        #expect(!(h.view.string as NSString).contains("\u{FFFC}"))
    }

    @Test func taskAttachmentTogglesAtDocumentStartAndUndoRestoresMarkdown() throws {
        let h = NativeEditorHarness("- [ ] task\n\noutside")
        #expect(h.view.string.contains("\u{FFFC}"))
        let attachment = try #require(h.firstAttachment() as? MarkdownTaskAttachment)
        attachment.onToggle()
        #expect(h.box.value == "- [x] task\n\noutside")
        h.view.undoManager?.undo()
        #expect(h.box.value == "- [ ] task\n\noutside")
        #expect(!(h.box.value as NSString).contains("\u{FFFC}"))
    }

    @Test func staleTaskCallbackCannotOverwriteNewerSource() throws {
        let h = NativeEditorHarness("- [ ] task\n\noutside")
        let attachment = try #require(h.firstAttachment() as? MarkdownTaskAttachment)
        let oldCallback = attachment.onToggle
        h.view.setSelectedRange(NSRange(location: h.view.string.utf16.count, length: 0))
        h.view.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        oldCallback()
        #expect(h.box.value == "- [ ] task\n\noutside!")
    }

    @Test func tableAttachmentEditAtDocumentStartCommitsAndPreservesSuffix() throws {
        let source = "| A | B |\n| --- | --- |\n| left | right |\n\noutside"
        let h = NativeEditorHarness(source)
        #expect(h.view.string.contains("\u{FFFC}"))
        let attachment = try #require(h.firstAttachment() as? MarkdownTableAttachment)
        var first = attachment.table
        let firstChanged = first.setCell(row: 0, column: 0, text: "start")
        #expect(firstChanged)
        attachment.replace(with: first)
        #expect(h.box.value == "| A | B |\n| --- | --- |\n| start | right |\n\noutside")
    }

    @Test func tableAttachmentEditsAtDocumentEndSequentiallyAndRejectsStaleRange() throws {
        let source = "before\n\n| A | B |\n| --- | --- |\n| left | right |"
        let h = NativeEditorHarness(source)
        h.coordinator.refresh(preserving: NSRange(location: 0, length: 0))
        let firstAttachment = try #require(h.firstAttachment() as? MarkdownTableAttachment)
        var first = firstAttachment.table
        let firstChanged = first.setCell(row: 0, column: 0, text: "start")
        #expect(firstChanged)
        firstAttachment.replace(with: first)
        #expect(h.box.value.contains("| start | right |"))
        #expect(h.box.value.hasPrefix("before\n\n"))

        let refreshed = try #require(h.firstAttachment() as? MarkdownTableAttachment)
        var last = refreshed.table
        let lastChanged = last.setCell(row: 0, column: 1, text: "end")
        #expect(lastChanged)
        refreshed.replace(with: last)
        #expect(h.box.value.contains("| start | end |"))

        let stale = refreshed
        h.view.setSelectedRange(NSRange(location: h.view.string.utf16.count, length: 0))
        h.view.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        var staleModel = stale.table
        let staleChanged = staleModel.setCell(row: 0, column: 0, text: "stale")
        #expect(staleChanged)
        stale.replace(with: staleModel)
        #expect(h.box.value.hasSuffix("!"))
        #expect(!h.box.value.contains("stale"))
    }

    @Test func copySelectionReturnsCompleteMarkdownIncludingHiddenDelimiters() {
        let h = NativeEditorHarness("**bold** and *italic*")
        h.view.setSelectedRange(NSRange(location: 0, length: h.view.string.utf16.count))
        #expect(h.coordinator.copySelection() == "**bold** and *italic*")
    }

    @Test func markedTextCommitsExactTextWithoutTypingPairRules() {
        let h = NativeEditorHarness("")
        h.view.setMarkedText("*", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        h.view.insertText("*", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.box.value == "*")
    }

    @Test func unmarkCommitsCompositionAndNextTypingIsNotLost() async {
        let h = NativeEditorHarness("before after")
        h.view.setSelectedRange(NSRange(location: 7, length: 0))
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        h.view.unmarkText()
        #expect(h.box.value == "before かなafter")
        h.view.insertText("かな", replacementRange: NSRange(location: NSNotFound, length: 0))
        await Task.yield()
        h.view.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.box.value == "before かな!after")
        await Task.yield()
        h.view.undoManager?.undo()
        #expect(h.box.value == "before かなafter")
    }

    @Test func cancelledMarkedTextRestoresProjectionAndNextTypingWorks() {
        let h = NativeEditorHarness("start **bold** end")
        h.view.setSelectedRange(NSRange(location: 0, length: 0))
        let sourceView = h.view.string
        h.view.setMarkedText("仮", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        h.view.cancelOperation(nil)
        #expect(h.box.value == "start **bold** end")
        #expect(h.view.string == sourceView)
        h.view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.box.value == "xstart **bold** end")
    }

    @Test func unsupportedRichPasteUsesPlainTextOnly() {
        let h = NativeEditorHarness("start end")
        let board = NSPasteboard(name: NSPasteboard.Name("tulis-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        let rich = NSAttributedString(string: "**plain**", attributes: [.font: NSFont.boldSystemFont(ofSize: 20)])
        // Rich text flavor plus its plain-text flavor, as a real app would publish.
        if let rtf = try? rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            board.setData(rtf, forType: .rtf)
        }
        board.setString("**plain**", forType: .string)
        h.view.setSelectedRange(NSRange(location: h.view.string.utf16.count, length: 0))
        h.view.pasteContent(from: board)
        // pasteContent inserts only the string flavor, as exact Markdown source.
        #expect(h.box.value == "start end**plain**")
        #expect(!(h.box.value as NSString).contains("\u{FFFC}"))
    }

    @Test func missingImageStaysMarkdownThenRendersAfterDocumentURLRefresh() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("note.md")
        let source = "![sample](photo.png)\n\noutside"
        let h = NativeEditorHarness(source)
        #expect(!h.view.string.contains("\u{FFFC}"))
        #expect(h.view.string.contains("![sample](photo.png)"))

        try nativeAcceptancePNG.write(to: folder.appendingPathComponent("photo.png"))
        h.coordinator.synchronize(source: source, documentURL: document)
        let deadline = ContinuousClock.now + .seconds(3)
        while !h.view.string.contains("\u{FFFC}") && ContinuousClock.now < deadline { await Task.yield() }
        #expect(h.view.string.contains("\u{FFFC}"))
        #expect(h.box.value == source)
    }
}

@MainActor
private func viewUsesTextKit2(_ view: EditorTextView) -> Bool {
    view.textLayoutManager != nil
}
