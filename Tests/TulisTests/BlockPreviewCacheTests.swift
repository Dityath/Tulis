import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite struct BlockPreviewCacheTests {
    private static let tableSource = "| a | b |\n| --- | --- |\n| 1 | 2 |"

    private static func draw(_ image: NSImage) throws {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 100, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: 100, height: 100))
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func sampleImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 40, height: 20))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 40, height: 20).fill()
        image.unlockFocus()
        return image
    }

    @Test func drawnFallbackImageDoesNotRetainPreviewOrAttachment() throws {
        let table = try #require(MarkdownTable(source: Self.tableSource))
        let contents: [(String, MarkdownBlockPreview.Content)] = [
            ("table", .table(table)),
            ("code", .code("let n = 1\n", language: "swift")),
            ("image", .image(nil, alt: "alt", status: "missing")),
        ]
        for (name, content) in contents {
            weak var weakPreview: MarkdownBlockPreview?
            weak var weakAttachment: MarkdownBlockAttachment?
            try autoreleasepool {
                let preview = MarkdownBlockPreview(content: content, onEdit: {})
                let attachment = MarkdownBlockAttachment(preview: preview, sourceRange: NSRange(location: 0, length: 1))
                weakPreview = preview
                weakAttachment = attachment
                try Self.draw(try #require(attachment.image))
                try Self.draw(preview.fallbackImage(width: 300))
            }
            #expect(weakPreview == nil, "\(name) preview leaked")
            #expect(weakAttachment == nil, "\(name) attachment leaked")
        }
    }

    @Test func tableAttachmentDoesNotLeakAfterDrawing() throws {
        let table = try #require(MarkdownTable(source: Self.tableSource))
        weak var weakAttachment: MarkdownTableAttachment?
        weak var weakPreview: MarkdownBlockPreview?
        try autoreleasepool {
            let attachment = MarkdownTableAttachment(
                session: MarkdownTableSession(table: table, sourceRange: NSRange(location: 0, length: 1), onReplaceSource: { _, _ in }))
            weakAttachment = attachment
            weakPreview = attachment.preview
            try Self.draw(try #require(attachment.image))
        }
        #expect(weakAttachment == nil)
        #expect(weakPreview == nil)
    }

    @Test func loadedImagePreviewDoesNotLeak() throws {
        weak var weakPreview: MarkdownBlockPreview?
        try autoreleasepool {
            let preview = MarkdownBlockPreview(content: .image(Self.sampleImage(), alt: "a", status: ""), onEdit: {})
            weakPreview = preview
            try Self.draw(preview.fallbackImage(width: 200))
        }
        #expect(weakPreview == nil)
    }

    @Test func fallbackImageIsCachedPerWidthAndCodeMeasuredOnce() throws {
        let preview = MarkdownBlockPreview(content: .code("let n = 1\n", language: "swift"), onEdit: {})
        let first = preview.fallbackImage(width: 300)
        try Self.draw(first)
        try Self.draw(first)
        #expect(preview.fallbackImage(width: 300) === first)
        let second = preview.fallbackImage(width: 400)
        #expect(second !== first)
        let measured = preview.codeMeasurementCount
        _ = preview.height(width: 400)
        #expect(preview.codeMeasurementCount == measured)
    }

    @Test func standaloneViewKeepsPreviewAlive() {
        weak var weakPreview: MarkdownBlockPreview?
        var view: NSView?
        defer { view = nil }
        autoreleasepool {
            let preview = MarkdownBlockPreview(content: .code("x", language: nil), onEdit: {})
            weakPreview = preview
            view = preview.makeView(width: 200)
        }
        #expect(weakPreview != nil)
        withExtendedLifetime(view) {}
    }
}
