import AppKit
import SwiftUI
import Testing
@testable import Tulis

@MainActor
private final class SnapshotSource {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@Suite("Table attachment snapshots", .serialized)
@MainActor
struct PresentationInteractionTests {
    @Test func writeNarrowAndLongTableSnapshots() throws {
        _ = NSApplication.shared
        let directory = URL(fileURLWithPath: "/private/tmp/tulis-p1-qa", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let (narrow, _) = try snapshot(width: 384, rowCount: 18)
        let (long, longBottom) = try snapshot(width: 720, rowCount: 24)
        try narrow.write(to: directory.appendingPathComponent("table-narrow.png"))
        try long.write(to: directory.appendingPathComponent("table-long.png"))
        try longBottom.write(to: directory.appendingPathComponent("table-long-bottom.png"))
    }

    private func snapshot(width: CGFloat, rowCount: Int) throws -> (Data, Data) {
        let rows = (1...rowCount).map { "| row \($0) | value \($0) |" }.joined(separator: "\n")
        let source = "| Name | Value |\n| --- | --- |\n\(rows)\n\noutside"
        let box = SnapshotSource(source)
        let view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        let coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: nil)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
        let content = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView = content
        view.frame = NSRect(x: 0, y: 0, width: width, height: 680)
        content.addSubview(view)
        TestWindowRetainer.retain(window)
        coordinator.refresh(preserving: NSRange(location: (source as NSString).length, length: 0))
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        #expect(view.string.contains("\u{FFFC}"))
        let storage = try #require((view.textLayoutManager?.textContentManager as? NSTextContentStorage)?.attributedString)
        let attachment = try #require(storage.attribute(.attachment, at: 0, effectiveRange: nil) as? MarkdownTableAttachment)
        let location = try #require(view.textLayoutManager?.textContentManager?.documentRange.location)
        let provider = try #require(attachment.viewProvider(for: view, location: location, textContainer: view.textContainer))
        provider.loadView()
        let snapshotView = try #require(provider.view)
        snapshotView.frame = NSRect(x: 0, y: 0, width: width, height: min(420, CGFloat(rowCount + 1) * 34 + 48))
        window.contentView?.addSubview(snapshotView)
        snapshotView.layoutSubtreeIfNeeded()
        snapshotView.displayIfNeeded()
        let scroll = try #require(descendants(of: snapshotView).compactMap { $0 as? NSScrollView }.first)
        let grid = try #require(scroll.documentView as? NSGridView)
        #expect(grid.numberOfRows == rowCount + 1)
        #expect(scroll.hasVerticalScroller == (rowCount > 8))
        #expect(descendants(of: grid).filter { $0 is NSTextField }.count == rowCount * 2 + 2)
        #expect(descendants(of: grid).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "value \(rowCount)" })
        let top = try bitmap(of: snapshotView)
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: 0))
        scroll.reflectScrolledClipView(clip)
        #expect(clip.bounds.origin.y == 0)
        let bottom = try bitmap(of: snapshotView)
        return (top, bottom)
    }

    private func descendants(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private func bitmap(of view: NSView) throws -> Data {
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        return try #require(image.representation(using: .png, properties: [:]))
    }
}
