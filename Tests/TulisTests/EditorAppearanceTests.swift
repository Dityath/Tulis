import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

@MainActor
private final class AppearanceSourceBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct AppearanceHarness {
    let box: AppearanceSourceBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow
    let scroll: NSScrollView

    init(source: String, width: CGFloat = 960, height: CGFloat = 720, appearance: NSAppearance.Name = .aqua) {
        _ = NSApplication.shared
        box = AppearanceSourceBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.drawsBackground = true
        view.backgroundColor = EditorTheme.canvasColor
        view.textContainerInset = EditorTheme.canvasInsets(viewportWidth: 0)
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: nil)
        view.handler = coordinator
        view.delegate = coordinator

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        let content = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView = content
        scroll = NSScrollView(frame: content.bounds)
        // Without a trackpad, macOS uses scroll bars that take space from the viewport.
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.autoresizingMask = [.width, .height]
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = EditorTheme.canvasColor
        content.addSubview(scroll)
        TestWindowRetainer.retain(view)

        scroll.layoutSubtreeIfNeeded()
        let contentWidth = scroll.contentSize.width
        view.textContainer?.widthTracksTextView = true
        scroll.documentView = view
        view.setFrameSize(NSSize(width: contentWidth, height: scroll.contentView.bounds.height))
        view.textContainer?.containerSize = NSSize(width: contentWidth, height: .greatestFiniteMagnitude)
        coordinator.attach(view, scrollView: scroll)
        coordinator.refresh(preserving: NSRange(location: 0, length: 0))
        layout()
    }

    func layout() {
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        scroll.contentView.layoutSubtreeIfNeeded()
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
    }

    func resize(width: CGFloat, height: CGFloat) {
        window.setContentSize(NSSize(width: width, height: height))
        layout()
    }

    func bitmap() throws -> Data {
        layout()
        let content = try #require(window.contentView)
        let image = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: image)
        return try #require(image.representation(using: .png, properties: [:]))
    }
}

@Suite("Editor appearance", .serialized)
@MainActor
struct EditorAppearanceTests {
    private let source = """
    # A quieter place to write

    A comfortable editor keeps **ideas** at the center, with room to think and `inline code`.

    ## Writing notes

    - A readable line length
    - [x] Native interactions that stay out of the way

    > Good tools recede so the words can lead.

    ```swift
    let focus = "content"
    print(focus)
    ```

    ---

    | Name | Notes |
    | --- | --- |
    | Ada | Clear and calm |
    """

    @Test("canvas insets cap wide content and preserve compact margins")
    func canvasInsets() {
        let wide = EditorTheme.canvasInsets(viewportWidth: 1200)
        #expect(wide.width == 240)
        #expect(1200 - 2 * wide.width == EditorTheme.maxContentWidth)
        #expect(wide.height == EditorTheme.verticalInset)

        let compact = EditorTheme.canvasInsets(viewportWidth: 480)
        #expect(compact.width == EditorTheme.minimumHorizontalInset)
        #expect(EditorTheme.canvasInsets(viewportWidth: 0).width == EditorTheme.minimumHorizontalInset)
    }

    @Test("quote and syntax colors adapt with window appearance")
    func adaptiveColors() throws {
        let light = try #require(NSAppearance(named: .aqua))
        var lightQuote: NSColor?
        var lightMarker: NSColor?
        light.performAsCurrentDrawingAppearance {
            lightQuote = EditorTheme.quoteTextColor.usingColorSpace(.deviceRGB)
            lightMarker = EditorTheme.syntaxMarkerColor.usingColorSpace(.deviceRGB)
        }
        let dark = try #require(NSAppearance(named: .darkAqua))
        var darkQuote: NSColor?
        var darkMarker: NSColor?
        dark.performAsCurrentDrawingAppearance {
            darkQuote = EditorTheme.quoteTextColor.usingColorSpace(.deviceRGB)
            darkMarker = EditorTheme.syntaxMarkerColor.usingColorSpace(.deviceRGB)
        }

        let resolvedLightQuote = try #require(lightQuote)
        let resolvedLightMarker = try #require(lightMarker)
        let resolvedDarkQuote = try #require(darkQuote)
        let resolvedDarkMarker = try #require(darkMarker)
        #expect(resolvedLightQuote.redComponent < 0.2)
        #expect(resolvedLightMarker.redComponent < 0.2)
        #expect(resolvedDarkQuote.redComponent > 0.8)
        #expect(resolvedDarkMarker.redComponent > 0.8)
    }

    @Test("renderer uses the shared typography theme")
    func sharedTypography() throws {
        let harness = AppearanceHarness(source: source)
        let storage = try #require(harness.view.textStorage)
        let display = harness.view.string as NSString

        let heading = display.range(of: "A quieter place to write")
        let headingFont = try #require(storage.attribute(.font, at: heading.location, effectiveRange: nil) as? NSFont)
        let headingParagraph = try #require(storage.attribute(.paragraphStyle, at: heading.location, effectiveRange: nil) as? NSParagraphStyle)
        #expect(headingFont == EditorTheme.headingFont(level: 1))
        #expect(headingParagraph.paragraphSpacingBefore == 14)
        #expect(headingParagraph.paragraphSpacing == 8)

        let body = display.range(of: "A comfortable editor")
        let bodyFont = try #require(storage.attribute(.font, at: body.location, effectiveRange: nil) as? NSFont)
        let bodyParagraph = try #require(storage.attribute(.paragraphStyle, at: body.location, effectiveRange: nil) as? NSParagraphStyle)
        #expect(bodyFont == EditorTheme.bodyFont)
        #expect(bodyParagraph.lineSpacing == 5)
        #expect(bodyParagraph.paragraphSpacing == 10)

        var code: MarkdownBlockAttachment?
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let block = value as? MarkdownBlockAttachment, case .code = block.preview.content { code = block }
        }
        let preview = try #require(code?.preview.codeText)
        #expect(preview.attribute(.font, at: 0, effectiveRange: nil) as? NSFont == EditorTheme.codeFont)
        #expect(preview.string.contains("let focus"))
    }

    @Test("document titlebar shares canvas while preserving native controls")
    func seamlessDocumentTitlebar() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Draft.md"
        EditorTheme.configure(window: window)

        #expect(window.titlebarAppearsTransparent)
        #expect(window.titlebarSeparatorStyle == .none)
        #expect(window.backgroundColor == EditorTheme.canvasColor)
        #expect(window.title == "Draft.md")
        #expect(window.titleVisibility == .hidden)
        #expect(window.standardWindowButton(.closeButton) != nil)
        #expect(window.styleMask.contains(.fullSizeContentView))
    }

    @Test("fullscreen notifications restore the seamless document titlebar")
    func fullscreenTitlebarRestoration() {
        let box = AppearanceSourceBox("")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        let content = NSHostingView(rootView: DocumentEditorView(text: box.binding))
        window.contentView = content
        content.layoutSubtreeIfNeeded()
        #expect(window.styleMask.contains(.fullSizeContentView))
        #expect(window.titlebarAppearsTransparent)

        window.styleMask.remove(.fullSizeContentView)
        window.titlebarAppearsTransparent = false
        window.titlebarSeparatorStyle = .automatic
        window.titleVisibility = .visible
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)

        #expect(window.styleMask.contains(.fullSizeContentView))
        #expect(window.titlebarAppearsTransparent)
        #expect(window.titlebarSeparatorStyle == .none)
        #expect(window.titleVisibility == .hidden)
    }

    @Test("reactivation restores the hidden seamless titlebar")
    func activationTitlebarRestoration() async {
        let box = AppearanceSourceBox("")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Draft.md"
        let content = NSHostingView(rootView: DocumentEditorView(text: box.binding))
        window.contentView = content
        content.layoutSubtreeIfNeeded()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification, NSApplication.didBecomeActiveNotification] {
            window.styleMask.remove(.fullSizeContentView)
            window.titleVisibility = .visible
            window.titlebarAppearsTransparent = false
            NotificationCenter.default.post(name: name, object: name == NSApplication.didBecomeActiveNotification ? NSApp : window)
            #expect(window.titleVisibility == .hidden)
            #expect(window.titlebarAppearsTransparent)
            // Simulate a later AppKit/SwiftUI presentation update in the same activation.
            window.titleVisibility = .visible
            for _ in 0..<3 { await Task.yield() }
            #expect(window.titleVisibility == .hidden)
            #expect(window.styleMask.contains(.fullSizeContentView))
            #expect(window.title == "Draft.md")
            #expect(window.standardWindowButton(.closeButton) != nil)
        }
    }

    @Test("viewport resize updates insets without changing source or selection")
    func viewportResize() async throws {
        let harness = AppearanceHarness(source: source, width: 1000)
        harness.coordinator.refresh(preserving: NSRange(location: 5, length: 0))
        let selection = harness.view.selectedRange()
        #expect(harness.view.textContainerInset.width == 140)

        harness.resize(width: 600, height: 700)
        for _ in 0..<3 { await Task.yield() }

        let expected = EditorTheme.canvasInsets(viewportWidth: harness.scroll.contentView.bounds.width)
        #expect(harness.view.textContainerInset == expected)
        #expect(harness.view.selectedRange() == selection)
        #expect(harness.box.value == source)

        harness.resize(width: 1710, height: 1000)
        for _ in 0..<3 { await Task.yield() }

        let viewport = harness.scroll.contentView.bounds
        let fullscreenInsets = EditorTheme.canvasInsets(viewportWidth: viewport.width)
        let containerWidth = try #require(harness.view.textContainer?.size.width)
        let contentCenter = harness.view.frame.minX + harness.view.textContainerOrigin.x + containerWidth / 2
        #expect(harness.view.textContainerInset == fullscreenInsets)
        #expect(containerWidth == EditorTheme.maxContentWidth)
        #expect(abs(contentCenter - viewport.midX) <= 1)
        #expect(harness.view.frame.width == viewport.width)
        #expect(harness.view.selectedRange() == selection)
        #expect(harness.box.value == source)
    }

    @Test("thematic break fits a narrow proposed container")
    func responsiveThematicBreak() throws {
        let harness = AppearanceHarness(source: "Before\n\n---\n\nAfter", width: 560)
        let storage = try #require(harness.view.textStorage)
        var found: NSTextAttachment?
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, stop in
            if let attachment = value as? NSTextAttachment {
                found = attachment
                stop.pointee = true
            }
        }
        let attachment = try #require(found)
        let location = try #require(harness.view.textLayoutManager?.textContentManager?.documentRange.location)
        let bounds = attachment.attachmentBounds(
            for: [:],
            location: location,
            textContainer: nil,
            proposedLineFragment: CGRect(x: 0, y: 0, width: 400, height: 20),
            position: .zero
        )
        #expect(bounds.width == 400)
        #expect(bounds.height == 1)
    }

    @Test("light and dark canvases render at wide and compact sizes")
    func appearanceSnapshots() throws {
        let appearances: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]
        let sizes: [(String, CGFloat, CGFloat)] = [("wide", 960, 720), ("compact", 560, 700)]
        for (appearanceName, appearance) in appearances {
            for (sizeName, width, height) in sizes {
                let harness = AppearanceHarness(source: source, width: width, height: height, appearance: appearance)
                let expected = EditorTheme.canvasInsets(viewportWidth: harness.scroll.contentView.bounds.width)
                #expect(harness.view.textContainerInset == expected)
                let data = try harness.bitmap()
                #expect(data.count > 10_000)
                try writeCaptureIfRequested(data, name: "\(appearanceName)-\(sizeName).png")
            }
        }
    }

    @Test("block previews and Markdown editing render in both appearances")
    func blockModeSnapshots() throws {
        let source = """
        ### 2.1 Infrastruktur

        | Item | Lokasi |
        | --- | --- |
        | Container `nats:2-alpine` | `compose.yml:8`, `infra/docker-compose.yml` |
        | Env **NATS_URL** | `compose.yml` pada lima service |
        | Library `github.com/nats-io/nats.go` | `go.mod` di gateway, master, dan transaction |
        | Propagasi trace via header | `transaction/internal/logger/context.go` |

        ```go
        func connect() error {
            return client.Connect("nats://localhost:4222")
        }
        ```

        ![Diagram infrastruktur](missing.png)

        Catatan setelah elemen.
        """
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for width: CGFloat in [560, 960] {
                let h = AppearanceHarness(source: source, width: width, height: 1000, appearance: appearance)
                func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons) }
                h.view.needsLayout = true
                h.layout()
                let controls = buttons(h.view).filter { !$0.isHiddenOrHasHiddenAncestor }
                #expect(controls.filter { $0.title == "Edit" }.count == 3)
                #expect(controls.filter { $0.title == "Copy" }.count == 1)
                try writeCaptureIfRequested(h.bitmap(), name: "blocks-\(name)-\(Int(width)).png")
                let range = try #require(TulisCore.MarkdownAnalysis(source: source).tables.first?.range)
                h.coordinator.beginBlockEditing(range)
                h.layout()
                let done = try #require(h.view.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Done" })
                #expect(!done.isHidden)
                #expect(done.frame.width > 0)
                try writeCaptureIfRequested(h.bitmap(), name: "editing-\(name)-\(Int(width)).png")
                done.performClick(nil)
                #expect(h.coordinator.editingBlockRange == nil)
                #expect(h.box.value == source)
            }
        }
    }

    @Test("direct cell editing and hover icons retain the simple table layout")
    func directCellSnapshots() throws {
        let source = """
        ### Infrastruktur

        | Item | Lokasi |
        | --- | --- |
        | Container `nats:2-alpine` | `compose.yml:8`, `infra/docker-compose.yml` |
        | Env **NATS_URL** | `compose.yml` pada lima service |
        | Library `github.com/nats-io/nats.go` | `go.mod` di gateway, master, dan transaction |

        Note after the table.
        """
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for width: CGFloat in [560, 960] {
                let h = AppearanceHarness(source: source, width: width, height: 800, appearance: appearance)
                h.view.needsLayout = true
                h.layout()
                let toolbar = try #require(h.view.subviews.compactMap { $0 as? EditorBlockToolbar }.first)
                toolbar.setHovered(false)
                toolbar.setSelected(false)
                try writeCaptureIfRequested(h.bitmap(), name: "cells-idle-\(name)-\(Int(width)).png")
                toolbar.setHovered(true)
                try writeCaptureIfRequested(h.bitmap(), name: "cells-hover-\(name)-\(Int(width)).png")
                let range = try #require(MarkdownAnalysis(source: source).tables.first?.range)
                h.view.beginTableCellEditing(sourceLocation: range.location, row: 2, column: 1)
                let cell = try #require(h.view.activeTableCell)
                cell.textView.setSelectedRange(NSRange(location: 13, length: 0))
                h.layout()
                try writeCaptureIfRequested(h.bitmap(), name: "cells-active-\(name)-\(Int(width)).png")
                let original = cell.scroll.frame
                h.resize(width: width + 100, height: 800)
                #expect(h.view.activeTableCell === cell)
                #expect(cell.scroll.frame != original)
                #expect(h.window.firstResponder === cell.textView)
                h.view.finishTableCellEditing()
                #expect(h.box.value == source)
            }
        }
    }

    private func writeCaptureIfRequested(_ data: Data, name: String) throws {
        guard ProcessInfo.processInfo.environment["TULIS_CAPTURE_UI"] == "1" else { return }
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let directory = projectRoot.appendingPathComponent("build/ui-review", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name))
    }
}
