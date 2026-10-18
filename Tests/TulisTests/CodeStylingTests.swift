import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

@MainActor
private final class CodeStylingBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct CodeStylingHarness {
    let box: CodeStylingBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow

    init(_ source: String) {
        _ = NSApplication.shared
        box = CodeStylingBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: nil)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        view.textContainerInset = NSSize(width: 20, height: 12)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        let content = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView = content
        view.frame = content.bounds
        view.autoresizingMask = [.width, .height]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: content.bounds.width, height: CGFloat.greatestFiniteMagnitude)
        content.addSubview(view)
        TestWindowRetainer.retain(window)
        coordinator.refresh(preserving: NSRange(location: 0, length: 0))
    }

    func range(_ value: String) -> NSRange { (view.string as NSString).range(of: value) }
}

@Suite("Code styling", .serialized)
@MainActor
struct CodeStylingTests {
    private let source = """
    Before paragraph.

    Inline `small code` stays here.

    ```swift
    let answer = 42

    print(answer)
    ```

    After paragraph.
    """

    @Test("code attributes follow hidden and visible fenced-block projections")
    func customAttributesAcrossProjections() throws {
        let h = CodeStylingHarness(source)
        let storage = try #require(h.view.textStorage)

        let inline = h.range("small code")
        #expect(inline.location != NSNotFound)
        #expect(storage.attribute(.tulisInlineCode, at: inline.location, effectiveRange: nil) as? Bool == true)
        #expect(storage.attribute(.tulisCodeBlock, at: inline.location, effectiveRange: nil) == nil)
        #expect(storage.attribute(.backgroundColor, at: inline.location, effectiveRange: nil) == nil)

        let codeText = h.range("let answer = 42")
        #expect(codeText.location != NSNotFound)
        #expect(storage.attribute(.tulisCodeBlock, at: codeText.location, effectiveRange: nil) as? Int != nil)
        #expect(storage.attribute(.tulisInlineCode, at: codeText.location, effectiveRange: nil) == nil)
        #expect(storage.attribute(.backgroundColor, at: codeText.location, effectiveRange: nil) == nil)
        #expect(!h.view.string.contains("```"), "inactive projection hides fenced markers")

        // The blank body paragraph is a real code-block line, not an unstyled gap.
        let blankBody = (h.view.string as NSString).range(of: "\n\n", options: [], range: NSRange(location: codeText.location, length: h.view.string.utf16.count - codeText.location))
        #expect(blankBody.location != NSNotFound)
        let blankLineStart = blankBody.location + 1
        #expect(storage.attribute(.tulisCodeBlock, at: blankLineStart, effectiveRange: nil) as? Int != nil)

        let plain = h.range("Before paragraph")
        #expect(storage.attribute(.tulisCodeBlock, at: plain.location, effectiveRange: nil) == nil)
        #expect(storage.attribute(.tulisInlineCode, at: plain.location, effectiveRange: nil) == nil)

        let sourceFence = (source as NSString).range(of: "```").location
        h.coordinator.refresh(preserving: NSRange(location: sourceFence + 1, length: 0))
        let activeStorage = try #require(h.view.textStorage)
        let visibleFence = h.range("```")
        #expect(visibleFence.location != NSNotFound, "active projection shows fenced markers")
        #expect(activeStorage.attribute(.tulisCodeBlock, at: visibleFence.location, effectiveRange: nil) as? Int != nil)
        #expect(activeStorage.attribute(.tulisCodeBlock, at: visibleFence.location + 2, effectiveRange: nil) as? Int != nil)
        let activeCode = h.range("let answer = 42")
        #expect(activeStorage.attribute(.tulisCodeBlock, at: activeCode.location, effectiveRange: nil) as? Int != nil)
        #expect(activeStorage.attribute(.backgroundColor, at: visibleFence.location, effectiveRange: nil) == nil)
        #expect(activeStorage.attribute(.backgroundColor, at: activeCode.location, effectiveRange: nil) == nil)
        let activePlain = h.range("Before paragraph")
        #expect(activeStorage.attribute(.tulisCodeBlock, at: activePlain.location, effectiveRange: nil) == nil)
    }

    @Test("fenced code paints its line background beyond the glyphs")
    func fencedCodeBackgroundIsPainted() throws {
        let h = CodeStylingHarness(source)
        let sourceCode = (source as NSString).range(of: "let answer = 42")
        #expect(sourceCode.location != NSNotFound)
        h.coordinator.refresh(preserving: NSRange(location: sourceCode.location + 1, length: 0))
        #expect(h.view.string.contains("```"), "source selection activates the visible-fence projection")
        let activeStorage = try #require(h.view.textStorage)
        let code = h.range("let answer = 42")
        #expect(code.location != NSNotFound)
        #expect(activeStorage.attribute(.tulisCodeBlock, at: code.location, effectiveRange: nil) as? Int != nil,
                "the displayed code location must carry its code-block identity")
        h.window.displayIfNeeded()
        h.view.layoutSubtreeIfNeeded()
        let manager = try #require(h.view.textLayoutManager, "Editor must remain on TextKit 2")
        let contentManager = try #require(manager.textContentManager)
        manager.ensureLayout(for: contentManager.documentRange)
        manager.textViewportLayoutController.layoutViewport()

        let fragmentLocation = try #require(contentManager.location(contentManager.documentRange.location, offsetBy: code.location))
        let fragment = try #require(manager.textLayoutFragment(for: fragmentLocation))
        #expect(fragment.state == .layoutAvailable)
        let line = try #require(fragment.textLineFragment(for: fragmentLocation, isUpstreamAffinity: false))
        let textElement = try #require(fragment.textElement)
        let elementRange = try #require(textElement.elementRange)
        let elementStart = contentManager.offset(from: contentManager.documentRange.location, to: elementRange.location)
        let elementEnd = contentManager.offset(from: contentManager.documentRange.location, to: elementRange.endLocation)
        #expect(elementStart >= 0 && elementEnd >= elementStart)
        let elementText = (h.view.string as NSString).substring(with: NSRange(location: elementStart, length: elementEnd - elementStart))
        let elementCode = (elementText as NSString).range(of: "let answer = 42")
        #expect(elementCode.location != NSNotFound, "layout element text must contain the target code")
        #expect(elementStart + elementCode.location == code.location,
                "element/document coordinates must resolve to the displayed code range")
        let lineRange = line.characterRange
        #expect(lineRange.location <= elementCode.location && NSMaxRange(lineRange) >= NSMaxRange(elementCode),
                "line.characterRange must cover the target code in the text element coordinate basis")
        let lineText = (elementText as NSString).substring(with: lineRange)
        #expect(lineText.contains("let answer = 42"), "the selected layout line must correspond to target code content")
        // NSTextLineFragment's character index is relative to its text element; translate the
        // global displayed/document coordinate through elementRange before querying its geometry.
        let localLineEnd = NSMaxRange(lineRange)
        let lineEndX = CGFloat(line.locationForCharacter(at: localLineEnd).x) + fragment.layoutFragmentFrame.minX + h.view.textContainerOrigin.x
        let textContainerRight = h.view.textContainerOrigin.x + (h.view.textContainer?.size.width ?? 0)
        #expect(lineEndX + 12 < textContainerRight, "code line must leave a deterministic sampling patch to its right")

        let lineRect = line.typographicBounds.offsetBy(dx: fragment.layoutFragmentFrame.minX + h.view.textContainerOrigin.x,
                                                       dy: fragment.layoutFragmentFrame.minY + h.view.textContainerOrigin.y)
        let codePatch = NSRect(x: lineEndX + 3, y: lineRect.midY - 3, width: 8, height: 6)
        let openingFence = h.range("```swift")
        #expect(openingFence.location != NSNotFound, "active projection must expose the opening fence")
        let openingLocation = try #require(contentManager.location(contentManager.documentRange.location, offsetBy: openingFence.location))
        let openingFragment = try #require(manager.textLayoutFragment(for: openingLocation))
        let openingBlockRect = NSRect(x: openingFragment.layoutFragmentFrame.minX + h.view.textContainerOrigin.x - 8,
                                      y: openingFragment.layoutFragmentFrame.minY + h.view.textContainerOrigin.y + openingFragment.renderingSurfaceBounds.minY,
                                      width: max(h.view.textContainer?.size.width ?? 0, openingFragment.renderingSurfaceBounds.width) + 16,
                                      height: openingFragment.renderingSurfaceBounds.height)
        let codeBlockRect = NSRect(x: fragment.layoutFragmentFrame.minX + h.view.textContainerOrigin.x - 8,
                                   y: fragment.layoutFragmentFrame.minY + h.view.textContainerOrigin.y + fragment.renderingSurfaceBounds.minY,
                                   width: max(h.view.textContainer?.size.width ?? 0, fragment.renderingSurfaceBounds.width) + 16,
                                   height: fragment.renderingSurfaceBounds.height)
        #expect(codeBlockRect.contains(codePatch), "right-of-glyphs sample must remain inside the code-block background rect")
        // The paragraph immediately following the block is outside its rounded rectangle.
        let after = h.range("After paragraph")
        let afterLocation = try #require(contentManager.location(contentManager.documentRange.location, offsetBy: after.location))
        let afterFragment = try #require(manager.textLayoutFragment(for: afterLocation))
        let afterLine = try #require(afterFragment.textLineFragment(for: afterLocation, isUpstreamAffinity: false))
        let outsideRect = afterLine.typographicBounds.offsetBy(dx: afterFragment.layoutFragmentFrame.minX + h.view.textContainerOrigin.x,
                                                               dy: afterFragment.layoutFragmentFrame.minY + h.view.textContainerOrigin.y)
        #expect(!codeBlockRect.intersects(outsideRect), "comparison paragraph line must be outside the code-block rect")
        let outsidePatch = NSRect(x: codePatch.minX, y: outsideRect.midY - 3, width: codePatch.width, height: codePatch.height)
        #expect(outsidePatch.minX == codePatch.minX, "comparison patch must use the same x coordinate")
        let roundedTopLeftPoint = NSPoint(x: openingBlockRect.minX + 0.5, y: openingBlockRect.minY + 0.5)
        #expect(openingBlockRect.contains(roundedTopLeftPoint), "rounded-corner sample must be within the opening-fence code-block bounds")
        let bitmap = try #require(h.view.bitmapImageRepForCachingDisplay(in: h.view.bounds))
        h.view.cacheDisplay(in: h.view.bounds, to: bitmap)
        let scaleX = CGFloat(bitmap.pixelsWide) / h.view.bounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / h.view.bounds.height
        let codeColor = try patchAverage(bitmap, rect: codePatch, scaleX: scaleX, scaleY: scaleY)
        let outsideColor = try patchAverage(bitmap, rect: outsidePatch, scaleX: scaleX, scaleY: scaleY)
        #expect(colorDistance(codeColor, outsideColor) > 0.025,
                "bitmap patch to the right of fenced code should differ from nearby editor background; code=\(codeColor), outside=\(outsideColor)")
        #expect(h.view.bounds.contains(roundedTopLeftPoint), "rounded-corner pixel must remain within the editor viewport")
        let cornerColor = try pixelColor(at: roundedTopLeftPoint, bitmap: bitmap, scaleX: scaleX, scaleY: scaleY)
        #expect(colorDistance(cornerColor, outsideColor) < 0.025,
                "fenced code top-left corner must retain editor background outside the rounded path; corner=\(cornerColor), outside=\(outsideColor)")
    }

    @Test("inline code paints padded pixels with a rounded corner")
    func inlineCodeBackgroundIsPainted() throws {
        let h = CodeStylingHarness(source)
        let inline = h.range("small code")
        #expect(inline.location != NSNotFound)
        let storage = try #require(h.view.textStorage)
        #expect(storage.attribute(.tulisInlineCode, at: inline.location, effectiveRange: nil) as? Bool == true)
        #expect(storage.attribute(.backgroundColor, at: inline.location, effectiveRange: nil) == nil)

        h.window.displayIfNeeded()
        h.view.layoutSubtreeIfNeeded()
        let manager = try #require(h.view.textLayoutManager, "Editor must remain on TextKit 2")
        let contentManager = try #require(manager.textContentManager)
        manager.ensureLayout(for: contentManager.documentRange)
        manager.textViewportLayoutController.layoutViewport()

        let globalInlineLocation = try #require(contentManager.location(contentManager.documentRange.location, offsetBy: inline.location))
        let fragment = try #require(manager.textLayoutFragment(for: globalInlineLocation))
        #expect(fragment is CodeLayoutFragment,
                "inline text must use CodeLayoutFragment; actual fragment type=\(String(describing: type(of: fragment)))")
        #expect(fragment.state == .layoutAvailable)
        let textElement = try #require(fragment.textElement)
        let elementRange = try #require(textElement.elementRange)
        let elementStart = contentManager.offset(from: contentManager.documentRange.location, to: elementRange.location)
        let elementEnd = contentManager.offset(from: contentManager.documentRange.location, to: elementRange.endLocation)
        #expect(elementStart >= 0 && elementEnd >= elementStart)
        let elementText = (h.view.string as NSString).substring(with: NSRange(location: elementStart, length: elementEnd - elementStart))
        let elementInline = NSRange(location: inline.location - elementStart, length: inline.length)
        #expect(elementInline.location >= 0 && NSMaxRange(elementInline) <= (elementText as NSString).length,
                "global display range must map into the selected text element")
        #expect((elementText as NSString).substring(with: elementInline) == "small code")
        let line = try #require(fragment.textLineFragment(for: globalInlineLocation, isUpstreamAffinity: false))
        #expect(line.characterRange.location <= elementInline.location && NSMaxRange(line.characterRange) >= NSMaxRange(elementInline),
                "line range must cover the inline-code run in element-relative coordinates")

        let lineOriginX = line.typographicBounds.minX + line.glyphOrigin.x
        let runLeft = lineOriginX + CGFloat(line.locationForCharacter(at: elementInline.location).x)
        let runRight = lineOriginX + CGFloat(line.locationForCharacter(at: NSMaxRange(elementInline)).x)
        let localInlineRect = NSRect(x: min(runLeft, runRight) - 3,
                                     y: line.typographicBounds.minY - 1,
                                width: abs(runRight - runLeft) + 6,
                                height: line.typographicBounds.height + 2)
        let fragmentOffset = fragment.layoutFragmentFrame.origin
        let containerOffset = h.view.textContainerOrigin
        let fragmentX = fragmentOffset.x + containerOffset.x
        let fragmentY = fragmentOffset.y + containerOffset.y
        let inlineRect = localInlineRect.offsetBy(dx: fragmentX, dy: fragmentY)
        let gapStart = lineOriginX + CGFloat(line.locationForCharacter(at: elementInline.location + 5).x) + fragmentX
        let gapEnd = lineOriginX + CGFloat(line.locationForCharacter(at: elementInline.location + 6).x) + fragmentX
        let lineMidY = line.typographicBounds.midY + fragmentY
        let gapPatch = NSRect(x: (gapStart + gapEnd) / 2 - 1,
                              y: lineMidY - 1, width: 2, height: 2)
        #expect(gapStart < gapEnd, "the space between inline words must have a measurable width")
        #expect(gapPatch.minX >= gapStart && gapPatch.maxX <= gapEnd,
                "the inline sample must remain within the uninked inter-word gap")
        #expect(inlineRect.contains(gapPatch), "inter-word sample must lie within the inline background")
        let cornerPoint = NSPoint(x: inlineRect.minX + 0.5, y: inlineRect.minY + 0.5)
        let gapOutside = NSRect(x: gapPatch.minX, y: inlineRect.maxY + 3,
                                width: gapPatch.width, height: gapPatch.height)
        #expect(gapOutside.minY >= inlineRect.maxY + 3,
                "comparison patch must be at least 3pt below the rounded inline box")
        #expect(gapOutside.maxY < h.view.bounds.maxY,
                "below-box comparison pixels must remain in the editor viewport")
        let bitmap = try #require(h.view.bitmapImageRepForCachingDisplay(in: h.view.bounds))
        h.view.cacheDisplay(in: h.view.bounds, to: bitmap)
        let scaleX = CGFloat(bitmap.pixelsWide) / h.view.bounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / h.view.bounds.height

        let gapColor = try patchAverage(bitmap, rect: gapPatch, scaleX: scaleX, scaleY: scaleY)
        let outsideColor = try patchAverage(bitmap, rect: gapOutside, scaleX: scaleX, scaleY: scaleY)
        #expect(colorDistance(gapColor, outsideColor) > 0.025,
                "inline background at the inter-word gap must differ from pixels below its rounded box; gap=\(gapColor), outside=\(outsideColor), distance=\(colorDistance(gapColor, outsideColor))")
        #expect(inlineRect.contains(cornerPoint), "rounded-corner sample must be within the inline box bounds")
        #expect(h.view.bounds.contains(cornerPoint), "rounded-corner pixel must remain within the editor viewport")
        let cornerColor = try pixelColor(at: cornerPoint, bitmap: bitmap, scaleX: scaleX, scaleY: scaleY)
        #expect(colorDistance(cornerColor, outsideColor) < 0.025,
                "inline top-left rounded corner must match surrounding editor background; corner=\(cornerColor), outside=\(outsideColor), distance=\(colorDistance(cornerColor, outsideColor))")
    }

    private func patchAverage(_ bitmap: NSBitmapImageRep, rect: NSRect, scaleX: CGFloat, scaleY: CGFloat) throws -> (CGFloat, CGFloat, CGFloat) {
        let x0 = max(0, Int(floor(rect.minX * scaleX)))
        let x1 = min(bitmap.pixelsWide, Int(ceil(rect.maxX * scaleX)))
        let y0 = max(0, Int(floor(rect.minY * scaleY)))
        let y1 = min(bitmap.pixelsHigh, Int(ceil(rect.maxY * scaleY)))
        #expect(x1 - x0 >= 4 && y1 - y0 >= 3, "sampling patches must contain multiple pixels")
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, count: CGFloat = 0
        for x in x0..<x1 {
            for viewY in y0..<y1 {
                // Cached bitmap samples use top-origin rows matching rendered view coordinates.
                let y = viewY
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                red += color.redComponent; green += color.greenComponent; blue += color.blueComponent; count += 1
            }
        }
        guard count > 0 else { throw TestFailure("empty bitmap sampling region") }
        return (red / count, green / count, blue / count)
    }

    private func pixelColor(at viewPoint: NSPoint, bitmap: NSBitmapImageRep, scaleX: CGFloat, scaleY: CGFloat) throws -> (CGFloat, CGFloat, CGFloat) {
        let x = Int(floor(viewPoint.x * scaleX))
        // Cached bitmap samples use top-origin rows matching rendered view coordinates.
        let y = Int(floor(viewPoint.y * scaleY))
        guard x >= 0, x < bitmap.pixelsWide, y >= 0, y < bitmap.pixelsHigh,
              let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
            throw TestFailure("pixel sample is outside the bitmap or has no deviceRGB color")
        }
        return (color.redComponent, color.greenComponent, color.blueComponent)
    }

    private func colorDistance(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2)
    }
}

private struct TestFailure: Error { let message: String; init(_ message: String) { self.message = message } }
