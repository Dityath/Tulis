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
        TestWindowRetainer.retain(view)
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

        // Other suites share the main thread, so this can wait a long time for its turn.
        let deadline = Date(timeIntervalSinceNow: 60)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            @MainActor
            func poll() {
                h.window.displayIfNeeded()
                h.view.layoutSubtreeIfNeeded()
                h.view.textLayoutManager?.ensureLayout(for: h.view.textLayoutManager!.documentRange)

                guard resolvedFixtureAttachments().isEmpty, Date() < deadline else {
                    continuation.resume()
                    return
                }

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: poll)
            }

            poll()
        }

        let resolved = resolvedFixtureAttachments()
        let attachments = h.attachments
        let imageURL = documentURL.deletingLastPathComponent().appendingPathComponent("sample.png")
        let imageExists = FileManager.default.fileExists(atPath: imageURL.path)
        let imageSize = (try? imageURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(String.init) ?? "unavailable"
        let attachmentDetails = attachments.map { attachment in
            let size = attachment.image?.size
            return "image=\(size.map { "\($0.width)x\($0.height)" } ?? "nil"), bounds=\(attachment.bounds.width)x\(attachment.bounds.height)"
        }.joined(separator: "; ")
        let timeoutReason = attachments.isEmpty
            ? "no MarkdownImageAttachment was created"
            : "attachment exists but decoded image is nil, has the wrong size, or has empty bounds"
        #expect(resolved.count == 1, "Timed out waiting for fixture image: \(timeoutReason); attachments=\(attachments.count) [\(attachmentDetails)]; documentURL=\(documentURL.path); imageExists=\(imageExists); imageFileSize=\(imageSize)")
        #expect(h.box.value == source, "Rendering must not modify the Markdown source")
    }
}
