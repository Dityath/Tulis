import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

@MainActor
private final class IncrementalBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct IncrementalHarness {
    let box: IncrementalBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow

    init(_ source: String) {
        _ = NSApplication.shared
        box = IncrementalBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: nil, commandTarget: nil)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView?.addSubview(view)
        TestWindowRetainer.retain(view)
        coordinator.refresh(preserving: NSRange(location: 0, length: 0))
    }

    func range(_ text: String) -> NSRange { (view.string as NSString).range(of: text) }

    func attachments() -> [(range: NSRange, value: NSTextAttachment)] {
        guard let storage = view.textStorage else { return [] }
        var found: [(NSRange, NSTextAttachment)] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let value = value as? NSTextAttachment { found.append((range, value)) }
        }
        return found
    }
}

@MainActor
private final class EditRecorder {
    private(set) var ranges: [NSRange] = []
    private var token: NSObjectProtocol?
    init(_ storage: NSTextStorage) {
        token = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil) { [weak self] note in
            guard let storage = note.object as? NSTextStorage else { return }
            let range = storage.editedRange
            MainActor.assumeIsolated { self?.ranges.append(range) }
        }
    }
    func stop() { token.map(NotificationCenter.default.removeObserver) }
}

@Suite("Incremental render", .serialized)
@MainActor
struct IncrementalRenderTests {
    private let source = """
    para one

    - [ ] Unchecked task
    - [x] Checked task

    | a | b |
    |---|---|
    | 1 | 2 |

    ---

    para **two**
    """

    @Test("moving the caret between paragraphs keeps task, table and rule attachments untouched")
    func caretMoveKeepsAttachments() throws {
        let h = IncrementalHarness(source)
        let before = h.attachments()
        #expect(before.count == 4)
        let storage = try #require(h.view.textStorage)
        let recorder = EditRecorder(storage)
        h.view.setSelectedRange(NSRange(location: h.range("two").location + 1, length: 0))
        #expect(h.view.string.contains("**two**"))
        h.view.setSelectedRange(NSRange(location: h.range("one").location + 1, length: 0))
        #expect(!h.view.string.contains("**"))
        recorder.stop()
        let after = h.attachments()
        #expect(after.count == before.count)
        for (old, new) in zip(before, after) {
            #expect(old.value === new.value)
            #expect(!recorder.ranges.contains { NSIntersectionRange($0, new.range).length > 0 || NSLocationInRange(new.range.location, $0) })
        }
    }

    @Test("typing in a paragraph only edits that paragraph's display line")
    func typingEditsOnlyCurrentLine() throws {
        let h = IncrementalHarness(source)
        h.view.setSelectedRange(NSRange(location: h.range("one").location + 3, length: 0))
        let before = h.attachments()
        let storage = try #require(h.view.textStorage)
        let recorder = EditRecorder(storage)
        h.view.insertText("!", replacementRange: h.view.selectedRange())
        recorder.stop()
        #expect(h.box.value.hasPrefix("para one!"))
        let after = h.attachments()
        for (old, new) in zip(before, after) { #expect(old.value === new.value) }
        let firstLine = (h.view.string as NSString).lineRange(for: NSRange(location: 0, length: 0))
        #expect(!recorder.ranges.isEmpty)
        #expect(recorder.ranges.allSatisfy { NSMaxRange($0) <= NSMaxRange(firstLine) })
    }

    @Test("toggling a task replaces only that task's attachment")
    func toggleReplacesOnlyThatTask() throws {
        let h = IncrementalHarness(source)
        let before = h.attachments()
        let task = try #require(before.first?.value as? MarkdownTaskAttachment)
        task.onToggle()
        let after = h.attachments()
        #expect(h.box.value.contains("- [x] Unchecked task"))
        #expect(after.count == before.count)
        #expect(after[0].value !== before[0].value)
        for index in 1..<after.count { #expect(after[index].value === before[index].value) }
    }

    @Test("table previews have independent provider views")
    func tableGridSurvivesProviderReplacement() throws {
        let h = IncrementalHarness(source)
        let table = try #require(h.attachments().compactMap { $0.value as? MarkdownTableAttachment }.first)
        let first = table.makeHostView()
        let second = table.makeHostView()
        #expect(first !== second)
        let grid = try #require(second.subviews.first)
        #expect(first.subviews.count >= 1)
        #expect(first.subviews.first !== grid)
        first.removeFromSuperview()
        #expect(grid.superview === second)
    }
}
