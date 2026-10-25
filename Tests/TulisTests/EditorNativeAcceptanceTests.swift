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
        TestWindowRetainer.retain(view)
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

    @Test func taskCheckboxImagesRenderDistinctCheckedStatesAtTwentyPoints() throws {
        let uncheckedHarness = NativeEditorHarness("- [ ] task\n\noutside")
        let checkedHarness = NativeEditorHarness("- [x] task\n\noutside")
        let unchecked = try #require((uncheckedHarness.firstAttachment() as? MarkdownTaskAttachment)?.image)
        let checked = try #require((checkedHarness.firstAttachment() as? MarkdownTaskAttachment)?.image)

        #expect(unchecked.size == NSSize(width: 20, height: 20))
        #expect(checked.size == NSSize(width: 20, height: 20))
        #expect(try renderedPixelBytes(unchecked) != renderedPixelBytes(checked))
    }

    @Test func delegateClickOnTaskAttachmentTogglesMarkdownAndOneUndoRestoresIt() throws {
        let h = NativeEditorHarness("- [ ] task\n\noutside")
        let attachment = try #require(h.firstAttachment() as? MarkdownTaskAttachment)
        let cell = NSTextAttachmentCell(imageCell: attachment.image)
        let displayIndex = try #require((h.view.string as NSString).range(of: "\u{FFFC}").location as Int?)

        // This directly exercises NSTextViewDelegate's click-delivery callback; it does not
        // synthesize a mouse event through AppKit's window server.
        h.coordinator.textView(h.view, clickedOn: cell, in: .zero, at: displayIndex)
        #expect(h.box.value == "- [x] task\n\noutside")
        #expect(h.view.undoManager?.canUndo == true)

        h.view.undoManager?.undo()
        #expect(h.box.value == "- [ ] task\n\noutside")
        #expect(h.view.undoManager?.canUndo == false)
    }

    @Test func taskImageHitTestingTogglesOnlyInsideAttachment() throws {
        let h = NativeEditorHarness("- [ ] task\n\noutside")
        let view = h.view
        let manager = try #require(view.textLayoutManager)
        let contentManager = try #require(manager.textContentManager)
        let contentStorage = try #require(contentManager as? NSTextContentStorage)
        let attributed = try #require(contentStorage.attributedString)
        let displayIndex = try #require((view.string as NSString).range(of: "\u{FFFC}").location as Int?)
        #expect(attributed.attribute(.attachment, at: displayIndex, effectiveRange: nil) is MarkdownTaskAttachment)

        // Lay out the real TextKit 2 attachment and address its image rather than invoking
        // NSTextViewDelegate directly. The content-manager location is required by the
        // attachment frame API and is distinct from the display-string integer index.
        view.frame = NSRect(x: 0, y: 0, width: 720, height: 480)
        h.window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        manager.textViewportLayoutController.layoutViewport()
        let contentLocation = try #require(contentManager.location(contentManager.documentRange.location, offsetBy: displayIndex))
        let fragment = try #require(manager.textLayoutFragment(for: contentLocation))
        let fragmentAttachmentFrame = fragment.frameForTextAttachment(at: contentLocation)
        #expect(!fragmentAttachmentFrame.isEmpty)

        // frameForTextAttachment returns fragment-local coordinates. Move it into
        // TextKit's view coordinate space for the production hit-test helper.
        let attachmentFrame = fragmentAttachmentFrame.offsetBy(
            dx: fragment.layoutFragmentFrame.minX,
            dy: fragment.layoutFragmentFrame.minY
        )
        let center = NSPoint(x: attachmentFrame.midX, y: attachmentFrame.midY)
        #expect(view.bounds.contains(center))
        #expect(view.toggleTaskAttachment(at: center))
        #expect(h.box.value == "- [x] task\n\noutside")
        #expect(view.undoManager?.canUndo == true)
        view.undoManager?.undo()
        #expect(h.box.value == "- [ ] task\n\noutside")
        #expect(view.undoManager?.canUndo == false)

        // The point is inside the view but outside the task image's TextKit attachment frame.
        let outsidePointInView = NSPoint(x: attachmentFrame.midX + 32, y: attachmentFrame.midY)
        #expect(view.bounds.contains(outsidePointInView))
        #expect(!attachmentFrame.contains(outsidePointInView))
        #expect(view.toggleTaskAttachment(at: outsidePointInView) == false)

        #expect(h.box.value == "- [ ] task\n\noutside")
        #expect(view.undoManager?.canUndo == false)
    }

    @Test(arguments: [
        ("- [ ] task\n\noutside", NSSelectorFromString("deleteBackward:"), 3, "-  task\n\noutside", 2),
        ("- [ ] task\n\noutside", NSSelectorFromString("deleteForward:"), 2, "-  task\n\noutside", 2),
        ("- [x] task\n\noutside", NSSelectorFromString("deleteBackward:"), 3, "-  task\n\noutside", 2),
        ("- [x] task\n\noutside", NSSelectorFromString("deleteForward:"), 2, "-  task\n\noutside", 2),
    ])
    func deletingAdjacentToTaskCheckboxRemovesWholeMarkerAndLeavesCaretAtMarkerStart(
        source: String, command: Selector, displayCaret: Int, expected: String, expectedCaret: Int
    ) {
        let h = NativeEditorHarness(source)
        h.view.setSelectedRange(NSRange(location: displayCaret, length: 0))
        h.view.doCommand(by: command)

        #expect(h.box.value == expected)
        #expect(h.view.selectedRange() == NSRange(location: expectedCaret, length: 0))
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

    @Test func menuCommandsAreRejectedDuringCompositionAndCommitPreservesText() {
        let h = NativeEditorHarness("hello world")
        h.view.setSelectedRange(NSRange(location: 6, length: 0))
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.view.hasMarkedText())
        h.coordinator.perform(.heading(1))
        h.coordinator.perform(.bold)
        #expect(h.box.value == "hello world")
        #expect(h.view.hasMarkedText())
        h.view.unmarkText()
        #expect(h.box.value == "hello かなworld")
        h.view.undoManager?.undo()
        #expect(h.box.value == "hello world")
    }

    @Test func taskToggleIsRejectedDuringComposition() throws {
        let h = NativeEditorHarness("- [ ] task\n\noutside")
        let attachment = try #require(h.firstAttachment() as? MarkdownTaskAttachment)
        h.view.setSelectedRange(NSRange(location: h.view.string.utf16.count, length: 0))
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        attachment.onToggle()
        #expect(h.box.value == "- [ ] task\n\noutside")
        #expect(h.view.hasMarkedText())
        h.view.unmarkText()
        #expect(h.box.value == "- [ ] task\n\noutsideかな")
        #expect(h.view.string.hasSuffix("かな"))
    }

    @Test func tableEditIsRejectedDuringComposition() throws {
        let source = "| A | B |\n| --- | --- |\n| left | right |\n\noutside"
        let h = NativeEditorHarness(source)
        h.view.setSelectedRange(NSRange(location: h.view.string.utf16.count, length: 0))
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let attachment = try #require(h.firstAttachment() as? MarkdownTableAttachment)
        var updated = attachment.table
        let changed = updated.setCell(row: 0, column: 0, text: "stale")
        #expect(changed)
        attachment.replace(with: updated)
        #expect(h.box.value == source)
        #expect(h.view.hasMarkedText())
        h.view.unmarkText()
        #expect(h.box.value == source + "かな")
        #expect(!h.box.value.contains("stale"))
    }

    @Test func externalSynchronizeDiscardsCompositionAndRendersNewSource() {
        let h = NativeEditorHarness("hello")
        h.view.setSelectedRange(NSRange(location: 5, length: 0))
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        h.coordinator.synchronize(source: "XYZ", documentURL: nil)
        #expect(h.view.string == "XYZ")
        #expect(!h.view.hasMarkedText())
        h.view.setSelectedRange(NSRange(location: 3, length: 0))
        h.view.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.box.value == "XYZ!")
    }

    @Test func undoDuringCompositionLeavesSourceAndViewConsistent() {
        let h = NativeEditorHarness("hello")
        h.view.setSelectedRange(NSRange(location: 5, length: 0))
        h.view.insertText(" world", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.box.value == "hello world")
        h.view.setSelectedRange(NSRange(location: 11, length: 0))
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        h.view.undoManager?.undo()
        #expect(h.box.value == "hello")
        #expect(h.view.string == "hello")
        #expect(!h.view.hasMarkedText())
        h.view.setSelectedRange(NSRange(location: 5, length: 0))
        h.view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.box.value == "hellox")
        #expect(h.view.string == "hellox")
    }

    @Test func pendingImageImportSurvivesUntilCompositionCommits() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("note.md")
        let h = NativeEditorHarness("hello")
        h.view.setSelectedRange(NSRange(location: 5, length: 0))
        let save = Timer(timeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated {
                if NSApp.modalWindow != nil { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
            }
        }
        RunLoop.main.add(save, forMode: .common)
        h.coordinator.importImage(nativeAcceptancePNG, ext: "png", at: NSRange(location: 5, length: 0))
        save.invalidate()

        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        h.coordinator.synchronize(source: h.box.value, documentURL: document)
        h.coordinator.completePendingImageImport()
        #expect(h.box.value == "hello")
        #expect(h.view.hasMarkedText())

        h.view.unmarkText()
        for _ in 0..<5 { await Task.yield() }
        #expect(h.box.value.contains("かな"))
        #expect(h.box.value.contains("!["))
        let assets = folder.appendingPathComponent("note.assets", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: assets.path)
        #expect(files.count == 1)
    }

    @Test func pendingImageImportFollowsEarlierCompositionInsertion() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("note.md")
        let h = NativeEditorHarness("hello world")
        h.view.setSelectedRange(NSRange(location: 11, length: 0))
        let save = Timer(timeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated {
                if NSApp.modalWindow != nil { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
            }
        }
        RunLoop.main.add(save, forMode: .common)
        h.coordinator.importImage(nativeAcceptancePNG, ext: "png", at: NSRange(location: 11, length: 0))
        save.invalidate()

        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 6, length: 0))
        h.coordinator.synchronize(source: h.box.value, documentURL: document)
        h.coordinator.completePendingImageImport()
        h.view.unmarkText()
        for _ in 0..<5 { await Task.yield() }

        #expect(h.box.value.hasPrefix("hello かなworld!["))
    }

    @Test func compositionOverlappingPendingImportCancelsImport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("note.md")
        let h = NativeEditorHarness("hello world")
        h.view.setSelectedRange(NSRange(location: 6, length: 5))
        let save = Timer(timeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated {
                if NSApp.modalWindow != nil { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
            }
        }
        RunLoop.main.add(save, forMode: .common)
        h.coordinator.importImage(nativeAcceptancePNG, ext: "png", at: NSRange(location: 6, length: 5))
        save.invalidate()

        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 6, length: 3))
        h.coordinator.synchronize(source: h.box.value, documentURL: document)
        h.view.unmarkText()
        for _ in 0..<5 { await Task.yield() }

        #expect(h.box.value == "hello かなld")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("note.assets").path))
    }

    @Test func directImageImportIsRejectedDuringComposition() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("note.md")
        let h = NativeEditorHarness("hello", documentURL: document)
        h.view.setSelectedRange(NSRange(location: 5, length: 0))
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))

        h.coordinator.importImage(nativeAcceptancePNG, ext: "png", at: NSRange(location: 5, length: 0))

        #expect(h.box.value == "hello")
        #expect(h.view.hasMarkedText())
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("note.assets").path))
        h.view.unmarkText()
        #expect(h.box.value == "helloかな")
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

    @Test func missingImageShowsEditablePlaceholderThenLoadsAfterDocumentURLRefresh() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("note.md")
        let source = "![sample](photo.png)\n\noutside"
        let h = NativeEditorHarness(source)
        let placeholder = try #require(h.firstAttachment() as? MarkdownBlockAttachment)
        if case .image(let image, _, _) = placeholder.preview.content { #expect(image == nil) }
        else { Issue.record("Missing image should retain an editable placeholder") }

        try nativeAcceptancePNG.write(to: folder.appendingPathComponent("photo.png"))
        h.coordinator.synchronize(source: source, documentURL: document)
        let deadline = ContinuousClock.now + .seconds(3)
        func loaded() -> Bool {
            guard let block = h.firstAttachment() as? MarkdownBlockAttachment,
                  case .image(let image, _, _) = block.preview.content else { return false }
            return image != nil
        }
        while !loaded() && ContinuousClock.now < deadline { await Task.yield() }
        #expect(loaded())
        #expect(h.box.value == source)
    }
}

@MainActor
private func viewUsesTextKit2(_ view: EditorTextView) -> Bool {
    view.textLayoutManager != nil
}

@MainActor
private func renderedPixelBytes(_ image: NSImage) throws -> Data {
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 20,
        pixelsHigh: 20,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ))
    let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    image.draw(in: CGRect(x: 0, y: 0, width: 20, height: 20))
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    let length = bitmap.bytesPerRow * bitmap.pixelsHigh
    return Data(bytes: try #require(bitmap.bitmapData), count: length)
}
