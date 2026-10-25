import AppKit

/// A stable source position and its distance from the visible viewport's top edge.
/// Character geometry is always queried through TextKit 2 layout fragments.
@MainActor
struct ScrollAnchor {
    private let sourceLocation: Int
    private let distanceFromViewportTop: CGFloat

    private init(sourceLocation: Int, distanceFromViewportTop: CGFloat) {
        self.sourceLocation = sourceLocation
        self.distanceFromViewportTop = distanceFromViewportTop
    }

    static func capture(
        view: NSTextView,
        scrollView: NSScrollView?,
        caretRange: NSRange,
        sourceLocationForDisplay: (Int) -> Int?
    ) -> ScrollAnchor? {
        guard let scrollView, let window = view.window,
              scrollView.contentView.window === window else { return nil }
        let clipView = scrollView.contentView

        let viewport = clipView.bounds
        let caretRect = documentRect(for: caretRange, in: view, clipView: clipView)
        let chosen: (rect: NSRect, location: Int)?
        if let caretRect, caretRect.intersects(viewport), let source = sourceLocationForDisplay(caretRange.location) {
            chosen = (caretRect, source)
        } else {
            // Probe just inside the top of the viewport to find the first visible text fragment.
            let topY = clipView.isFlipped ? viewport.minY : viewport.maxY
            let pointInClip = NSPoint(x: viewport.midX, y: topY + (clipView.isFlipped ? 1 : -1))
            let pointInText = view.convert(pointInClip, from: clipView)
            let displayLocation = view.characterIndexForInsertion(at: pointInText)
            let range = NSRange(location: displayLocation, length: 0)
            if let rect = documentRect(for: range, in: view, clipView: clipView),
               rect.intersects(viewport), let source = sourceLocationForDisplay(displayLocation) {
                chosen = (rect, source)
            } else {
                chosen = nil
            }
        }
        guard let chosen else {
            return nil
        }
        let distance = clipView.isFlipped
            ? chosen.rect.midY - viewport.minY
            : viewport.maxY - chosen.rect.midY
        guard distance.isFinite else { return nil }
        return ScrollAnchor(sourceLocation: chosen.location, distanceFromViewportTop: distance)
    }

    func restore(
        view: NSTextView,
        scrollView: NSScrollView?,
        displayLocationForSource: (Int) -> Int?
    ) {
        guard let scrollView, let window = view.window,
              scrollView.contentView.window === window,
              let displayLocation = displayLocationForSource(sourceLocation) else { return }
        let clipView = scrollView.contentView
        let caretRange = NSRange(location: displayLocation, length: 0)
        // TextKit may revise estimated fragment origins when scrolling exposes a
        // collapsed block. Settle the local viewport and compensate against the
        // same source anchor, without forcing layout of the entire document.
        for _ in 0..<3 {
            _ = Self.documentRect(for: caretRange, in: view, clipView: clipView)
            view.textLayoutManager?.textViewportLayoutController.layoutViewport()
            guard let rect = Self.documentRect(for: caretRange, in: view, clipView: clipView),
                  !rect.isNull, rect.height > 0 else { return }
            let currentOrigin = clipView.bounds.origin
            var proposedOrigin = currentOrigin
            proposedOrigin.y = clipView.isFlipped
                ? rect.midY - distanceFromViewportTop
                : rect.midY + distanceFromViewportTop - clipView.bounds.height
            let minimumY = view.bounds.minY
            let maximumY = max(minimumY, view.bounds.maxY - clipView.bounds.height)
            proposedOrigin.y = min(max(proposedOrigin.y, minimumY), maximumY)
            if abs(proposedOrigin.y - currentOrigin.y) <= 0.01 { return }
            clipView.scroll(to: proposedOrigin)
            scrollView.reflectScrolledClipView(clipView)
        }
    }

    private static func documentRect(for range: NSRange, in view: NSTextView,
                                     clipView: NSClipView) -> NSRect? {
        guard range.location >= 0, range.location <= view.string.utf16.count else { return nil }
        guard let layoutManager = view.textLayoutManager,
              let contentManager = layoutManager.textContentManager,
              let location = contentManager.location(contentManager.documentRange.location,
                                                     offsetBy: range.location) else { return nil }

        guard let targetRange = NSTextRange(location: location, end: location) else { return nil }
        var fragment = layoutManager.textLayoutFragment(for: location)
        if fragment?.state != NSTextLayoutFragment.State.layoutAvailable {
            layoutManager.ensureLayout(for: targetRange)
            fragment = layoutManager.textLayoutFragment(for: location)
        }
        guard let fragment, fragment.state == NSTextLayoutFragment.State.layoutAvailable,
              let line = fragment.textLineFragment(for: location, isUpstreamAffinity: false)
                ?? fragment.textLineFragment(for: location, isUpstreamAffinity: true) else {
            return nil
        }

        // The line's typographic bounds are fragment-relative; the fragment frame is
        // in the text container's coordinate space. Translate to text-view space,
        // then convert directly to the clip view's coordinate space.
        let lineInContainer = line.typographicBounds.offsetBy(dx: fragment.layoutFragmentFrame.minX,
                                                               dy: fragment.layoutFragmentFrame.minY)
        let lineInView = lineInContainer.offsetBy(dx: view.textContainerOrigin.x,
                                                  dy: view.textContainerOrigin.y)
        let result = view.convert(lineInView, to: clipView)
        guard !result.isNull, !result.isEmpty,
              result.origin.x.isFinite, result.origin.y.isFinite,
              result.width.isFinite, result.height.isFinite else { return nil }
        return result
    }
}
