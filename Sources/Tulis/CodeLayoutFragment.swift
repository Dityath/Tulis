import AppKit

extension NSAttributedString.Key {
    static let tulisCodeBlock = NSAttributedString.Key("Tulis.codeBlock")
    static let tulisInlineCode = NSAttributedString.Key("Tulis.inlineCode")
}

/// Draws code backgrounds behind TextKit 2's normal glyph rendering.
final class CodeLayoutFragment: NSTextLayoutFragment {
    private let codeBlockID: Int?
    private let roundsTop: Bool
    private let roundsBottom: Bool
    private let inlineRanges: [NSRange]
    private let textContainerWidth: CGFloat
    private let horizontalPadding = EditorTheme.codeBlockHorizontalPadding
    private let inlinePadding: CGFloat = 3

    init(textElement: NSTextElement, range: NSTextRange?, codeBlockID: Int?, roundsTop: Bool, roundsBottom: Bool, inlineRanges: [NSRange], textContainerWidth: CGFloat) {
        self.codeBlockID = codeBlockID
        self.roundsTop = roundsTop
        self.roundsBottom = roundsBottom
        self.inlineRanges = inlineRanges
        self.textContainerWidth = textContainerWidth
        super.init(textElement: textElement, range: range)
    }

    required init?(coder: NSCoder) { nil }

    override var renderingSurfaceBounds: CGRect {
        let bounds = super.renderingSurfaceBounds
        guard state == .layoutAvailable else { return bounds }

        var expanded = bounds
        if codeBlockID != nil {
            expanded = expanded.union(codeBlockRect(for: bounds))
        }
        for rect in inlineRects() {
            expanded = expanded.union(rect)
        }
        return expanded
    }

    private func codeBlockRect(for surface: CGRect) -> CGRect {
        CGRect(
            x: -horizontalPadding,
            y: surface.minY,
            width: max(textContainerWidth, surface.width) + 2 * horizontalPadding,
            height: surface.height
        )
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard state == .layoutAvailable else {
            super.draw(at: point, in: context)
            return
        }

        let surface = super.renderingSurfaceBounds
        context.saveGState()
        context.setFillColor(EditorTheme.codeBackgroundColor.cgColor)
        if codeBlockID != nil {
            let rect = codeBlockRect(for: surface).offsetBy(dx: point.x, dy: point.y)
            let radius = EditorTheme.codeCornerRadius
            let tl = roundsTop ? radius : 0
            let tr = roundsTop ? radius : 0
            let bl = roundsBottom ? radius : 0
            let br = roundsBottom ? radius : 0
            let path = NSBezierPath()
            path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
            path.line(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
            if tr > 0 { path.appendArc(withCenter: CGPoint(x: rect.maxX - tr, y: rect.minY + tr), radius: tr, startAngle: 270, endAngle: 0, clockwise: false) }
            path.line(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
            if br > 0 { path.appendArc(withCenter: CGPoint(x: rect.maxX - br, y: rect.maxY - br), radius: br, startAngle: 0, endAngle: 90, clockwise: false) }
            path.line(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
            if bl > 0 { path.appendArc(withCenter: CGPoint(x: rect.minX + bl, y: rect.maxY - bl), radius: bl, startAngle: 90, endAngle: 180, clockwise: false) }
            path.line(to: CGPoint(x: rect.minX, y: rect.minY + tl))
            if tl > 0 { path.appendArc(withCenter: CGPoint(x: rect.minX + tl, y: rect.minY + tl), radius: tl, startAngle: 180, endAngle: 270, clockwise: false) }
            path.close()
            context.addPath(path.cgPath)
            context.fillPath()
        }
        let inlineRects = inlineRects()
        for bounds in inlineRects {
            let path = CGPath(
                roundedRect: bounds.offsetBy(dx: point.x, dy: point.y),
                cornerWidth: 4,
                cornerHeight: 4,
                transform: nil
            )
            context.addPath(path)
            context.fillPath()
        }
        context.restoreGState()
        super.draw(at: point, in: context)
    }

    private func inlineRects() -> [CGRect] {
        var rects: [CGRect] = []
        var firstCandidate = 0
        for line in textLineFragments {
            let lineRange = line.characterRange
            let lineEnd = NSMaxRange(lineRange)
            while firstCandidate < inlineRanges.count,
                  NSMaxRange(inlineRanges[firstCandidate]) <= lineRange.location {
                firstCandidate += 1
            }

            var candidate = firstCandidate
            while candidate < inlineRanges.count,
                  inlineRanges[candidate].location < lineEnd {
                let inlineRange = inlineRanges[candidate]
                let overlap = NSIntersectionRange(lineRange, inlineRange)
                if overlap.length > 0 {
                    let left = line.typographicBounds.minX + line.glyphOrigin.x
                        + CGFloat(line.locationForCharacter(at: overlap.location).x)
                    let right = line.typographicBounds.minX + line.glyphOrigin.x
                        + CGFloat(line.locationForCharacter(at: NSMaxRange(overlap)).x)
                    let typographic = line.typographicBounds
                    rects.append(CGRect(
                        x: min(left, right) - inlinePadding,
                        y: typographic.minY - 1,
                        width: abs(right - left) + 2 * inlinePadding,
                        height: typographic.height + 2
                    ))
                }
                candidate += 1
            }
        }
        return rects
    }
}

@preconcurrency
final class CodeLayoutFragmentDelegate: NSObject, NSTextLayoutManagerDelegate {
    func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
        guard let elementRange = textElement.elementRange,
              let manager = textLayoutManager.textContentManager,
              let storage = manager as? NSTextContentStorage,
              let fullText = storage.attributedString else {
            return NSTextLayoutFragment(textElement: textElement, range: nil)
        }
        let start = manager.offset(from: storage.documentRange.location, to: elementRange.location)
        let end = manager.offset(from: storage.documentRange.location, to: elementRange.endLocation)
        guard start >= 0, end <= fullText.length, end >= start else { return NSTextLayoutFragment(textElement: textElement, range: nil) }
        let elementRangeInStorage = NSRange(location: start, length: end - start)
        guard elementRangeInStorage.length > 0 else { return NSTextLayoutFragment(textElement: textElement, range: nil) }

        let blockID = fullText.attribute(.tulisCodeBlock, at: start, effectiveRange: nil) as? Int
        var inlineRanges: [NSRange] = []
        fullText.enumerateAttribute(.tulisInlineCode, in: elementRangeInStorage) { value, range, _ in
            if value as? Bool == true {
                inlineRanges.append(NSRange(location: range.location - start, length: range.length))
            }
        }
        guard blockID != nil || !inlineRanges.isEmpty else { return NSTextLayoutFragment(textElement: textElement, range: nil) }

        let containerWidth = textLayoutManager.textContainer?.size.width ?? 0
        var first = false
        var last = false
        if let blockID {
            let before = start > 0 ? fullText.attribute(.tulisCodeBlock, at: start - 1, effectiveRange: nil) as? Int : nil
            let after = end < fullText.length ? fullText.attribute(.tulisCodeBlock, at: end, effectiveRange: nil) as? Int : nil
            first = before != blockID
            last = after != blockID
        }

        return CodeLayoutFragment(
            textElement: textElement,
            range: nil,
            codeBlockID: blockID,
            roundsTop: first,
            roundsBottom: last,
            inlineRanges: inlineRanges,
            textContainerWidth: containerWidth
        )
    }
}
