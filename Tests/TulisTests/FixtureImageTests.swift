import AppKit
import SwiftUI
import Testing
@testable import Tulis

@MainActor
private final class FixtureImageSourceBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct FixtureImageEditorHarness {
    let box: FixtureImageSourceBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow

    init(source: String, documentURL: URL) {
        _ = NSApplication.shared
        box = FixtureImageSourceBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: documentURL)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView?.addSubview(view)
        coordinator.refresh(preserving: NSRange(location: (source as NSString).length, length: 0))
    }

    var attachments: [NSTextAttachment] {
        guard let storage = (view.textLayoutManager?.textContentManager as? NSTextContentStorage)?.attributedString else { return [] }
        var result: [NSTextAttachment] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment { result.append(attachment) }
        }
        return result
    }
}

@Suite("Fixture image rendering", .serialized)
@MainActor
struct FixtureImageTests {
    @Test func fixtureImageResolvesToInlineAttachmentWithoutChangingMarkdown() async throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureDirectory = repository.appendingPathComponent("docs/fixtures", isDirectory: true)
        let documentURL = fixtureDirectory.appendingPathComponent("priority-1.md")
        let source = try String(contentsOf: documentURL, encoding: .utf8)
        let h = FixtureImageEditorHarness(source: source, documentURL: documentURL)
        let expectedImageSize = NSSize(width: 17, height: 13)

        func resolvedFixtureAttachments() -> [NSTextAttachment] {
            h.attachments.filter { attachment in
                guard let image = attachment.image else { return false }
                return image.size == expectedImageSize
                    && attachment.bounds.width > 0
                    && attachment.bounds.height > 0
            }
        }

        let deadline = ContinuousClock.now + .seconds(3)
        while resolvedFixtureAttachments().isEmpty && ContinuousClock.now < deadline {
            await Task.yield()
        }

        let resolved = resolvedFixtureAttachments()
        #expect(resolved.count == 1, "Expected one decoded fixture image with nonzero attachment bounds; display=\(h.view.string.debugDescription)")
        #expect(h.box.value == source, "Rendering must not modify the Markdown source")
    }
}
