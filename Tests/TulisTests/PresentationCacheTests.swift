import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite("Presentation caches", .serialized)
struct PresentationCacheTests {
    private func makeDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tulis-presentation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writePNG(to url: URL, shade: CGFloat) throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(calibratedWhite: shade, alpha: 1).setFill()
        NSBezierPath(rect: CGRect(x: 0, y: 0, width: 64, height: 64)).fill()
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }

    private func attachments<T: NSTextAttachment>(of type: T.Type, in text: NSAttributedString) -> [T] {
        var found: [T] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let value = value as? T { found.append(value) }
        }
        return found
    }

    @Test("many images load once each and settle without a refresh loop")
    func manyImagesLoadOnce() async throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let count = 15
        var markdown = ""
        for index in 0..<count {
            try writePNG(to: dir.appendingPathComponent("img\(index).png"), shade: CGFloat(index) / CGFloat(count))
            markdown += "![a](img\(index).png)\n\n"
        }
        markdown += "tail"
        let documentURL = dir.appendingPathComponent("doc.md")
        let presentation = EditorPresentation()
        let analysis = MarkdownAnalysis(source: markdown)
        var refreshes = 0
        var latest = presentation.render(analysis: analysis, selection: NSRange(location: (markdown as NSString).length, length: 0), documentURL: documentURL, revealAll: false, onAssetsReady: {}, onReplaceSource: { _, _ in })
        func rerender() {
            refreshes += 1
            latest = presentation.render(analysis: analysis, selection: NSRange(location: (markdown as NSString).length, length: 0), documentURL: documentURL, revealAll: false, onAssetsReady: { rerender() }, onReplaceSource: { _, _ in })
        }
        rerender()
        for _ in 0..<200 where attachmentCount(latest.text) < count {
            try await Task.sleep(for: .milliseconds(25))
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(attachmentCount(latest.text) == count)
        #expect(presentation.decodeCounts.count == count)
        #expect(presentation.decodeCounts.values.allSatisfy { $0 == 1 })
        #expect(refreshes <= count + 1)
        let settled = refreshes
        try await Task.sleep(for: .milliseconds(300))
        #expect(refreshes == settled)
    }

    private func attachmentCount(_ text: NSAttributedString) -> Int {
        var n = 0
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if value != nil { n += 1 }
        }
        return n
    }

    @Test("typing above a table keeps the same table session")
    func tableSessionSurvivesShift() throws {
        let presentation = EditorPresentation()
        let table = "| A | B |\n| --- | --- |\n| 1 | 2 |\n"
        func render(_ source: String) -> NSAttributedString {
            presentation.render(analysis: MarkdownAnalysis(source: source), selection: NSRange(location: 0, length: 0), documentURL: nil, revealAll: false, onReplaceSource: { _, _ in }).text
        }
        let first = attachments(of: MarkdownTableAttachment.self, in: render("intro\n\n" + table))
        let second = attachments(of: MarkdownTableAttachment.self, in: render("intro more text\n\n" + table))
        #expect(first.count == 1)
        #expect(second.count == 1)
        #expect(first.first?.session === second.first?.session)
        #expect(second.first?.sourceRange.location == ("intro more text\n\n" as NSString).length)
    }

    private func legacyControls(_ text: NSAttributedString) -> [EditorBlockControl] {
        var controls: [EditorBlockControl] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            let preview: MarkdownBlockPreview?
            if let table = value as? MarkdownTableAttachment { preview = table.preview }
            else { preview = (value as? MarkdownBlockAttachment)?.preview }
            guard let preview, let attachment = value as? NSTextAttachment else { return }
            controls.append(EditorBlockControl(identity: ObjectIdentifier(attachment), location: range.location, preview: preview, table: value as? MarkdownTableAttachment))
        }
        return controls
    }

    private func scansCodeDecorations(_ text: NSAttributedString) -> Bool {
        var found = false
        let full = NSRange(location: 0, length: text.length)
        for key in [NSAttributedString.Key.tulisCodeBlock, .tulisInlineCode] {
            text.enumerateAttribute(key, in: full) { value, _, _ in if value != nil { found = true } }
        }
        return found
    }

    @Test("render result matches enumeration of the attributed string")
    func renderResultMatchesEnumeration() async throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try writePNG(to: dir.appendingPathComponent("pic.png"), shade: 0.5)
        let documentURL = dir.appendingPathComponent("doc.md")
        let markdown = """
        # Title with `code`

        - [ ] task one
        - [x] task two
          - nested **bold** and *italic*

        | A | B |
        | --- | --- |
        | 1 | 2 |

        ![pic](pic.png)

        ```swift
        let x = 1
        ```

        ---
        """
        let presentation = EditorPresentation()
        let analysis = MarkdownAnalysis(source: markdown)
        var latest = presentation.render(analysis: analysis, selection: NSRange(location: 0, length: 0), documentURL: documentURL, revealAll: false, onEditBlock: { _ in }, onReplaceSource: { _, _ in })
        for _ in 0..<200 {
            try await Task.sleep(for: .milliseconds(25))
            latest = presentation.render(analysis: analysis, selection: NSRange(location: 0, length: 0), documentURL: documentURL, revealAll: false, onEditBlock: { _ in }, onReplaceSource: { _, _ in })
            if latest.blockControls.count >= 3 && presentation.decodeCounts.count == 1 { break }
        }
        let expected = legacyControls(latest.text)
        #expect(expected.count >= 3)
        #expect(latest.blockControls.map(\.identity) == expected.map(\.identity))
        #expect(latest.blockControls.map(\.location) == expected.map(\.location))
        #expect(latest.blockControls.map { $0.table != nil } == expected.map { $0.table != nil })
        #expect(zip(latest.blockControls, expected).allSatisfy { $0.preview === $1.preview })
        #expect(latest.hasCodeDecorations == scansCodeDecorations(latest.text))
        #expect(latest.hasCodeDecorations)
    }

    @Test("a document without code reports no code decorations")
    func noCodeDecorations() {
        let presentation = EditorPresentation()
        let render = presentation.render(analysis: MarkdownAnalysis(source: "# Plain\n\n- [ ] a\n- b\n\n**bold**"), selection: NSRange(location: 0, length: 0), documentURL: nil, revealAll: false, onReplaceSource: { _, _ in })
        #expect(!render.hasCodeDecorations)
        #expect(!scansCodeDecorations(render.text))
        #expect(render.blockControls.count == legacyControls(render.text).count)
    }

    @Test("repeated renders across a selection change produce equal text")
    func repeatedRendersAreEqual() {
        let source = "- one\n  - two **bold *both***\n- three *it*\n\n`code`"
        let analysis = MarkdownAnalysis(source: source)
        let presentation = EditorPresentation()
        func render(_ location: Int) -> NSAttributedString {
            presentation.render(analysis: analysis, selection: NSRange(location: location, length: 0), documentURL: nil, revealAll: false, onReplaceSource: { _, _ in }).text
        }
        let first = render(0)
        _ = render(8)
        #expect(render(0).isEqual(to: first))
        #expect(EditorPresentation().render(analysis: analysis, selection: NSRange(location: 0, length: 0), documentURL: nil, revealAll: false, onReplaceSource: { _, _ in }).text.isEqual(to: first))
    }
}
