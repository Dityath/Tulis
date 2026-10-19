import AppKit
import SwiftUI
import Testing
@testable import Tulis

@MainActor
private final class ScrollAnchorSourceBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct ScrollAnchorHarness {
    let box: ScrollAnchorSourceBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow
    let scroll: NSScrollView
    let stableContentWidth: CGFloat

    init(_ source: String, caretAtDocumentStart: Bool = false) {
        _ = NSApplication.shared
        box = ScrollAnchorSourceBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: nil)
        view.handler = coordinator
        view.delegate = coordinator
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        scroll = NSScrollView(frame: window.contentView!.bounds)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.scrollerStyle = .legacy
        scroll.autohidesScrollers = false
        scroll.autoresizingMask = [.width, .height]
        window.contentView?.addSubview(scroll)
        TestWindowRetainer.retain(view)
        // Resolve the legacy scroller's reserved width before sizing the document.
        scroll.layoutSubtreeIfNeeded()
        let contentWidth = scroll.contentSize.width
        view.textContainer?.widthTracksTextView = true
        scroll.documentView = view
        view.setFrameSize(NSSize(width: contentWidth, height: scroll.contentView.bounds.height))
        view.textContainer?.containerSize = NSSize(width: contentWidth, height: .greatestFiniteMagnitude)
        coordinator.attach(view, scrollView: scroll)
        let proseRange = (source as NSString).range(of: "anchor **prose**")
        let initialCaret = caretAtDocumentStart
            ? NSRange(location: 0, length: 0)
            : NSRange(location: proseRange.location + 1, length: 0)
        coordinator.refresh(preserving: initialCaret)
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        scroll.contentView.layoutSubtreeIfNeeded()
        stableContentWidth = contentWidth
    }

    func sourceRange(_ text: String) -> NSRange { (box.value as NSString).range(of: text) }
    func displayRange(_ text: String) -> NSRange { (view.string as NSString).range(of: text) }

    func layoutForVisibleContent(target: NSRange? = nil) {
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        scroll.contentView.layoutSubtreeIfNeeded()
        guard let manager = view.textLayoutManager else {
            Issue.record("TextKit 2 layout manager unavailable while laying out visible content")
            return
        }

        guard let target else {
            manager.textViewportLayoutController.layoutViewport()
            return
        }
        guard let contentManager = manager.textContentManager else {
            Issue.record("TextKit 2 content manager unavailable while laying out target \(target)")
            manager.textViewportLayoutController.layoutViewport()
            return
        }
        let documentStart = contentManager.documentRange.location
        let start = contentManager.location(documentStart, offsetBy: target.location)
        let endOffset = min((view.string as NSString).length, target.location + max(target.length, 1))
        let end = contentManager.location(documentStart, offsetBy: endOffset)
        if let start, let end, let textRange = NSTextRange(location: start, end: end) {
            manager.ensureLayout(for: textRange)
        } else {
            Issue.record("Unable to map target range into TextKit 2 document locations: \(target)")
        }
        manager.textViewportLayoutController.layoutViewport()
    }
}

@Suite("Scroll anchoring", .serialized)
@MainActor
struct ScrollAnchorTests {
    private struct LineMeasurement {
        let documentRect: NSRect
        let clipRect: NSRect
        let viewportCaretY: CGFloat
    }

    private struct AnchorTarget {
        let display: String
        let source: String
    }

    private let visibleTargets = [
        AnchorTarget(display: "anchor prose", source: "anchor **prose**"),
        AnchorTarget(display: "anchor heading", source: "anchor heading"),
        AnchorTarget(display: "anchorCode", source: "anchorCode"),
        AnchorTarget(display: "anchor list", source: "- anchor list item"),
    ]

    private var source: String {
        var parts = ["| Name | Value |", "| --- | --- |", "| table | above viewport |", "", "![diagram](missing.png)", "", "```swift", "let above = true", "```", ""]
        parts += (0..<55).map { "preceding paragraph \($0) with enough text to occupy a line and build a tall document." }
        parts += ["", "anchor **prose** with changing emphasis", "", "## anchor heading", "", "```swift", "let anchorCode = 42", "```", "", "- anchor list item", ""]
        parts += (0..<55).map { "following paragraph \($0) keeping the scroll range well beyond the viewport." }
        return parts.joined(separator: "\n")
    }

    @Test func caretProjectionChangesPreserveVisibleCaretLineAndClipOrigin() async throws {
        let h = ScrollAnchorHarness(source)
        #expect(h.view.textLayoutManager != nil, "editor must remain on TextKit 2")
        #expect(h.scroll.contentView.bounds.height == 480, "scroll viewport must remain 480pt high")
        // Render the initial projection (including the table above the viewport)
        // only after the window is ready, before moving to the middle of the document.
        h.layoutForVisibleContent()
        h.layoutForVisibleContent()
        let documentHeight = h.view.frame.height
        let desired = max(0, (documentHeight - h.scroll.contentView.bounds.height) * 0.62)
        h.scroll.contentView.scroll(to: NSPoint(x: 0, y: desired))
        h.scroll.reflectScrolledClipView(h.scroll.contentView)
        h.layoutForVisibleContent()

        for target in visibleTargets {
            #expect(h.sourceRange(target.source).location != NSNotFound, "Missing source target: \(target.source)")
            let displayRange = h.displayRange(target.display)
            let sourceSpellingRange = h.displayRange(target.source)
            #expect(
                displayRange.location != NSNotFound || sourceSpellingRange.location != NSNotFound,
                "Missing display target in either rendered or source spelling: \(target.display)"
            )
        }
        #expect(h.view.frame.width == h.stableContentWidth, "Initial document width changed from reserved width \(h.stableContentWidth)pt to \(h.view.frame.width)pt")
        let renderedAnchorRange = h.displayRange("anchor prose")
        let sourceSpellingAnchorRange = h.displayRange("anchor **prose**")
        let anchorRange = try #require(
            renderedAnchorRange.location != NSNotFound ? renderedAnchorRange :
                sourceSpellingAnchorRange.location != NSNotFound ? sourceSpellingAnchorRange : nil,
            "Anchor text missing from rendered projection"
        )
        h.window.displayIfNeeded()
        h.view.layoutSubtreeIfNeeded()
        h.scroll.contentView.layoutSubtreeIfNeeded()
        let manager = try #require(h.view.textLayoutManager, "TextKit 2 layout manager unavailable")
        if let contentManager = manager.textContentManager {
            let documentStart = contentManager.documentRange.location
            let endOffset = min((h.view.string as NSString).length, anchorRange.location + max(anchorRange.length, 1))
            if let start = contentManager.location(documentStart, offsetBy: anchorRange.location),
               let end = contentManager.location(documentStart, offsetBy: endOffset),
               let targetRange = NSTextRange(location: start, end: end) {
                manager.ensureLayout(for: targetRange)
            } else {
                Issue.record("Unable to map visible anchor range into TextKit 2 locations: \(anchorRange)")
            }
        } else {
            Issue.record("TextKit 2 content manager unavailable for visible anchor range")
        }
        manager.textViewportLayoutController.layoutViewport()
        let initialLine = try #require(lineRect(
            for: NSRange(location: anchorRange.location, length: 0),
            in: h.view,
            clip: h.scroll.contentView,
            performViewportLayout: false
        ), "Initial anchor geometry unavailable")

        // Establish a middle-of-document position, retaining enough viewport around all
        // target blocks for deterministic source-to-display line measurements.
        let viewport = h.scroll.contentView.bounds
        #expect(initialLine.intersects(viewport), "Scroll setup did not place anchor prose in viewport")

        for target in visibleTargets {
            let sourceRange = h.sourceRange(target.source)
            let renderedRange = h.displayRange(target.display)
            let oldDisplayRange = renderedRange.location == NSNotFound ? h.displayRange(target.source) : renderedRange
            guard sourceRange.location != NSNotFound, oldDisplayRange.location != NSNotFound else {
                Issue.record("Missing source/display mapping for display '\(target.display)' / source '\(target.source)'")
                continue
            }
            let targetCaret = NSRange(location: oldDisplayRange.location + 2, length: 0)
            // The caret is among the visible blocks, but explicitly reveal it before
            // establishing either baseline so any setup scroll is outside the measurement.
            var before = try #require(lineRect(for: targetCaret, in: h.view, clip: h.scroll.contentView))
            if !before.intersects(h.scroll.contentView.bounds) {
                h.view.scrollRangeToVisible(targetCaret)
                h.scroll.reflectScrolledClipView(h.scroll.contentView)
                h.layoutForVisibleContent(target: targetCaret)
                before = try #require(lineRect(for: targetCaret, in: h.view, clip: h.scroll.contentView))
            }
            let visibleBefore = before.intersects(h.scroll.contentView.bounds)
            let caretYBeforeSelection = viewportRelativeY(before, in: h.scroll.contentView)
            let originBeforeSelection = h.scroll.contentView.bounds.origin

            let delegate = h.view.delegate
            h.view.delegate = nil
            h.view.setSelectedRange(targetCaret)
            h.view.delegate = delegate

            // Selection can itself scroll the native view. Lay out the existing
            // projection, then establish the refresh-only baseline immediately before
            // refreshing; do not include that selection movement in the assertion.
            h.layoutForVisibleContent()
            let beforeMeasurement = try #require(lineMeasurement(for: targetCaret, in: h.view, clip: h.scroll.contentView))
            let caretYBeforeRefresh = beforeMeasurement.viewportCaretY
            let originBeforeRefresh = h.scroll.contentView.bounds.origin
            h.coordinator.refresh()
            h.view.layoutSubtreeIfNeeded()
            h.scroll.contentView.layoutSubtreeIfNeeded()
            #expect(
                h.view.frame.width == h.stableContentWidth,
                "Document width changed during \(target.display) refresh: expected \(h.stableContentWidth)pt, got \(h.view.frame.width)pt"
            )
            let projectionAfterRefresh = h.view.string

            // Selection reveals the target's Markdown syntax in the refreshed
            // projection, so locate the caret against its source spelling.
            let newDisplay = h.displayRange(target.source)
            #expect(newDisplay.location != NSNotFound, "target absent after refresh: \(target.display)")
            let refreshedCaret = NSRange(location: newDisplay.location + 2, length: 0)
            h.layoutForVisibleContent(target: refreshedCaret)
            if target.display == "anchorCode" {
                #expect(
                    projectionAfterRefresh.contains("```swift\nlet anchorCode = 42\n```"),
                    "When the anchorCode caret is in its code block, refresh should reveal the code fences"
                )
            }

            await Task.yield()
            h.window.displayIfNeeded()
            h.view.layoutSubtreeIfNeeded()
            h.scroll.contentView.layoutSubtreeIfNeeded()
            manager.textViewportLayoutController.layoutViewport()
            #expect(
                h.view.frame.width == h.stableContentWidth,
                "Document width changed after settling \(target.display): expected \(h.stableContentWidth)pt, got \(h.view.frame.width)pt"
            )
            let afterMeasurement = try #require(lineMeasurement(
                for: refreshedCaret,
                in: h.view,
                clip: h.scroll.contentView,
                performViewportLayout: false
            ))
            let originAfterSettle = h.scroll.contentView.bounds.origin
            let after = afterMeasurement.clipRect
            let visibleAfter = after.intersects(h.scroll.contentView.bounds)
            let caretYAfterRefresh = viewportRelativeY(after, in: h.scroll.contentView)

            #expect(visibleBefore, "Target caret line was not visible before refresh for \(target.display)")
            #expect(visibleAfter, "Target caret line was not visible after refresh for \(target.display)")
            let selectionCaretDelta = caretYBeforeRefresh - caretYBeforeSelection
            let selectionOriginDelta = h.scroll.contentView.bounds.origin.y - originBeforeSelection.y
            let refreshCaretDelta = caretYAfterRefresh - caretYBeforeRefresh
            let refreshOriginDelta = originAfterSettle.y - originBeforeRefresh.y
            let documentLineDelta = afterMeasurement.documentRect.midY - beforeMeasurement.documentRect.midY
            print("[ScrollAnchor] \(target.display): document-line delta=\(documentLineDelta)pt, clip-origin delta=\(refreshOriginDelta)pt, viewport-caret delta=\(refreshCaretDelta)pt")
            #expect(
                abs(refreshCaretDelta) <= 1,
                "refresh moved viewport-relative caret by \(refreshCaretDelta)pt for \(target.display); document-line delta=\(documentLineDelta)pt, clip-origin delta=\(refreshOriginDelta)pt; pre-refresh selection movement was \(selectionCaretDelta)pt (clip origin \(selectionOriginDelta)pt)"
            )
            #expect(
                abs(documentLineDelta - refreshOriginDelta) <= 1,
                "refresh reflow/scroll compensation mismatch for \(target.display): document-line delta=\(documentLineDelta)pt, clip-origin delta=\(refreshOriginDelta)pt, viewport-caret delta=\(refreshCaretDelta)pt"
            )
            #expect(h.view.textLayoutManager != nil, "projection refresh switched away from TextKit 2")
        }
    }

    @Test func tableHeightTransitionPreservesVisibleCaretWithOriginCompensation() async throws {
        let h = ScrollAnchorHarness(source, caretAtDocumentStart: true)
        let tableSource = "| Name | Value |\n| --- | --- |\n| table | above viewport |"
        let tableSourceRange = (source as NSString).range(of: tableSource)
        #expect(tableSourceRange.location != NSNotFound, "Table source fixture missing")
        #expect(h.view.string.contains(tableSource), "Table should remain raw Markdown while caret starts at document beginning")
        h.layoutForVisibleContent()
        h.layoutForVisibleContent()
        let target = h.displayRange("anchor prose")
        #expect(target.location != NSNotFound, "Visible prose target missing before table transition")
        guard target.location != NSNotFound else { return }
        let caret = NSRange(location: target.location + 2, length: 0)
        h.view.scrollRangeToVisible(caret)
        h.scroll.reflectScrolledClipView(h.scroll.contentView)
        h.layoutForVisibleContent(target: caret)
        let before = try #require(lineMeasurement(for: caret, in: h.view, clip: h.scroll.contentView))
        #expect(before.clipRect.intersects(h.scroll.contentView.bounds), "Prose caret must be visible before refresh")

        let delegate = h.view.delegate
        h.view.delegate = nil
        h.view.setSelectedRange(caret)
        h.view.delegate = delegate
        h.layoutForVisibleContent()
        let baselineCaret = try #require(lineMeasurement(for: caret, in: h.view, clip: h.scroll.contentView))
        let baselineClipOriginY = h.scroll.contentView.bounds.origin.y
        let sourceProjectionLength = (h.view.string as NSString).length
        let tableSourceLength = tableSourceRange.length
        h.coordinator.refresh()
        h.view.layoutSubtreeIfNeeded()
        h.scroll.contentView.layoutSubtreeIfNeeded()

        let refreshed = h.displayRange("anchor **prose**")
        #expect(refreshed.location != NSNotFound, "Prose source spelling missing after refresh")
        guard refreshed.location != NSNotFound else { return }
        let after = try #require(lineMeasurement(
            for: NSRange(location: refreshed.location + 4, length: 0),
            in: h.view,
            clip: h.scroll.contentView
        ))
        #expect(after.clipRect.intersects(h.scroll.contentView.bounds), "Prose caret must remain visible after refresh")
        #expect(
            h.view.frame.width == h.stableContentWidth,
            "Document width changed during table transition: expected \(h.stableContentWidth)pt, got \(h.view.frame.width)pt"
        )

        let viewportDelta = after.viewportCaretY - baselineCaret.viewportCaretY
        let documentLineDelta = after.documentRect.midY - baselineCaret.documentRect.midY
        let clipOriginDelta = h.scroll.contentView.bounds.origin.y - baselineClipOriginY
        let displayProjectionLength = (h.view.string as NSString).length
        let compression = sourceProjectionLength - displayProjectionLength
        var tableDisplayLength: Int?
        if let storage = h.view.textStorage {
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
                if value is MarkdownTableAttachment {
                    tableDisplayLength = range.length
                    stop.pointee = true
                }
            }
        }
        let renderedTableLength = try #require(tableDisplayLength, "Rendered table attachment missing after source-to-display transition")
        #expect(
            renderedTableLength < tableSourceLength,
            "Table source-to-display attachment should compress its range: source=\(tableSourceLength) UTF-16 units, attachment=\(renderedTableLength)"
        )
        print("[ScrollAnchor] table-height transition: document-line delta=\(documentLineDelta)pt, clip-origin delta=\(clipOriginDelta)pt, viewport-caret delta=\(viewportDelta)pt, table source/display lengths=\(tableSourceLength)/\(renderedTableLength) UTF-16 units, total projection compression=\(compression)")
        #expect(
            compression > 0,
            "Table source-to-display projection should compress: table source has \(tableSourceLength) UTF-16 units, projection length changed \(compression) (source \(sourceProjectionLength), display \(displayProjectionLength))"
        )
        #expect(abs(viewportDelta) <= 1, "table transition moved viewport-relative caret by \(viewportDelta)pt; document-line delta=\(documentLineDelta)pt, clip-origin delta=\(clipOriginDelta)pt")
        #expect(
            abs(documentLineDelta - clipOriginDelta) <= 1,
            "table transition reflow/scroll compensation mismatch: document-line delta=\(documentLineDelta)pt, clip-origin delta=\(clipOriginDelta)pt, viewport-caret delta=\(viewportDelta)pt; table projection compression=\(compression) UTF-16 units"
        )
    }

    @Test func typingRefreshPreservesVisibleProseCaretAndScrollAnchor() throws {
        let h = ScrollAnchorHarness(source)
        #expect(h.view.textLayoutManager != nil, "editor must remain on TextKit 2")
        #expect(h.scroll.contentView.bounds.height == 480, "scroll viewport must remain 480pt high")

        // Render once before scrolling so the table above the viewport is already
        // represented by its attachment when the edit-driven refresh occurs.
        h.layoutForVisibleContent()
        h.layoutForVisibleContent()
        var hasProjectedTable = false
        h.view.textStorage?.enumerateAttribute(.attachment, in: NSRange(location: 0, length: h.view.textStorage?.length ?? 0)) { value, _, stop in
            if value is MarkdownTableAttachment {
                hasProjectedTable = true
                stop.pointee = true
            }
        }
        #expect(hasProjectedTable, "Table above the viewport must already be projected before typing")

        let documentHeight = h.view.frame.height
        let desired = max(0, (documentHeight - h.scroll.contentView.bounds.height) * 0.62)
        h.scroll.contentView.scroll(to: NSPoint(x: 0, y: desired))
        h.scroll.reflectScrolledClipView(h.scroll.contentView)

        // The caret starts inside the anchor paragraph, so it is the active block and
        // keeps its Markdown spelling in the projection; accept either spelling.
        let renderedProse = h.displayRange("anchor prose")
        let sourceSpellingProse = h.displayRange("anchor **prose**")
        let prose = try #require(
            renderedProse.location != NSNotFound ? renderedProse :
                sourceSpellingProse.location != NSNotFound ? sourceSpellingProse : nil,
            "Visible prose paragraph missing from initial projection"
        )
        let selectionBefore = h.view.selectedRange()
        #expect(
            NSLocationInRange(selectionBefore.location, prose),
            "Initial selection must be in the visible anchor prose paragraph; selection=\(selectionBefore), prose=\(prose)"
        )
        h.layoutForVisibleContent(target: selectionBefore)
        let before = try #require(lineMeasurement(
            for: selectionBefore,
            in: h.view,
            clip: h.scroll.contentView,
            performViewportLayout: false
        ), "Initial typing caret geometry unavailable")
        let originBefore = h.scroll.contentView.bounds.origin.y
        #expect(before.clipRect.intersects(h.scroll.contentView.bounds), "Initial typing caret line must be visible after scrolling to the middle")

        let sourceBefore = h.box.value
        let sourceProse = (sourceBefore as NSString).range(of: "anchor **prose**")
        #expect(sourceProse.location != NSNotFound, "Canonical source prose paragraph missing")
        let expectedSource = (sourceBefore as NSString).replacingCharacters(
            in: NSRange(location: sourceProse.location + 1, length: 0),
            with: "!"
        )

        // Exercise EditorTextView's real source-edit path and its automatic
        // Coordinator refresh; do not refresh the projection directly here.
        h.view.insertText("!", replacementRange: selectionBefore)
        #expect(h.box.value == expectedSource, "Typing must add exactly one character to canonical source Markdown")
        #expect(!h.box.value.contains("\u{FFFC}"), "Canonical source Markdown must not contain attachment placeholders")
        #expect(h.view.textLayoutManager != nil, "Typing refresh switched away from TextKit 2")

        let selectionAfter = h.view.selectedRange()
        // Force TextKit 2 viewport layout once after the edit, then measure the
        // edited caret without another viewport-layout pass.
        h.layoutForVisibleContent(target: selectionAfter)
        let after = try #require(lineMeasurement(
            for: selectionAfter,
            in: h.view,
            clip: h.scroll.contentView,
            performViewportLayout: false
        ), "Post-edit typing caret geometry unavailable")
        let originAfter = h.scroll.contentView.bounds.origin.y
        let documentLineDelta = after.documentRect.midY - before.documentRect.midY
        let originDelta = originAfter - originBefore
        let caretYDelta = after.viewportCaretY - before.viewportCaretY
        print("[ScrollAnchor] typing prose: source insertion=\(sourceProse.location + 1), selection \(selectionBefore) -> \(selectionAfter), caret-y delta=\(caretYDelta)pt, document-line delta=\(documentLineDelta)pt, clip-origin delta=\(originDelta)pt")

        #expect(after.clipRect.intersects(h.scroll.contentView.bounds), "Post-edit caret line must remain visible")
        #expect(
            abs(caretYDelta) <= 1,
            "Typing refresh moved viewport-relative caret by \(caretYDelta)pt; document-line delta=\(documentLineDelta)pt, clip-origin delta=\(originDelta)pt"
        )
        #expect(
            abs(documentLineDelta - originDelta) <= 1,
            "Typing refresh reflow/scroll compensation mismatch: document-line delta=\(documentLineDelta)pt, clip-origin delta=\(originDelta)pt, viewport-caret delta=\(caretYDelta)pt"
        )
    }

    @Test func selectionChangeDelegatePreservesVisibleHeadingAnchor() throws {
        let h = ScrollAnchorHarness(source)
        #expect(h.view.textLayoutManager != nil, "editor must remain on TextKit 2")
        h.layoutForVisibleContent()
        h.layoutForVisibleContent()

        let heading = "anchor heading"
        let initialHeading = h.displayRange(heading)
        #expect(initialHeading.location != NSNotFound, "Visible heading target missing from initial projection")
        let headingCaret = try #require(
            initialHeading.location != NSNotFound ? NSRange(location: initialHeading.location + 2, length: 0) : nil,
            "Unable to derive an interior heading caret"
        )
        var before = try #require(lineMeasurement(
            for: headingCaret,
            in: h.view,
            clip: h.scroll.contentView
        ), "Initial heading caret geometry unavailable")
        if !before.clipRect.intersects(h.scroll.contentView.bounds) {
            h.view.scrollRangeToVisible(headingCaret)
            h.scroll.reflectScrolledClipView(h.scroll.contentView)
            h.layoutForVisibleContent(target: headingCaret)
            before = try #require(lineMeasurement(
                for: headingCaret,
                in: h.view,
                clip: h.scroll.contentView
            ), "Heading caret geometry unavailable after making it visible")
        }
        #expect(before.clipRect.intersects(h.scroll.contentView.bounds), "Heading caret must be visible before selection movement")
        let sourceBefore = h.box.value
        let initialViewportY = before.viewportCaretY

        // Keep the real delegate path enabled: setSelectedRange must reach
        // textViewDidChangeSelection and its projection refresh without a manual refresh.
        h.view.delegate = h.coordinator
        h.view.setSelectedRange(headingCaret)

        let sourceHeading = h.sourceRange("## anchor heading")
        #expect(sourceHeading.location != NSNotFound, "Source heading target missing")
        let revealedHeadingRange = h.displayRange("## anchor heading")
        #expect(revealedHeadingRange.location != NSNotFound, "Selection change did not reveal heading Markdown markers")
        let refreshedCaret = try #require(
            revealedHeadingRange.location != NSNotFound
                ? NSRange(location: revealedHeadingRange.location + 5, length: 0)
                : nil,
            "Unable to derive heading caret after Markdown markers were revealed"
        )
        let afterDelegate = try #require(lineMeasurement(
            for: refreshedCaret,
            in: h.view,
            clip: h.scroll.contentView,
            performViewportLayout: false
        ), "Heading caret geometry unavailable immediately after delegate refresh")
        let delegateViewportY = afterDelegate.viewportCaretY

        // Force the target and viewport layout once after the selection callback.
        h.layoutForVisibleContent(target: refreshedCaret)
        let afterLayout = try #require(lineMeasurement(
            for: refreshedCaret,
            in: h.view,
            clip: h.scroll.contentView,
            performViewportLayout: false
        ), "Heading caret geometry unavailable after target/viewport layout")
        #expect(afterLayout.clipRect.intersects(h.scroll.contentView.bounds), "Heading caret must remain visible after selection refresh")
        #expect(h.view.textLayoutManager != nil, "Selection refresh switched away from TextKit 2")
        #expect(h.box.value == sourceBefore, "Selection refresh mutated source Markdown")

        let expectedSourceSelection = NSRange(location: sourceHeading.location + 5, length: 0)
        #expect(
            h.view.selectedRange() == refreshedCaret,
            "Display selection should follow the revealed heading source spelling, corresponding to source position \(expectedSourceSelection)"
        )
        #expect(
            refreshedCaret.location - revealedHeadingRange.location == expectedSourceSelection.location - sourceHeading.location,
            "Selected display offset should map to the same interior offset in the source heading"
        )

        let nativeSelectionDelta = delegateViewportY - initialViewportY
        let postSelectionLayoutDelta = afterLayout.viewportCaretY - delegateViewportY
        print("[ScrollAnchor] delegate heading selection: selection/delegate viewport delta=\(nativeSelectionDelta)pt, subsequent layout delta=\(postSelectionLayoutDelta)pt")
        if abs(nativeSelectionDelta) <= 1 {
            #expect(
                abs(afterLayout.viewportCaretY - initialViewportY) <= 1,
                "Selection delegate refresh shifted the previously visible heading anchor by \(afterLayout.viewportCaretY - initialViewportY)pt"
            )
        } else {
            #expect(
                abs(postSelectionLayoutDelta) <= 1,
                "Target/viewport layout added \(postSelectionLayoutDelta)pt shift after selection itself moved the heading anchor by \(nativeSelectionDelta)pt"
            )
        }
    }

    private func viewportRelativeY(_ rect: NSRect, in clip: NSClipView) -> CGFloat {
        clip.isFlipped ? rect.midY - clip.bounds.minY : clip.bounds.maxY - rect.midY
    }

    private func lineRect(for range: NSRange, in view: NSTextView, clip: NSClipView, reportUnavailable: Bool = true, performViewportLayout: Bool = true) -> NSRect? {
        lineMeasurement(for: range, in: view, clip: clip, reportUnavailable: reportUnavailable, performViewportLayout: performViewportLayout)?.clipRect
    }

    private func lineMeasurement(for range: NSRange, in view: NSTextView, clip: NSClipView, reportUnavailable: Bool = true, performViewportLayout: Bool = true) -> LineMeasurement? {
        guard let window = view.window else { return nil }
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        clip.layoutSubtreeIfNeeded()
        guard let manager = view.textLayoutManager,
              let contentManager = manager.textContentManager else {
            if reportUnavailable { Issue.record("TextKit 2 manager/content manager unavailable for target range \(range)") }
            return nil
        }
        let documentStart = contentManager.documentRange.location
        guard let location = contentManager.location(documentStart, offsetBy: range.location),
              let target = NSTextRange(location: location, end: location) else {
            if reportUnavailable { Issue.record("Unable to map target range \(range) to a TextKit 2 location") }
            return nil
        }
        manager.ensureLayout(for: target)
        if performViewportLayout {
            manager.textViewportLayoutController.layoutViewport()
        }
        guard let fragment = manager.textLayoutFragment(for: location), fragment.state == .layoutAvailable else {
            if reportUnavailable {
                let fragment = manager.textLayoutFragment(for: location)
                Issue.record("TextKit 2 fragment unavailable for target range \(range); fragment.state=\(String(describing: fragment?.state)), layoutFragmentFrame=\(String(describing: fragment?.layoutFragmentFrame))")
            }
            return nil
        }
        guard let line = fragment.textLineFragment(for: location, isUpstreamAffinity: false) else {
            if reportUnavailable {
                Issue.record("TextKit 2 line fragment unavailable for target range \(range); fragment.state=\(fragment.state), layoutFragmentFrame=\(fragment.layoutFragmentFrame), lineFragments=\(fragment.textLineFragments)")
            }
            return nil
        }
        let bounds = line.typographicBounds
        // Keep the pre-conversion TextKit geometry as the document-space measurement.
        // This is derived directly from the layout fragment, line typographic bounds,
        // and the text-container origin, without involving the clip view.
        let documentRect = bounds.offsetBy(
            dx: fragment.layoutFragmentFrame.minX + view.textContainerOrigin.x,
            dy: fragment.layoutFragmentFrame.minY + view.textContainerOrigin.y
        )
        let viewRect = documentRect
        let clipRect = view.convert(viewRect, to: clip)
        guard !clipRect.isNull, !clipRect.isEmpty else { return nil }
        return LineMeasurement(
            documentRect: documentRect,
            clipRect: clipRect,
            viewportCaretY: viewportRelativeY(clipRect, in: clip)
        )
    }

}
