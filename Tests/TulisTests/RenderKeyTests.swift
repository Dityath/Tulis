import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

@MainActor
private final class KeyBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct RenderKeyHarness {
    let box: KeyBox
    let view = EditorTextView(usingTextLayoutManager: true)
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow

    init(_ source: String) {
        _ = NSApplication.shared
        box = KeyBox(source)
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
        coordinator.refresh(preserving: NSRange(location: 0, length: 0))
    }

    /// Moves the caret like a user would: through the text view's display selection.
    func moveCaret(toSource location: Int) {
        guard let projection = coordinator.projection,
              let display = projection.displayRange(forSourceRange: NSRange(location: location, length: 0)) else { return }
        view.setSelectedRange(display)
    }

    /// The projection a from-scratch render would show for the current source selection.
    var expectedDisplay: String {
        let analysis = MarkdownAnalysis(source: box.value)
        return MarkdownProjection(
            analysis: analysis,
            selection: coordinator.sourceSelection,
            revealAll: false,
            renderedImageRanges: analysis.images.map(\.range),
            renderedTableRanges: analysis.tables.map(\.range),
            explicitBlockEditing: true
        ).string
    }
}

@Suite("Render key", .serialized)
@MainActor
struct RenderKeyTests {
    private static let source = """
    Plain **bold** paragraph with `code`

    - one
      - nested *item*
    - two

    1. first
       1. inner
    2. second

    - [ ] todo
    - [x] done

    | A | B |
    | --- | --- |
    | 1 | 2 |

    ![alt](missing.png)

    ```swift
    let x = 1
    ```

    ---

    End

    """

    @Test func displayedTextMatchesAFreshProjectionAtEveryCaretPosition() {
        let h = RenderKeyHarness(Self.source)
        let length = (Self.source as NSString).length
        for location in 0...length {
            h.moveCaret(toSource: location)
            #expect(h.view.string == h.expectedDisplay, "stale projection at source offset \\(location)")
        }
        for location in stride(from: length, through: 0, by: -1) {
            h.moveCaret(toSource: location)
            #expect(h.view.string == h.expectedDisplay, "stale projection moving back at source offset \\(location)")
        }
    }

    @Test func caretMovesBetweenListItemsUpdateTheListPrefix() {
        let source = Self.source as NSString
        let h = RenderKeyHarness(Self.source)
        let offsets = ["one", "nested", "two", "first", "inner", "second", "todo", "done", "one", "second", "nested"]
            .map { source.range(of: $0).location + 1 }
        var seen: Set<String> = []
        for offset in offsets {
            h.moveCaret(toSource: offset)
            #expect(h.view.string == h.expectedDisplay, "stale list prefix at source offset \\(offset)")
            seen.insert(h.view.string)
        }
        // Entering different items must have changed what is shown at least once.
        #expect(seen.count > 1)
    }

    @Test func editsAfterSkippedRendersStillShowTheFreshProjection() {
        let plainSource = "First plain paragraph\n\nSecond plain paragraph\n\nThird plain paragraph\n"
        let h = RenderKeyHarness(plainSource)
        let source = plainSource as NSString
        let first = source.range(of: "First").location
        let second = source.range(of: "Second").location
        h.moveCaret(toSource: first + 2)
        let key = h.coordinator.lastRenderKey
        #expect(key != nil)

        // Same plain paragraph, then a different plain paragraph: the key must not change,
        // proving refresh() took the skip path.
        h.moveCaret(toSource: first + 9)
        #expect(h.coordinator.lastRenderKey == key, "moving within a plain paragraph must skip the render")
        #expect(h.coordinator.sourceSelection == NSRange(location: first + 9, length: 0))
        h.moveCaret(toSource: second + 3)
        #expect(h.coordinator.lastRenderKey == key, "moving to another plain paragraph must skip the render")
        #expect(h.coordinator.sourceSelection == NSRange(location: second + 3, length: 0))

        h.view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        let expected = source.replacingCharacters(in: NSRange(location: second + 3, length: 0), with: "x")
        #expect(h.box.value == expected)
        #expect(h.view.string == h.expectedDisplay)
        #expect(h.coordinator.sourceSelection == NSRange(location: second + 4, length: 0))
    }

    @Test func editsAfterCaretMovesAcrossRichBlocksStillShowTheFreshProjection() {
        let h = RenderKeyHarness(Self.source)
        let source = Self.source as NSString
        h.moveCaret(toSource: source.range(of: "two").location + 1)
        h.moveCaret(toSource: source.range(of: "End").location + 1)
        h.view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(h.box.value.contains("Ex"))
        #expect(h.view.string == h.expectedDisplay)
        h.moveCaret(toSource: source.range(of: "first").location + 1)
        #expect(h.view.string == h.expectedDisplay)
    }
}
