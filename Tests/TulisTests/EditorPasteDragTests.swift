import AppKit
import Testing
@testable import Tulis

@MainActor
private final class RecordingHandler: EditorTextViewHandler {
    var inserted: [String] = []
    var imports: [String] = []
    func handleInsert(_ value: String, replacementRange: NSRange) -> Bool { inserted.append(value); return true }
    func handleCommand(_ command: Selector) -> Bool { false }
    func beginMarkedText(replacementRange: NSRange) {}
    func commitMarkedText(_ value: String) {}
    func beginCancelMarkedText() {}
    func cancelMarkedText() {}
    func importImage(_ data: Data, ext: String, at selection: NSRange) { imports.append(ext) }
    func copySelection() -> String { "" }
    func setFindVisible(_ visible: Bool) {}
    func beginFindReplacement() {}
    func endFindReplacement() {}
    func editorWindowDidChange() {}
}

@MainActor
@Suite struct EditorPasteDragTests {
    private func board() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("tulis-test-\(UUID().uuidString)"))
    }

    @Test func pasteboardWithStringAndTIFFPastesText() {
        let view = EditorTextView(usingTextLayoutManager: true)
        let handler = RecordingHandler()
        view.handler = handler
        let pb = board()
        pb.clearContents()
        pb.setString("a\tb", forType: .string)
        pb.setData(Data([0x49, 0x49, 0x2A, 0x00]), forType: .tiff)
        view.pasteContent(from: pb)
        #expect(handler.inserted == ["a\tb"])
        #expect(handler.imports.isEmpty)
        pb.releaseGlobally()
    }

    @Test func bitmapOnlyPasteboardImportsImage() {
        let view = EditorTextView(usingTextLayoutManager: true)
        let handler = RecordingHandler()
        view.handler = handler
        let pb = board()
        pb.clearContents()
        pb.setData(Data([0x49, 0x49, 0x2A, 0x00]), forType: .tiff)
        view.pasteContent(from: pb)
        #expect(handler.imports == ["tiff"])
        pb.releaseGlobally()
    }

    @Test func stringOnlyPasteboardIsNotIntercepted() {
        let view = EditorTextView(usingTextLayoutManager: true)
        let pb = board()
        pb.clearContents()
        pb.setString("hello", forType: .string)
        #expect(!view.shouldInterceptPasteboard(pb))
        pb.setData(Data([1, 2, 3]), forType: .tiff)
        #expect(!view.shouldInterceptPasteboard(pb))
        pb.releaseGlobally()
    }
}
