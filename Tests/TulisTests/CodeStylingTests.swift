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
        TestWindowRetainer.retain(view)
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

    @Test("code preview keeps syntax colors and only Edit reveals fences")
    func customAttributesAcrossProjections() throws {
        let h = CodeStylingHarness(source)
        let storage = try #require(h.view.textStorage)
        let inline = h.range("small code")
        #expect(storage.attribute(.tulisInlineCode, at: inline.location, effectiveRange: nil) as? Bool == true)
        var block: MarkdownBlockAttachment?
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let value = value as? MarkdownBlockAttachment { block = value }
        }
        let attachment = try #require(block)
        let code = try #require(attachment.preview.codeText)
        #expect(code.string == "let answer = 42\n\nprint(answer)\n")
        #expect(code.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemPurple)
        h.coordinator.refresh(preserving: NSRange(location: attachment.sourceRange.location + 2, length: 0))
        #expect(!h.view.string.contains("```"))
        attachment.preview.onEdit()
        #expect(h.view.string.contains("```swift"))
        #expect(h.view.string.contains("let answer = 42"))
        h.coordinator.finishBlockEditing()
        #expect(!h.view.string.contains("```"))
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
        // Always two pixels per point, because the samples are too small on a display that is not Retina.
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(h.view.bounds.width * 2), pixelsHigh: Int(h.view.bounds.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = h.view.bounds.size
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
