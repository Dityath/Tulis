import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

private struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func integer(in range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }
}

@MainActor
private final class DiffTestSource {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct DiffEditorHarness {
    let source: DiffTestSource
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow

    init(_ markdown: String, documentURL: URL) {
        _ = NSApplication.shared
        source = DiffTestSource(markdown)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        coordinator = MarkdownEditor.Coordinator(text: source.binding, documentURL: documentURL, commandTarget: nil)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView?.addSubview(view)
        TestWindowRetainer.retain(view)
        coordinator.refresh(preserving: NSRange(location: 0, length: 0))
    }

    func attachments() -> [(range: NSRange, value: NSTextAttachment)] {
        let storage = (view.textLayoutManager?.textContentManager as? NSTextContentStorage)?.attributedString
            ?? view.textStorage
        guard let storage, storage.length > 0 else { return [] }
        var found: [(NSRange, NSTextAttachment)] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let value = value as? NSTextAttachment { found.append((range, value)) }
        }
        return found
    }
}

/// Literal UTF-16 equality; `String ==` treats "é" and "e\u{301}" as equal.
private func sameUTF16(_ lhs: String, _ rhs: String) -> Bool {
    lhs.utf16.count == rhs.utf16.count && lhs.utf16.elementsEqual(rhs.utf16)
}

@Suite("Incremental text storage diff", .serialized)
struct TextStorageDiffTests {
    private let fuzzSeed: UInt64 = 0x7A11_5EED_1F0C_1234
    private let tokens = ["a", "b", "\n", "\r\n", "# ", "**", "é", "😀", "\n\n", "x\ny\nz\n"]

    @Test("fixed text and attribute edge cases")
    func fixedCases() {
        assertEquivalent(old: "", new: "new text")
        assertEquivalent(old: "old text", new: "")
        assertEquivalent(old: "abc", new: "abc!")
        assertEquivalent(old: "# Heading\nbody", new: "Heading\nbody")
        assertEquivalent(old: "a\r\nb\r\n", new: "a\r\nB\r\n")
        assertEquivalent(old: "left😀right", new: "left😃right")
        assertEquivalent(old: "one\ntwo\n", new: "one\ntwo\n", changeAttributesOnly: true)
        assertEquivalent(old: "before\n", new: (0..<100).map { "line \($0)" }.joined(separator: "\n") + "\nafter\n")
    }

    @Test("deterministic seeded edits preserve text and attributes")
    func seededFuzz() {
        var random = SeededRandom(seed: fuzzSeed)
        let started = ProcessInfo.processInfo.systemUptime

        for iteration in 0..<2_000 {
            let old = iteration.isMultiple(of: 50)
                ? (0..<100).map { "base-\($0)\n" }.joined()
                : (0..<32).map { _ in tokens[random.integer(in: 0...(tokens.count - 1))] }.joined()
            var characters = Array(old)
            for _ in 0..<random.integer(in: 0...3) {
                let start = random.integer(in: 0...characters.count)
                let length = random.integer(in: 0...min(5, characters.count - start))
                let replacement = Array(tokens[random.integer(in: 0...(tokens.count - 1))])
                characters.replaceSubrange(start..<(start + length), with: replacement)
            }
            var new = String(characters)
            if iteration.isMultiple(of: 50) {
                new += (0..<80).map { "fallback-\(iteration)-\($0)\n" }.joined()
            }
            guard assertEquivalent(old: old, new: new, seed: fuzzSeed, iteration: iteration) else { return }
        }

        let elapsed = ProcessInfo.processInfo.systemUptime - started
        print("TEXT_STORAGE_DIFF_FUZZ seed=0x\(String(fuzzSeed, radix: 16)) iterations=2000 elapsed=\(elapsed)s")
        // Takes about 2 seconds. The limit only catches a change in how the cost grows, also on a slow or busy machine.
        #expect(elapsed < 15.0, "Seeded diff fuzz took \(elapsed)s")
    }

    @Test("direct replacement preserves attachments outside the edited line")
    func directReplacementPreservesAttachments() throws {
        let first = NSTextAttachment()
        let second = NSTextAttachment()
        let old = attributed("first\n\u{FFFC}\nmiddle\n\u{FFFC}\nlast", attachments: [1: first, 3: second])
        let target = attributed("first\n\u{FFFC}\nchanged\n\u{FFFC}\nlast", attachments: [1: first, 3: second])
        let storage = NSTextStorage(attributedString: old)
        storage.applyIncrementally(target)
        #expect(storage.string == target.string)
        #expect(attachment(at: 1, in: storage) === first)
        #expect(attachment(at: 3, in: storage) === second)
    }

    @Test("line-diff fallback preserves attachments on kept lines")
    func fallbackPreservesAttachments() throws {
        let first = NSTextAttachment()
        let last = NSTextAttachment()
        var oldLines = (0..<100).map { "line-\($0)" }
        oldLines[5] = "\u{FFFC}"
        oldLines[95] = "\u{FFFC}"
        let old = attributed(oldLines.joined(separator: "\n"), attachments: [5: first, 95: last])
        var newLines = oldLines
        for index in 20..<90 { newLines[index] = "replacement-\(index)" }
        let target = attributed(newLines.joined(separator: "\n"), attachments: [5: first, 95: last])
        let storage = NSTextStorage(attributedString: old)
        storage.applyIncrementally(target)
        #expect(storage.string == target.string)
        #expect(attachment(at: 5, in: storage) === first)
        #expect(attachment(at: 95, in: storage) === last)
        #expect(attributesMatch(storage, target, context: "fallback attachment case"))
    }

    @Test("line-diff fallback replaces canonically equivalent but different lines")
    func fallbackReplacesCanonicallyEquivalentLines() {
        // 70 lines exceed the direct-replacement limit, so this takes the line diff.
        let precomposed = String(repeating: "\u{E9}\n", count: 70)
        let decomposed = String(repeating: "e\u{301}\n", count: 70)
        #expect(precomposed == decomposed, "Swift String equality is canonical")
        for (old, new) in [(precomposed, decomposed), (decomposed, precomposed)] {
            let target = attributed(new)
            let storage = NSTextStorage(attributedString: attributed(old))
            storage.applyIncrementally(target)
            #expect(storage.length == target.length)
            #expect(sameUTF16(storage.string, target.string))
            #expect(attributesMatch(storage, target, context: "canonical-equivalence fallback"))
        }
        // Mixed: only some lines change normalization, the rest are kept.
        var lines = (0..<100).map { "line-\($0)" }
        for index in stride(from: 10, to: 90, by: 2) { lines[index] = "caf\u{E9}-\(index)" }
        let old = lines.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "\u{E9}", with: "e\u{301}")
        #expect(assertEquivalent(old: old, new: new))
    }

    @Test("an attribute range limits the attribute walk to that range and the spliced lines")
    func attributeRangeLimitsSync() {
        let black = NSColor(calibratedWhite: 0, alpha: 1)
        let red = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1)
        let blue = NSColor(calibratedRed: 0, green: 0, blue: 1, alpha: 1)
        let green = NSColor(calibratedRed: 0, green: 1, blue: 0, alpha: 1)
        let old = attributed("alpha\nbeta\ngamma\n", color: black)
        let target = NSMutableAttributedString(attributedString: attributed("alpha\nbetx\ngamma\n", color: black))
        target.addAttribute(.foregroundColor, value: red, range: NSRange(location: 0, length: 5))
        target.addAttribute(.foregroundColor, value: green, range: NSRange(location: 6, length: 4))
        target.addAttribute(.foregroundColor, value: blue, range: NSRange(location: 11, length: 5))
        let storage = NSTextStorage(attributedString: old)
        storage.applyIncrementally(target, attributeRange: NSRange(location: 11, length: 5))
        #expect(storage.string == target.string)
        // Outside the range the caller vouched for equality, so the walk never looks there.
        #expect(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == black)
        #expect(storage.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? NSColor == green)
        #expect(storage.attribute(.foregroundColor, at: 11, effectiveRange: nil) as? NSColor == blue)
    }

    @Test("the line-diff fallback ignores an attribute range")
    func lineDiffIgnoresAttributeRange() {
        let lines = (0..<100).map { "line-\($0)" }
        var changed = lines
        for index in 10..<90 { changed[index] = "changed-\(index)" }
        let old = attributed(lines.joined(separator: "\n"))
        let target = NSMutableAttributedString(attributedString: attributed(changed.joined(separator: "\n")))
        target.addAttribute(.foregroundColor, value: NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1), range: NSRange(location: 0, length: 6))
        let storage = NSTextStorage(attributedString: old)
        storage.applyIncrementally(target, attributeRange: NSRange(location: 0, length: 0))
        #expect(attributesMatch(storage, target, context: "line-diff fallback with attribute range"))
    }

    @Test("typing beside a table image and code block retains table and image attachments")
    @MainActor
    func editorTypingKeepsTableAndImage() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let documentURL = root.appendingPathComponent("docs/fixtures/priority-1.md")
        let markdown = """
        Opening paragraph.

        | a | b |
        |---|---|
        | 1 | 2 |

        Editable paragraph.

        ![sample](sample.png)

        ```swift
        let answer = 42
        ```
        """
        let harness = DiffEditorHarness(markdown, documentURL: documentURL)
        let deadline = Date(timeIntervalSinceNow: 10)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            @MainActor
            func poll() {
                harness.window.displayIfNeeded()
                harness.view.layoutSubtreeIfNeeded()
                if let manager = harness.view.textLayoutManager {
                    manager.ensureLayout(for: manager.documentRange)
                }
                guard !hasImageAttachment(harness.attachments()), Date() < deadline else {
                    continuation.resume()
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: poll)
            }
            poll()
        }

        let before = harness.attachments()
        let tableBefore = try #require(before.first(where: { $0.value is MarkdownTableAttachment })?.value)
        let imageBefore = try #require(before.first(where: { isImageAttachment($0.value) })?.value)
        #expect(before.count == 3)

        let insertion = try #require((harness.view.string as NSString).range(of: "Editable paragraph.").location != NSNotFound ? (harness.view.string as NSString).range(of: "Editable paragraph.").location + 8 : nil)
        harness.view.setSelectedRange(NSRange(location: insertion, length: 0))
        harness.view.insertText("!", replacementRange: harness.view.selectedRange())

        #expect(harness.source.value.contains("Editable! paragraph."))
        #expect(harness.source.value.contains("![sample](sample.png)"))
        #expect(harness.source.value.contains("let answer = 42"))
        let after = harness.attachments()
        #expect(after.count == 3)
        #expect(after.first(where: { $0.value is MarkdownTableAttachment })?.value === tableBefore)
        #expect(after.first(where: { isImageAttachment($0.value) })?.value === imageBefore)
    }

    @discardableResult
    private func assertEquivalent(old: String, new: String, changeAttributesOnly: Bool = false, seed: UInt64? = nil, iteration: Int? = nil) -> Bool {
        let oldValue = attributed(old, randomRuns: true, seed: UInt64(iteration ?? 1) &+ (seed ?? 0))
        let target = changeAttributesOnly
            ? attributed(new, color: NSColor(calibratedRed: 0.8, green: 0.1, blue: 0.1, alpha: 1))
            : attributed(new, randomRuns: true, seed: UInt64(iteration ?? 2) &+ (seed ?? 0))
        let storage = NSTextStorage(attributedString: oldValue)
        storage.applyIncrementally(target)
        let context = "seed=\(seed.map { "0x\(String($0, radix: 16))" } ?? "fixed"), iteration=\(iteration.map(String.init) ?? "n/a"), old=\(String(reflecting: old)), new=\(String(reflecting: new))"
        guard sameUTF16(storage.string, target.string) else {
            Issue.record("Text mismatch: \(context)")
            return false
        }
        return attributesMatch(storage, target, context: context)
    }

    @discardableResult
    private func attributesMatch(_ storage: NSAttributedString, _ target: NSAttributedString, context: String) -> Bool {
        guard storage.length == target.length else {
            Issue.record("Attribute comparison length mismatch: \(context)")
            return false
        }
        for index in 0..<storage.length {
            let actual = storage.attributes(at: index, effectiveRange: nil)
            let expected = target.attributes(at: index, effectiveRange: nil)
            if let actualAttachment = actual[.attachment] as? NSTextAttachment,
               let expectedAttachment = expected[.attachment] as? NSTextAttachment {
                #expect(actualAttachment === expectedAttachment, "Attachment identity mismatch at UTF-16 index \(index): \(context)")
            }
            guard (actual as NSDictionary).isEqual(to: expected) else {
                Issue.record("Attributes mismatch at UTF-16 index \(index): \(context); actualKeys=\(actual.keys.map(\.rawValue)), expectedKeys=\(expected.keys.map(\.rawValue))")
                return false
            }
        }
        return true
    }

    private func attributed(_ string: String, color: NSColor = NSColor(calibratedWhite: 0.2, alpha: 1), randomRuns: Bool = false, seed: UInt64 = 0, attachments: [Int: NSTextAttachment] = [:]) -> NSAttributedString {
        let result = NSMutableAttributedString(string: string, attributes: [.foregroundColor: color, .font: NSFont(name: "LastResort", size: 12)!])
        if randomRuns, result.length > 0 {
            var random = SeededRandom(seed: seed)
            var location = 0
            while location < result.length {
                let length = min(random.integer(in: 1...5), result.length - location)
                let colors = [
                    NSColor(calibratedRed: 0.1, green: 0.2, blue: 0.8, alpha: 1),
                    NSColor(calibratedRed: 0.1, green: 0.7, blue: 0.2, alpha: 1),
                    NSColor(calibratedRed: 0.9, green: 0.4, blue: 0.1, alpha: 1),
                    NSColor(calibratedRed: 0.6, green: 0.2, blue: 0.7, alpha: 1),
                ]
                let color = colors[random.integer(in: 0...3)]
                result.addAttribute(.foregroundColor, value: color, range: NSRange(location: location, length: length))
                location += length
            }
        }
        for (line, attachment) in attachments {
            let lines = (string as NSString).components(separatedBy: "\n")
            guard line < lines.count else { continue }
            var location = 0
            for part in lines.prefix(line) { location += (part as NSString).length + 1 }
            let range = NSRange(location: location, length: (lines[line] as NSString).length)
            guard range.length == 1 else { continue }
            result.addAttribute(.attachment, value: attachment, range: range)
        }
        return result
    }

    private func attachment(at line: Int, in storage: NSAttributedString) -> NSTextAttachment? {
        let lines = (storage.string as NSString).components(separatedBy: "\n")
        guard line < lines.count else { return nil }
        var location = 0
        for part in lines.prefix(line) { location += (part as NSString).length + 1 }
        return storage.attribute(.attachment, at: location, effectiveRange: nil) as? NSTextAttachment
    }

    @MainActor
    private func hasImageAttachment(_ attachments: [(range: NSRange, value: NSTextAttachment)]) -> Bool {
        attachments.contains { isImageAttachment($0.value) }
    }

    @MainActor
    private func isImageAttachment(_ attachment: NSTextAttachment) -> Bool {
        guard let block = attachment as? MarkdownBlockAttachment,
              case .image(let image, _, _) = block.preview.content else { return false }
        return image != nil
    }
}
