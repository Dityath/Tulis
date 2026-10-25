import AppKit
import Darwin
import SwiftUI
import Testing
@testable import Tulis

@MainActor
private final class PerformanceSourceBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct PerformanceHarness {
    let box: PerformanceSourceBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow
    let scroll: NSScrollView

    init(_ source: String) {
        _ = NSApplication.shared
        box = PerformanceSourceBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: LargeDocumentFixture.documentURL)
        view.handler = coordinator
        view.delegate = coordinator
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        scroll = NSScrollView(frame: window.contentView!.bounds)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = false
        scroll.autoresizingMask = [.width, .height]
        window.contentView?.addSubview(scroll)
        TestWindowRetainer.retain(view)
        scroll.layoutSubtreeIfNeeded()
        let contentWidth = scroll.contentSize.width
        view.textContainer?.widthTracksTextView = true
        scroll.documentView = view
        view.frame = NSRect(x: 0, y: 0, width: contentWidth, height: scroll.contentView.bounds.height)
        view.textContainer?.containerSize = NSSize(width: contentWidth, height: .greatestFiniteMagnitude)
        coordinator.attach(view, scrollView: scroll)
        window.displayIfNeeded()
        layoutViewport()
    }

    func displayRange(_ text: String) -> NSRange { (view.string as NSString).range(of: text) }

    func layoutViewport() {
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        scroll.contentView.layoutSubtreeIfNeeded()
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
    }

    /// One observable keystroke: source edit, projection refresh, and the layout the
    /// main thread performs before the next frame.
    func keystroke(at displayCaret: NSRange) {
        view.insertText("x", replacementRange: displayCaret)
        view.layoutSubtreeIfNeeded()
        scroll.contentView.layoutSubtreeIfNeeded()
    }

    func moveCaret(to range: NSRange) {
        view.setSelectedRange(range)
        view.layoutSubtreeIfNeeded()
        scroll.contentView.layoutSubtreeIfNeeded()
    }
}

private struct LatencySample {
    private(set) var values: [Double] = []

    mutating func add(milliseconds: Double) { values.append(milliseconds) }

    var median: Double { percentile(0.5) }
    var p95: Double { percentile(0.95) }
    var max: Double { values.max() ?? 0 }

    private func percentile(_ fraction: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[Int((Double(sorted.count - 1) * fraction).rounded())]
    }
}

private func milliseconds(from start: UInt64, to end: UInt64) -> Double {
    Double(end - start) / 1_000_000
}

private func megabytes(_ bytes: UInt64) -> String {
    String(format: "%.1f", Double(bytes) / 1_048_576)
}

private func residentFootprintBytes() -> UInt64? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
        }
    }
    guard status == KERN_SUCCESS else { return nil }
    return UInt64(info.phys_footprint)
}

@MainActor
private func attachmentCount<Attachment: NSTextAttachment>(in view: NSTextView, of type: Attachment.Type) -> Int {
    guard let storage = view.textStorage, storage.length > 0 else { return 0 }
    var count = 0
    storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
        if value is Attachment { count += 1 }
    }
    return count
}

/// Runs alone through `scripts/perf.sh`. Swift Testing executes suites in parallel and
/// CPU contention from neighbouring suites would make the recorded numbers meaningless,
/// so the ceilings below are loose regression guards rather than performance targets.
@Suite("Large document performance", .serialized)
@MainActor
struct LargeDocumentPerformanceTests {
    private static let warmupKeystrokes = 5
    private static let keystrokeCount = 30
    private static let caretMoveCount = 30
    private static let enterWarmup = 2
    private static let plainParagraphCount = 31
    private static let memoryKeystrokeCount = 300
    private static let keystrokeCeilingMilliseconds = 400.0
    private static let caretMoveCeilingMilliseconds = 400.0

    @Test func typingAndCaretStayResponsiveOnLargeDocument() throws {
        let source = LargeDocumentFixture.markdown()
        let sourceBytes = source.utf8.count
        #expect(sourceBytes > 80_000, "Fixture must be large enough to exercise re-projection: \(sourceBytes) bytes")

        let footprintBefore = residentFootprintBytes()
        let openStart = DispatchTime.now().uptimeNanoseconds
        let h = PerformanceHarness(source)
        h.coordinator.refresh(preserving: NSRange(location: 0, length: 0))
        let openMilliseconds = milliseconds(from: openStart, to: DispatchTime.now().uptimeNanoseconds)
        h.layoutViewport()

        #expect(h.view.textLayoutManager != nil, "editor must remain on TextKit 2")
        #expect(h.view.string.utf16.count > 0, "large document must project a display string")

        let tables = attachmentCount(in: h.view, of: MarkdownTableAttachment.self)
        let tasks = attachmentCount(in: h.view, of: MarkdownTaskAttachment.self)
        #expect(tables == LargeDocumentFixture.tableCount, "Every table must be projected as an attachment: \(tables)")
        #expect(tasks > 0, "Task items must be projected as attachments: \(tasks)")

        // Middle of the document, so work above the caret (tables, images, fenced
        // blocks) is re-projected on every keystroke, exactly as in real typing.
        let middleMatch = h.displayRange("Paragraph 600 carries")
        let middleProse = try #require(middleMatch.location != NSNotFound ? middleMatch : nil,
                                       "Middle paragraph missing from the projection")
        var caret = NSRange(location: middleProse.location + middleProse.length / 2, length: 0)

        var typing = LatencySample()
        var caretMoves = LatencySample()

        // Warm-up keystrokes pay one-time costs (analysis cache, attachment providers)
        // that a steady-state typing baseline should not report.
        for index in 0..<Self.warmupKeystrokes {
            let before = (h.box.value as NSString).length
            h.keystroke(at: caret)
            #expect((h.box.value as NSString).length == before + 1, "Warm-up keystroke \(index) must extend canonical source by one unit")
            caret = NSRange(location: min(caret.location + 1, (h.view.string as NSString).length), length: 0)
        }

        for _ in 0..<Self.keystrokeCount {
            let start = DispatchTime.now().uptimeNanoseconds
            h.keystroke(at: caret)
            typing.add(milliseconds: milliseconds(from: start, to: DispatchTime.now().uptimeNanoseconds))
            caret = NSRange(location: min(caret.location + 1, (h.view.string as NSString).length), length: 0)
        }

        #expect(
            (h.box.value as NSString).length == (source as NSString).length + Self.warmupKeystrokes + Self.keystrokeCount,
            "Every measured keystroke must reach the source"
        )
        #expect(h.view.textLayoutManager != nil, "Typing switched away from TextKit 2")
        #expect(!h.box.value.contains("\u{FFFC}"), "Canonical source must stay free of attachment placeholders")

        let farMatch = h.displayRange("Paragraph 1000 carries")
        let farProse = try #require(farMatch.location != NSNotFound ? farMatch : nil,
                                    "Far paragraph missing from the projection")
        for index in 0..<Self.caretMoveCount {
            let target = NSRange(location: farProse.location + (index * 11) % max(farProse.length, 1), length: 0)
            // Resolved before the timed region so the check adds no measurement overhead.
            let expectedSource = h.coordinator.projection.map { h.coordinator.sourceRange(forDisplayRange: target, projection: $0) }
            let start = DispatchTime.now().uptimeNanoseconds
            h.moveCaret(to: target)
            caretMoves.add(milliseconds: milliseconds(from: start, to: DispatchTime.now().uptimeNanoseconds))
            #expect(expectedSource != nil && h.coordinator.sourceSelection == expectedSource, "Caret move \(index) must land on the requested source offset")
        }

        let footprintAfter = residentFootprintBytes()
        let growth: Double = {
            guard let before = footprintBefore, let after = footprintAfter, after > before else { return 0 }
            return Double(after - before) / 1_048_576
        }()

        print("""
        [Perf] large document — \(LargeDocumentFixture.summary)
        [Perf] source=\(sourceBytes)B display=\((h.view.string as NSString).length) UTF-16 units tables=\(tables) tasks=\(tasks)
        [Perf] open + first render + layout: \(String(format: "%.1f", openMilliseconds))ms
        [Perf] keystroke x\(Self.keystrokeCount) after \(Self.warmupKeystrokes) warm-up: median \(String(format: "%.1f", typing.median))ms p95 \(String(format: "%.1f", typing.p95))ms max \(String(format: "%.1f", typing.max))ms
        [Perf] caret move x\(Self.caretMoveCount): median \(String(format: "%.1f", caretMoves.median))ms p95 \(String(format: "%.1f", caretMoves.p95))ms max \(String(format: "%.1f", caretMoves.max))ms
        [Perf] process footprint \(footprintBefore.map(megabytes) ?? "unknown")MB -> \(footprintAfter.map(megabytes) ?? "unknown")MB (delta \(String(format: "%.1f", growth))MB)
        """)

        #expect(typing.values.count == Self.keystrokeCount, "Every keystroke must be measured")
        #expect(caretMoves.values.count == Self.caretMoveCount, "Every caret move must be measured")
        #expect(
            typing.median <= Self.keystrokeCeilingMilliseconds,
            "Median keystroke \(String(format: "%.1f", typing.median))ms exceeded the regression ceiling; see docs/perf-baseline.md"
        )
        #expect(
            caretMoves.median <= Self.caretMoveCeilingMilliseconds,
            "Median caret move \(String(format: "%.1f", caretMoves.median))ms exceeded the regression ceiling; see docs/perf-baseline.md"
        )
    }

    @Test func enterInListStaysResponsive() throws {
        let h = PerformanceHarness(LargeDocumentFixture.markdown())
        h.coordinator.refresh(preserving: NSRange(location: 0, length: 0))
        h.layoutViewport()

        // Paragraph indices divisible by 29 (and not 41) are followed by a bullet list.
        let lineCount = h.box.value.components(separatedBy: "\n").count
        let items = (15..<37).map { "Bullet entry \($0 * 29)" }
        var sample = LatencySample()
        for (index, item) in items.enumerated() {
            let match = h.displayRange(item)
            try #require(match.location != NSNotFound, "\(item) missing from the projection")
            let line = (h.view.string as NSString).lineRange(for: match)
            let lineEnd = line.location + line.length - ((h.view.string as NSString).substring(with: line).hasSuffix("\n") ? 1 : 0)
            h.view.setSelectedRange(NSRange(location: lineEnd, length: 0))
            h.view.layoutSubtreeIfNeeded()
            let before = (h.box.value as NSString).length
            let start = DispatchTime.now().uptimeNanoseconds
            h.view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            h.view.layoutSubtreeIfNeeded()
            h.scroll.contentView.layoutSubtreeIfNeeded()
            let elapsed = milliseconds(from: start, to: DispatchTime.now().uptimeNanoseconds)
            #expect((h.box.value as NSString).length > before, "Enter must extend the source")
            #expect(h.box.value.components(separatedBy: "\n").count == lineCount + index + 1, "Enter \(index) must add exactly one source line")
            if index >= Self.enterWarmup { sample.add(milliseconds: elapsed) }
        }

        print("[Perf] enter in list x\(sample.values.count) after \(Self.enterWarmup) warm-up: median \(String(format: "%.1f", sample.median))ms p95 \(String(format: "%.1f", sample.p95))ms max \(String(format: "%.1f", sample.max))ms")
        #expect(sample.median <= Self.keystrokeCeilingMilliseconds, "Median Enter exceeded the regression ceiling")
    }

    @Test func caretAcrossPlainParagraphsStaysResponsive() throws {
        // The fixture has no paragraph free of inline syntax, so splice a run of plain ones in.
        let plain = (0..<Self.plainParagraphCount).map { "Plain paragraph \($0) with ordinary words only." }
        var source = LargeDocumentFixture.markdown()
        let anchor = try #require(source.range(of: "Paragraph 600 carries"))
        let lineEnd = try #require(source[anchor.lowerBound...].firstIndex(of: "\n"))
        source.insert(contentsOf: "\n\n" + plain.joined(separator: "\n\n"), at: lineEnd)

        let h = PerformanceHarness(source)
        h.coordinator.refresh(preserving: NSRange(location: 0, length: 0))
        h.layoutViewport()

        var sample = LatencySample()
        for (index, text) in plain.enumerated() {
            let match = h.displayRange(text)
            try #require(match.location != NSNotFound, "\(text) missing from the projection")
            let target = NSRange(location: match.location + match.length / 2, length: 0)
            let start = DispatchTime.now().uptimeNanoseconds
            h.moveCaret(to: target)
            let elapsed = milliseconds(from: start, to: DispatchTime.now().uptimeNanoseconds)
            // Leaving the first line hides its revealed syntax, so the projection may shift; check against the paragraph's current range.
            let landed = h.view.selectedRange()
            #expect(landed.length == 0 && NSLocationInRange(landed.location, h.displayRange(text)), "Caret move \(index) must land inside \(text)")
            if index > 0 { sample.add(milliseconds: elapsed) }
        }

        print("[Perf] caret across plain paragraphs x\(sample.values.count): median \(String(format: "%.1f", sample.median))ms p95 \(String(format: "%.1f", sample.p95))ms max \(String(format: "%.1f", sample.max))ms")
        #expect(sample.median <= Self.caretMoveCeilingMilliseconds, "Median plain-paragraph caret move exceeded the regression ceiling")
    }

    @Test func memoryAfterTyping() throws {
        let h = PerformanceHarness(LargeDocumentFixture.markdown())
        h.coordinator.refresh(preserving: NSRange(location: 0, length: 0))
        h.layoutViewport()
        let middle = h.displayRange("Paragraph 600 carries")
        try #require(middle.location != NSNotFound, "Middle paragraph missing from the projection")
        var caret = NSRange(location: middle.location + middle.length / 2, length: 0)

        let sourceBefore = h.box.value
        let before = residentFootprintBytes()
        for _ in 0..<Self.memoryKeystrokeCount {
            h.keystroke(at: caret)
            caret = NSRange(location: min(caret.location + 1, (h.view.string as NSString).length), length: 0)
        }
        let after = residentFootprintBytes()
        let delta = (before.flatMap { b in after.map { Double(Int64($0) - Int64(b)) / 1_048_576 } }) ?? 0

        print("[Perf] memory after typing x\(Self.memoryKeystrokeCount): \(before.map(megabytes) ?? "unknown")MB -> \(after.map(megabytes) ?? "unknown")MB (delta \(String(format: "%.1f", delta))MB)")
        // Hidden syntax above the caret can shift the display by a unit or two, so the
        // typed units need not be contiguous; they must still all land in the paragraph.
        let result = h.box.value as NSString
        let original = sourceBefore as NSString
        let paragraph = original.range(of: "Paragraph 600 carries")
        var prefix = 0
        while prefix < original.length, original.character(at: prefix) == result.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < original.length - prefix, original.character(at: original.length - 1 - suffix) == result.character(at: result.length - 1 - suffix) { suffix += 1 }
        let changed = NSRange(location: prefix, length: result.length - prefix - suffix)
        #expect(result.length == original.length + Self.memoryKeystrokeCount, "Every keystroke must reach the source")
        #expect(paragraph.location != NSNotFound && NSLocationInRange(changed.location, paragraph), "The typed text must start inside the middle paragraph")
        #expect(changed.length >= Self.memoryKeystrokeCount && changed.length < Self.memoryKeystrokeCount + 8, "Typing must change only the typed span: \(changed)")
        #expect(result.substring(with: changed).filter { $0 == "x" }.count >= Self.memoryKeystrokeCount, "The typed units must be the inserted ones")
    }
}
