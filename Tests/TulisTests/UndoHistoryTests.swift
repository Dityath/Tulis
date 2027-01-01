import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

@MainActor
private final class UndoBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct UndoHarness {
    let box: UndoBox
    let view = EditorTextView(usingTextLayoutManager: true)
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow
    let undo: UndoManager

    init(_ source: String, caret: Int? = nil) {
        _ = NSApplication.shared
        box = UndoBox(source)
        view.isRichText = true
        view.allowsUndo = true
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: nil)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView?.addSubview(view)
        TestWindowRetainer.retain(view)
        coordinator.refresh(preserving: NSRange(location: caret ?? (source as NSString).length, length: 0))
        undo = view.undoManager!
        undo.groupsByEvent = false
    }

    /// Runs one user action as its own undo group.
    func step(_ body: () -> Void) {
        undo.beginUndoGrouping()
        body()
        undo.endUndoGrouping()
    }

    func type(_ text: String) {
        step { view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    func press(_ text: String) {
        undo.groupsByEvent = true
        view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        RunLoop.main.run(mode: .default, before: .distantPast)
    }

    func undoAll() -> [String] {
        var states = [box.value]
        while undo.canUndo { undo.undo(); states.append(box.value) }
        return states
    }

    func redoAll() -> [String] {
        var states = [box.value]
        while undo.canRedo { undo.redo(); states.append(box.value) }
        return states
    }
}

@Suite("Undo history", .serialized)
@MainActor
struct UndoHistoryTests {
    @Test func typingIsUndoneAndRedoneStepByStep() {
        let h = UndoHarness("start")
        var snapshots = [h.box.value]
        for character in ["a", "b", "c", "d"] {
            h.press(character)
            snapshots.append(h.box.value)
        }
        #expect(snapshots.last == "startabcd")
        #expect(h.undoAll() == ["startabcd", "start"])
        #expect(h.redoAll() == ["start", "startabcd"])
        #expect(h.undoAll() == ["startabcd", "start"])
    }

    @Test func undoRestoresSelectionBeforeTheEdit() {
        let h = UndoHarness("alpha beta", caret: 5)
        h.type("!")
        #expect(h.box.value == "alpha! beta")
        h.undo.undo()
        #expect(h.box.value == "alpha beta")
        #expect(h.view.selectedRange() == NSRange(location: 5, length: 0))
    }

    @Test func enterContinuingAListIsOneUndoStep() {
        let h = UndoHarness("- one")
        h.step { h.view.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
        #expect(h.box.value == "- one\n- ")
        h.undo.undo()
        #expect(h.box.value == "- one")
        h.undo.redo()
        #expect(h.box.value == "- one\n- ")
    }

    @Test func indentAndOutdentUndoInOrder() {
        let h = UndoHarness("- parent\n- child")
        h.step { h.view.doCommand(by: #selector(NSResponder.insertTab(_:))) }
        #expect(h.box.value == "- parent\n  - child")
        h.step { h.view.doCommand(by: #selector(NSResponder.insertBacktab(_:))) }
        #expect(h.box.value == "- parent\n- child")
        h.undo.undo()
        #expect(h.box.value == "- parent\n  - child")
        h.undo.undo()
        #expect(h.box.value == "- parent\n- child")
        h.undo.redo()
        h.undo.redo()
        #expect(h.box.value == "- parent\n- child")
        #expect(!h.undo.canRedo)
    }

    @Test func boldCommandUndoRedo() {
        let h = UndoHarness("before bold after")
        h.view.setSelectedRange((h.view.string as NSString).range(of: "bold"))
        h.step { h.view.toggleBold(nil) }
        #expect(h.box.value == "before **bold** after")
        h.undo.undo()
        #expect(h.box.value == "before bold after")
        h.undo.redo()
        #expect(h.box.value == "before **bold** after")
    }

    @Test func taskToggleUndoRedo() {
        let h = UndoHarness("- [ ] task\n\noutside")
        h.step { h.coordinator.replaceSource(NSRange(location: 2, length: 3), "[x]", expectedRevision: h.coordinator.sourceRevision) }
        #expect(h.box.value == "- [x] task\n\noutside")
        h.undo.undo()
        #expect(h.box.value == "- [ ] task\n\noutside")
        h.undo.redo()
        #expect(h.box.value == "- [x] task\n\noutside")
    }

    @Test func emojiAndCJKEditsUndoExactly() {
        let h = UndoHarness("日本語 🙂 text")
        h.type("👨‍👩‍👧")
        h.type("かな")
        let typed = h.box.value
        #expect(typed == "日本語 🙂 text👨‍👩‍👧かな")
        #expect(h.undoAll().last == "日本語 🙂 text")
        #expect(h.redoAll().last == typed)
    }

    @Test func deletingAnEmojiUndoesToTheWholeCluster() {
        let h = UndoHarness("a🙂")
        h.step { h.view.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
        #expect(h.box.value == "a")
        h.undo.undo()
        #expect(h.box.value == "a🙂")
    }

    @Test func tableCellSessionIsOneUndoStep() {
        let table = "| a | b |\n| --- | --- |\n| 1 | 2 |"
        let source = table + "\n\nAfter\n"
        let h = UndoHarness(source)
        let range = NSRange(location: 0, length: (table as NSString).length)
        #expect(h.coordinator.beginTableCellEditing(range))
        h.step {
            h.coordinator.publishTableCell("| a | b |\n| --- | --- |\n| 1x | 2 |")
            h.coordinator.publishTableCell("| a | b |\n| --- | --- |\n| 1xy | 2 |")
            h.coordinator.publishTableCell("| a | b |\n| --- | --- |\n| 1xyz | 2 |")
        }
        h.coordinator.finishTableCellEditing()
        let edited = h.box.value
        #expect(edited == "| a | b |\n| --- | --- |\n| 1xyz | 2 |\n\nAfter\n")
        #expect(h.undo.undoActionName == "Edit Table Cell")
        h.undo.undo()
        #expect(h.box.value == source)
        #expect(!h.undo.canUndo)
        h.undo.redo()
        #expect(h.box.value == edited)
        h.undo.undo()
        #expect(h.box.value == source)
    }

    @Test func findReplaceBatchIsOneUndoStep() {
        let h = UndoHarness("foo bar foo")
        h.coordinator.beginFindReplacement()
        // NSTextFinder replaces through the text storage; the batch is committed once at the end.
        for range in [NSRange(location: 8, length: 3), NSRange(location: 0, length: 3)] {
            #expect(h.view.shouldChangeText(in: range, replacementString: "baz"))
            h.view.textStorage?.replaceCharacters(in: range, with: "baz")
            h.view.didChangeText()
        }
        h.step { h.coordinator.endFindReplacement() }
        #expect(h.box.value == "baz bar baz")
        h.undo.undo()
        #expect(h.box.value == "foo bar foo")
        h.undo.redo()
        #expect(h.box.value == "baz bar baz")
    }

    @Test func undoPayloadStaysSmallOnALargeDocument() {
        let markdown = LargeDocumentFixture.markdown()
        let h = UndoHarness(markdown)
        let documentLength = (markdown as NSString).length
        let keystrokes = 50
        for _ in 0..<keystrokes { h.press("x") }
        #expect(h.box.value == markdown + String(repeating: "x", count: keystrokes))
        #expect(h.coordinator.undoPayloadUTF16Units < 10_000)
        #expect(h.coordinator.undoPayloadUTF16Units * 100 < documentLength * keystrokes)
        h.undo.undo()
        #expect(h.box.value == markdown)
    }

    @Test func caretMovesBetweenPlainParagraphsDoNotRerender() {
        let source = "first paragraph\n\nsecond paragraph\n\nthird **bold** paragraph"
        let h = UndoHarness(source, caret: 3)
        let key = h.coordinator.lastRenderKey
        #expect(key != nil)
        h.view.setSelectedRange(NSRange(location: (source as NSString).range(of: "second").location + 2, length: 0))
        #expect(h.coordinator.lastRenderKey == key)
        h.view.setSelectedRange(NSRange(location: 4, length: 0))
        #expect(h.coordinator.lastRenderKey == key)
        // Entering a paragraph with hidden syntax must still re-render.
        h.view.setSelectedRange(NSRange(location: (h.view.string as NSString).range(of: "bold").location, length: 0))
        #expect(h.coordinator.lastRenderKey != key)
    }

    @Test func redoDuringCompositionDropsItAndLeavesSourceAndViewConsistent() {
        let h = UndoHarness("hello")
        h.type(" world")
        #expect(h.box.value == "hello world")
        h.undo.undo()
        #expect(h.box.value == "hello")
        #expect(h.undo.canRedo)

        h.view.setSelectedRange(NSRange(location: 5, length: 0))
        // AppKit's own composition bookkeeping would clear the redo stack; keep it so Redo runs while composing.
        h.undo.disableUndoRegistration()
        h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        h.undo.enableUndoRegistration()
        #expect(h.view.hasMarkedText())
        #expect(h.undo.canRedo)
        // AppKit unmarks the composition just before Redo runs; the coordinator must drop it, not commit it.
        nonisolated(unsafe) let view = h.view
        nonisolated(unsafe) let undo = h.undo
        let observer = NotificationCenter.default.addObserver(forName: .NSUndoManagerWillRedoChange, object: h.undo, queue: nil) { _ in
            MainActor.assumeIsolated {
                undo.disableUndoRegistration()
                view.unmarkText()
                undo.enableUndoRegistration()
            }
        }
        h.undo.redo()
        NotificationCenter.default.removeObserver(observer)
        #expect(h.box.value == "hello world")
        #expect(h.view.string == "hello world")
        #expect(!h.view.hasMarkedText())
        #expect(!h.coordinator.isMarkedTextActive)

        h.view.setSelectedRange(NSRange(location: 11, length: 0))
        h.type("!")
        #expect(h.box.value == "hello world!")
        #expect(h.view.string == "hello world!")
        h.undo.undo()
        #expect(h.box.value == "hello world")
        h.undo.undo()
        #expect(h.box.value == "hello")
        #expect(h.view.string == "hello")
        h.undo.redo()
        h.undo.redo()
        #expect(h.box.value == "hello world!")
        #expect(h.view.string == "hello world!")
    }
}
