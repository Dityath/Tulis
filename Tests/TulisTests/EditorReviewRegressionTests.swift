import AppKit
import SwiftUI
import Testing
@testable import Tulis

@MainActor
private final class ReviewSourceBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct ReviewEditorHarness {
    let box: ReviewSourceBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow
    let scroll: NSScrollView

    init(_ source: String, documentURL: URL? = nil) {
        _ = NSApplication.shared
        box = ReviewSourceBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        view.usesFindBar = true
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: documentURL)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        scroll = NSScrollView(frame: window.contentView!.bounds)
        scroll.documentView = view
        window.contentView?.addSubview(scroll)
        TestWindowRetainer.retain(window)
        coordinator.refresh(preserving: NSRange(location: (source as NSString).length, length: 0))
    }

    func range(_ text: String) -> NSRange { (view.string as NSString).range(of: text) }
}

@Suite("Editor review regressions", .serialized)
@MainActor
struct EditorReviewRegressionTests {
    @Test func markedCompositionCommitAndUndoKeepExactSource() {
        let h = ReviewEditorHarness("prefix suffix")
        h.view.setSelectedRange(NSRange(location: h.range("suffix").location, length: 0))
        h.view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        h.view.unmarkText()
        h.view.insertText("ほん", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.box.value == "prefix にほんsuffix", "source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription)")
        #expect(h.view.string == "prefix にほんsuffix")
        h.view.undoManager?.undo()
        #expect(h.box.value == "prefix suffix", "source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription)")
    }

    @Test func cancelCompositionRetainsOriginalAndTypingStillWorks() {
        let h = ReviewEditorHarness("before after")
        h.view.setSelectedRange(NSRange(location: h.range("after").location, length: 0))
        h.view.setMarkedText("仮", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        h.view.cancelOperation(nil)
        #expect(h.box.value == "before after", "source after cancel=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription) hasMarkedText=\(h.view.hasMarkedText())")
        #expect(h.view.string == "before after", "source after cancel=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription) hasMarkedText=\(h.view.hasMarkedText())")
        h.view.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.box.value == "before !after", "source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription) hasMarkedText=\(h.view.hasMarkedText())")
    }

    @Test func selectAllAndCopyFromOutsideFormattedTextIncludesOpeningMarkers() {
        let h = ReviewEditorHarness("**bold**\n\nelsewhere")
        h.view.setSelectedRange(h.range("elsewhere"))
        h.view.selectAll(nil)
        h.view.copy(nil)
        #expect(h.coordinator.copySelection() == "**bold**\n\nelsewhere")
        #expect(h.box.value == "**bold**\n\nelsewhere")
    }

    @Test func nativeReplaceAllEditsRepeatedVisibleTextAndUndoRestoresSource() throws {
        let source = "**needle** and needle"
        let h = ReviewEditorHarness(source)
        let undo = try #require(h.view.undoManager)
        undo.groupsByEvent = false
        h.view.performTextFinderAction(actionWithTag(NSTextFinder.Action.showReplaceInterface.rawValue))
        guard let findBar = h.scroll.findBarView else {
            Issue.record("AppKit did not create a native find bar for replace-all; source=\(h.box.value.debugDescription), display=\(h.view.string.debugDescription)")
            return
        }
        func descend(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descend) }
        let fields = descend(findBar).compactMap { $0 as? NSTextField }
        let query = fields.first { $0 is NSSearchField }
        let replacement = fields.first { !($0 is NSSearchField) && $0.isEditable }
        guard let query, let replacement else {
            Issue.record("Native replace bar controls unavailable; source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription)")
            return
        }
        query.stringValue = "needle"
        replacement.stringValue = "token"
        if let action = query.action { _ = query.sendAction(action, to: query.target) }
        if let action = replacement.action { _ = replacement.sendAction(action, to: replacement.target) }
        undo.beginUndoGrouping()
        h.view.performTextFinderAction(actionWithTag(NSTextFinder.Action.replaceAll.rawValue))
        undo.endUndoGrouping()
        #expect(h.box.value == "**token** and token", "source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription)")
        #expect(h.view.string == "**token** and token")
        // One undo restores the full original; redo re-applies every replacement.
        undo.undo()
        #expect(h.box.value == source, "source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription)")
        #expect(!undo.canUndo)
        undo.redo()
        #expect(h.box.value == "**token** and token")
    }

    private func actionWithTag(_ tag: Int) -> NSMenuItem { let item = NSMenuItem(); item.tag = tag; return item }

    @Test func findCloseKeepsTheCurrentMatchSelection() {
        let h = ReviewEditorHarness("one match, another match")
        h.view.performTextFinderAction(actionWithTag(NSTextFinder.Action.showFindInterface.rawValue))
        h.view.setSelectedRange(h.range("another"))
        let match = h.view.selectedRange()
        h.view.performTextFinderAction(actionWithTag(NSTextFinder.Action.hideFindInterface.rawValue))
        #expect(h.view.selectedRange() == match)
        #expect(h.box.value == "one match, another match")
    }

    @Test func tableFieldEditorCommitsOnTabBeforeNextCellEdit() throws {
        let source = "| A | B |\n| --- | --- |\n| left | right |\n\noutside"
        let h = ReviewEditorHarness(source)
        let undoManager = try #require(h.view.undoManager)
        undoManager.groupsByEvent = false
        let storage = try #require((h.view.textLayoutManager?.textContentManager as? NSTextContentStorage)?.attributedString)
        let attachment = try #require(storage.attribute(.attachment, at: 0, effectiveRange: nil) as? MarkdownTableAttachment)
        let location = try #require(h.view.textLayoutManager?.textContentManager?.documentRange.location)
        let provider = try #require(attachment.viewProvider(for: h.view, location: location, textContainer: h.view.textContainer))
        provider.loadView()
        let tableView = try #require(provider.view)
        h.window.contentView?.addSubview(tableView)
        // The grid nests field controls under cell/stack views.
        func descend(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(descend) }
        let allFields = descend(tableView)
        #expect(allFields.count >= 4)
        let first = try #require(allFields.first { $0.stringValue == "left" })
        let second = try #require(allFields.first { $0.stringValue == "right" })
        first.nextKeyView = second
        second.nextKeyView = h.view
        h.window.makeKeyAndOrderFront(nil)
        defer {
            h.window.makeFirstResponder(h.view)
            h.window.orderOut(nil)
        }
        h.window.makeFirstResponder(first)
        let firstEditor = try #require(first.currentEditor() as? NSTextView)
        firstEditor.setSelectedRange(NSRange(location: 0, length: (firstEditor.string as NSString).length))
        firstEditor.insertText("first edit", replacementRange: NSRange(location: 0, length: (firstEditor.string as NSString).length))
        let tab = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: h.window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
        undoManager.beginUndoGrouping()
        h.window.sendEvent(tab)
        undoManager.endUndoGrouping()
        #expect(h.window.firstResponder === second || second.currentEditor() != nil)
        #expect(h.box.value == "| A | B |\n| --- | --- |\n| first edit | right |\n\noutside", "source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription)")
        h.window.makeFirstResponder(second)
        let secondEditor = try #require(second.currentEditor() as? NSTextView)
        secondEditor.setSelectedRange(NSRange(location: 0, length: (secondEditor.string as NSString).length))
        secondEditor.insertText("second edit", replacementRange: NSRange(location: 0, length: (secondEditor.string as NSString).length))
        undoManager.beginUndoGrouping()
        h.window.makeFirstResponder(h.view)
        undoManager.endUndoGrouping()
        #expect(second.currentEditor() == nil, "second field did not end editing; responder=\(String(describing: type(of: h.window.firstResponder))) editor=\(String(describing: second.currentEditor()))")
        let afterSecondEdit = "| A | B |\n| --- | --- |\n| first edit | second edit |\n\noutside"
        #expect(h.box.value == afterSecondEdit, "source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription) firstField=\(first.stringValue.debugDescription) secondField=\(second.stringValue.debugDescription) firstEditor=\(firstEditor.string.debugDescription) secondEditor=\(secondEditor.string.debugDescription) responder=\(String(describing: type(of: h.window.firstResponder)))")
        undoManager.undo()
        #expect(h.box.value == "| A | B |\n| --- | --- |\n| first edit | right |\n\noutside", "source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription)")
    }

    @Test func documentURLSynchronizationRendersAnImageWithoutChangingSource() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("note.md")
        let source = "![sample](photo.png)\n\noutside"
        let h = ReviewEditorHarness(source)
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p1sAAAAASUVORK5CYII="))
        try png.write(to: folder.appendingPathComponent("photo.png"))
        h.coordinator.synchronize(source: source, documentURL: document)
        let deadline = ContinuousClock.now + .seconds(2)
        while !h.view.string.contains("\u{FFFC}") && ContinuousClock.now < deadline { await Task.yield() }
        #expect(h.view.string.contains("\u{FFFC}"), "source=\(h.box.value.debugDescription) display=\(h.view.string.debugDescription)")
        #expect(h.box.value == source)
    }
}
