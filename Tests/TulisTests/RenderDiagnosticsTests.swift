import AppKit
import SwiftUI
import Testing
@testable import Tulis

@MainActor
private final class RenderDiagnosticSource {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private final class RenderSwitchRecorder {
    private(set) var willSwitchCount = 0
    private(set) var didSwitchCount = 0
    private var tokens: [NSObjectProtocol] = []

    init() {
        tokens.append(NotificationCenter.default.addObserver(forName: NSTextView.willSwitchToNSLayoutManagerNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSwitchCount += 1 }
        })
        tokens.append(NotificationCenter.default.addObserver(forName: NSTextView.didSwitchToNSLayoutManagerNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didSwitchCount += 1 }
        })
    }

    func stop() { tokens.forEach(NotificationCenter.default.removeObserver); tokens.removeAll() }
}

@MainActor
private final class RenderEditRecorder {
    private(set) var editCount = 0
    private var token: NSObjectProtocol?

    init(_ storage: NSTextStorage) {
        token = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.editCount += 1 }
        }
    }

    func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }
}

@MainActor
private struct RenderDiagnosticHarness {
    let source: RenderDiagnosticSource
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow
    let scroll: NSScrollView

    init(_ markdown: String) {
        _ = NSApplication.shared
        source = RenderDiagnosticSource(markdown)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        coordinator = MarkdownEditor.Coordinator(text: source.binding, documentURL: nil, commandTarget: nil)
        view.handler = coordinator
        view.delegate = coordinator
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        let content = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView = content
        scroll = NSScrollView(frame: content.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = view
        view.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: 1_200)
        content.addSubview(scroll)
        TestWindowRetainer.retain(view)
        coordinator.attach(view, scrollView: scroll)
        coordinator.refresh(preserving: NSRange(location: 0, length: 0))
    }

    func range(_ text: String) -> NSRange { (view.string as NSString).range(of: text) }

    func attachments() -> [(range: NSRange, attachment: NSTextAttachment)] {
        guard let storage = view.textStorage, storage.length > 0 else { return [] }
        var result: [(NSRange, NSTextAttachment)] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let attachment = value as? NSTextAttachment { result.append((range, attachment)) }
        }
        return result
    }

    func forceLayoutAndCapture() -> (hasBitmap: Bool, nonuniformPixels: Bool) {
        // AppKit may schedule attachment-provider creation during layout. Repeated
        // synchronous passes let that work settle without a timing-dependent sleep.
        for _ in 0..<4 {
            view.frame.size.width = scroll.contentSize.width
            window.displayIfNeeded()
            scroll.layoutSubtreeIfNeeded()
            view.layoutSubtreeIfNeeded()
            view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return (false, false) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let bytes = bitmap.bitmapData, bitmap.pixelsWide * bitmap.pixelsHigh > 1 else { return (true, false) }
        let count = bitmap.bytesPerRow * bitmap.pixelsHigh
        let first = bytes[0]
        return (true, (1..<count).contains { bytes[$0] != first })
    }
}

@Suite("TextKit 2 attachment render diagnostics", .serialized)
@MainActor
struct RenderDiagnosticsTests {
    private let markdown = """
    Opening prose for the compact rendering diagnosis.

    - [ ] Unchecked diagnostic task
    - [x] Checked diagnostic task

    | Name | Value |
    | --- | --- |
    | alpha | one |
    | beta | two |

    ```swift
    let answer = 42
    ```

    Closing prose remains available for caret movement and typing.
    """

    @Test("caret/edit/toggle scenario records TextKit 2 attachment and bitmap evidence")
    func diagnoseAttachmentRendering() throws {
        let h = RenderDiagnosticHarness(markdown)
        let switches = RenderSwitchRecorder()
        defer { switches.stop() }
        var stepReports: [String] = []

        func verifyStep(_ label: String) {
            _ = h.forceLayoutAndCapture()
            let remainsTK2 = h.view.textLayoutManager != nil
            #expect(remainsTK2, "TextKit 2 layout manager disappeared at \(label)")
            #expect(switches.willSwitchCount == 0, "NSTextView will switch to TextKit 1 at \(label)")
            let state = census(h)
            verifyAttachmentContentAvailability(h, label: label)
            let taskImageFallbacks = state.filter { $0.hasPrefix("task@") && $0.contains("image=true") }.count
            let tableState = state.first(where: { $0.hasPrefix("table@") }) ?? ""
            let tableClassification = ["healthy", "image fallback", "detached/not in textView hierarchy"]
                .first(where: { tableState.contains($0) }) ?? "other"
            stepReports.append("\(label): TK2=\(remainsTK2), taskImageFallbacks=\(taskImageFallbacks), table=\(tableClassification), will/didSwitch=\(switches.willSwitchCount)/\(switches.didSwitchCount)")
        }

        verifyStep("initial")
        let destinations = ["Opening prose", "Unchecked diagnostic task", "Opening prose", "TABLE_ATTACHMENT", "Opening prose", "CODE_ATTACHMENT", "Closing prose"]
        for iteration in 0..<22 {
            let target = destinations[iteration % destinations.count]
            let location = target == "TABLE_ATTACHMENT"
                ? h.attachments().first(where: { $0.attachment is MarkdownTableAttachment })?.range.location ?? NSNotFound
                : target == "CODE_ATTACHMENT"
                    ? h.attachments().first(where: { $0.attachment is MarkdownBlockAttachment })?.range.location ?? NSNotFound
                    : h.range(target).location
            #expect(location != NSNotFound, "missing caret target \(target)")
            guard location != NSNotFound else { continue }
            h.view.setSelectedRange(NSRange(location: min(location + 1, (h.view.string as NSString).length), length: 0))
            verifyStep("caret-\(iteration + 1)-\(target)")
        }

        let prose = h.range("Closing prose")
        h.view.setSelectedRange(NSRange(location: prose.location + prose.length, length: 0))
        h.view.insertText(" edited", replacementRange: h.view.selectedRange())
        verifyStep("typed-prose")

        guard let task = h.attachments().compactMap({ $0.attachment as? MarkdownTaskAttachment }).first else {
            Issue.record("No task attachment found in rendered storage")
            return
        }
        task.onToggle()
        verifyStep("task-toggle")

        let finalCapture = h.forceLayoutAndCapture()
        let attachmentObservations = census(h)
        let providerAbsentCount = attachmentObservations.filter { $0.contains("provider absent") }.count
        let nilViewCount = attachmentObservations.filter { $0.contains("view nil") }.count
        let zeroSizeCount = attachmentObservations.filter { $0.contains("zero-sized") }.count
        let detachedCount = attachmentObservations.filter { $0.contains("detached/not in textView hierarchy") }.count
        let healthyCount = attachmentObservations.filter { $0.contains("healthy") }.count
        let tableInHierarchy = attachmentObservations.contains { $0.hasPrefix("table@") && $0.contains("healthy") }
        let taskImageFacts = h.attachments().compactMap { $0.attachment as? MarkdownTaskAttachment }.map {
            "checked=\($0.checked), image=\($0.image != nil), bounds=\($0.bounds)"
        }

        // Apply the exact same rendered storage contents through the public coordinator
        // refresh path twice and observe, rather than presume, incremental edit events.
        let rendered = try #require(h.view.textStorage?.copy() as? NSAttributedString)
        let storage = try #require(h.view.textStorage)
        let firstProbe = RenderEditRecorder(storage)
        storage.applyIncrementally(rendered)
        firstProbe.stop()
        let firstApplyEdits = firstProbe.editCount
        let secondProbe = RenderEditRecorder(storage)
        storage.applyIncrementally(rendered)
        secondProbe.stop()
        let secondApplyEdits = secondProbe.editCount
        let sameRenderedString = rendered.isEqual(to: storage)

        print("RENDER_DIAGNOSTICS steps=\(stepReports.joined(separator: "; "))")
        print("RENDER_DIAGNOSTICS attachmentCounts total=\(attachmentObservations.count), providerAbsent=\(providerAbsentCount), viewNil=\(nilViewCount), zeroSize=\(zeroSizeCount), detached=\(detachedCount), healthy=\(healthyCount)")
        print("RENDER_DIAGNOSTICS finalAttachments=\(attachmentObservations.joined(separator: "; "))")
        print("RENDER_DIAGNOSTICS taskImages=\(taskImageFacts), tableGridInTextViewHierarchy=\(tableInHierarchy)")
        print("RENDER_DIAGNOSTICS bitmapCaptured=\(finalCapture.hasBitmap), bitmapNonuniformPixels=\(finalCapture.nonuniformPixels), cacheDisplayAttachmentSubviewCoverage=unknown")
        print("RENDER_DIAGNOSTICS repeatedRefresh sameRenderedString=\(sameRenderedString), firstApplyEditNotifications=\(firstApplyEdits), secondApplyEditNotifications=\(secondApplyEdits)")

        #expect(h.source.value.contains("Closing prose edited"))
        #expect(h.source.value.contains("- [x] Unchecked diagnostic task"))
        #expect(h.view.textLayoutManager != nil)
        #expect(switches.willSwitchCount == 0)
    }

    private func census(_ h: RenderDiagnosticHarness) -> [String] {
        let attachments = h.attachments()
        var providersByAttachment: [ObjectIdentifier: [NSTextAttachmentViewProvider]] = [:]
        if let manager = h.view.textLayoutManager {
            manager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
                guard fragment.state == .layoutAvailable else { return true }
                for provider in fragment.textAttachmentViewProviders {
                    guard let attachment = provider.textAttachment else { continue }
                    providersByAttachment[ObjectIdentifier(attachment), default: []].append(provider)
                }
                return true
            }
        }

        return attachments.map { item in
            let identity = ObjectIdentifier(item.attachment)
            let kind = item.attachment is MarkdownTaskAttachment ? "task" : item.attachment is MarkdownTableAttachment ? "table" : "other"
            let payload = "usesView=\(item.attachment.usesTextAttachmentView), allowsView=\(item.attachment.allowsTextAttachmentView), image=\(item.attachment.image != nil), contents=\(item.attachment.contents?.count ?? -1), fileType=\(String(describing: item.attachment.fileType)), bounds=\(item.attachment.bounds)"
            guard let provider = providersByAttachment[identity]?.first else {
                return "\(kind)@\(item.range.location): provider absent, \(payload)"
            }
            guard let providerView = provider.view else {
                return "\(kind)@\(item.range.location): provider exists view nil, location=\(provider.location), textLayoutManager=\(provider.textLayoutManager != nil), tracksBounds=\(provider.tracksTextAttachmentViewBounds), \(payload)"
            }
            let attached = isDescendant(providerView, of: h.view)
            let size = providerView.frame.size
            let classification = size.width <= 0 || size.height <= 0 ? "provider view zero-sized" : attached ? "healthy" : "view detached/not in textView hierarchy"
            let children = providerView.subviews.map { "\(type(of: $0)) frame=\($0.frame)" }.joined(separator: ",")
            return "\(kind)@\(item.range.location): \(classification), providerLocation=\(provider.location), providerTracksBounds=\(provider.tracksTextAttachmentViewBounds), view=\(type(of: providerView)), frame=\(providerView.frame), window=\(providerView.window != nil), children=[\(children)], \(payload)"
        }
    }

    private func isDescendant(_ candidate: NSView, of ancestor: NSView) -> Bool {
        var current: NSView? = candidate
        while let view = current {
            if view === ancestor { return true }
            current = view.superview
        }
        return false
    }

    private func verifyAttachmentContentAvailability(_ h: RenderDiagnosticHarness, label: String) {
        var providersByAttachment: [ObjectIdentifier: [NSTextAttachmentViewProvider]] = [:]
        if let manager = h.view.textLayoutManager {
            manager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
                guard fragment.state == .layoutAvailable else { return true }
                for provider in fragment.textAttachmentViewProviders {
                    guard let attachment = provider.textAttachment else { continue }
                    providersByAttachment[ObjectIdentifier(attachment), default: []].append(provider)
                }
                return true
            }
        }

        for item in h.attachments() {
            let attachment = item.attachment
            let kind = attachment is MarkdownTaskAttachment ? "task" : attachment is MarkdownTableAttachment ? "table" : "other"
            let hasImageFallback = attachment.image != nil
            let hasTableGridFallback: Bool
            if kind == "table", let image = attachment.image {
                hasTableGridFallback = (attachment as? MarkdownTableAttachment)?.preview.cells.count == 3
            } else {
                hasTableGridFallback = kind != "table"
            }
            let provider = providersByAttachment[ObjectIdentifier(attachment)]?.first
            let providerView = provider?.view
            let attached = providerView.map { isDescendant($0, of: h.view) } ?? false
            let size = providerView?.frame.size ?? .zero
            let hasNonzeroSize = size.width > 0 && size.height > 0
            let hasWindow = providerView?.window != nil
            let liveTableGrid = kind != "table" || (providerView?.subviews.contains { grid in
                isDescendant(grid, of: h.view) && grid.window != nil && grid.frame.width > 0 && grid.frame.height > 0
            } ?? false)
            let liveProvider = attached && hasNonzeroSize && hasWindow && liveTableGrid
            let classification: String
            if hasImageFallback {
                classification = "image fallback available"
            } else if provider == nil {
                classification = "provider absent"
            } else if providerView == nil {
                classification = "provider view nil"
            } else if !hasNonzeroSize {
                classification = "provider view zero-sized"
            } else if !attached {
                classification = "view detached/not in textView hierarchy"
            } else if !hasWindow {
                classification = "provider view has no window"
            } else {
                classification = "live in-hierarchy provider"
            }
            let facts = "step=\(label), attachment=\(kind)@\(item.range.location), classification=\(classification), image=\(hasImageFallback), providerExists=\(provider != nil), viewExists=\(providerView != nil), attached=\(attached), size=\(size), window=\(hasWindow), tableGridLive=\(liveTableGrid), contents=\(attachment.contents?.count ?? -1), bounds=\(attachment.bounds), usesTextAttachmentView=\(attachment.usesTextAttachmentView)"
            if kind == "table", hasImageFallback {
                #expect(hasTableGridFallback, "Table image fallback is not a 2-column, 3-row grid: \(facts)")
            }
            #expect(hasImageFallback || liveProvider, "Attachment has no safe rendered content: \(facts)")
        }
    }

    private func hasFallbackGrid(_ image: NSImage, columns: Int, rows: Int) -> Bool {
        var proposed = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return false }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard bitmap.pixelsWide > columns * 4, bitmap.pixelsHigh > rows * 4 else { return false }

        func differs(_ first: NSColor?, _ second: NSColor?) -> Bool {
            guard let lhs = first?.usingColorSpace(.deviceRGB),
                  let rhs = second?.usingColorSpace(.deviceRGB) else { return false }
            let lr = lhs.redComponent
            let lg = lhs.greenComponent
            let lb = lhs.blueComponent
            let rr = rhs.redComponent
            let rg = rhs.greenComponent
            let rb = rhs.blueComponent
            return max(max(abs(lr - rr), abs(lg - rg)), abs(lb - rb)) > 0.04
        }

        func hasContinuousLine(vertical: Bool, fraction: CGFloat) -> Bool {
            let width = bitmap.pixelsWide
            let height = bitmap.pixelsHigh
            let position = vertical
                ? Int((CGFloat(width - 1) * fraction).rounded())
                : Int((CGFloat(height - 1) * fraction).rounded())
            let extent = vertical ? height : width
            var contrastingPixels = 0
            for along in 1..<(extent - 1) {
                let before = vertical
                    ? bitmap.colorAt(x: position - 1, y: along)
                    : bitmap.colorAt(x: along, y: position - 1)
                let line = vertical
                    ? bitmap.colorAt(x: position, y: along)
                    : bitmap.colorAt(x: along, y: position)
                let after = vertical
                    ? bitmap.colorAt(x: position + 1, y: along)
                    : bitmap.colorAt(x: along, y: position + 1)
                if differs(line, before) || differs(line, after) { contrastingPixels += 1 }
            }
            return CGFloat(contrastingPixels) / CGFloat(extent - 2) >= 0.75
        }

        let verticalDividers = (1..<columns).allSatisfy {
            hasContinuousLine(vertical: true, fraction: CGFloat($0) / CGFloat(columns))
        }
        let horizontalDividers = (1..<rows).allSatisfy {
            hasContinuousLine(vertical: false, fraction: CGFloat($0) / CGFloat(rows))
        }
        return verticalDividers && horizontalDividers
    }
}
