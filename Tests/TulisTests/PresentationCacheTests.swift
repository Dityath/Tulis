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
}
