import AppKit
import Testing
import TulisCore
@testable import Tulis

private struct OracleRandom {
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

    mutating func chance(_ percent: Int) -> Bool { integer(in: 0...99) < percent }
}

/// One presentation feeding two storages: `hinted` takes the dirty-range path the
/// editor uses, `full` the unrestricted attribute walk. They must never diverge.
@MainActor
private final class OracleRig {
    let presentation = EditorPresentation()
    let hinted = NSTextStorage()
    let full = NSTextStorage()
    let documentURL: URL?
    var source: String
    var selection = NSRange(location: 0, length: 0)
    var revealAll = false
    var blockEditing = false
    var editingBlockRange: NSRange?
    private(set) var restrictedApplies = 0

    init(_ source: String, documentURL: URL?) {
        self.source = source
        self.documentURL = documentURL
    }

    var length: Int { (source as NSString).length }

    @discardableResult
    func render() -> (render: EditorRender, restricted: Bool) {
        let analysis = MarkdownAnalysis(source: source)
        if let range = editingBlockRange, NSMaxRange(range) > length { editingBlockRange = nil }
        let rendered = presentation.render(
            analysis: analysis,
            selection: selection,
            documentURL: documentURL,
            revealAll: revealAll,
            editingBlockRange: editingBlockRange,
            onEditBlock: blockEditing ? { _ in } : nil,
            onReplaceSource: { _, _ in }
        )
        let restricted = hinted.applyIncrementally(rendered)
        full.applyIncrementally(rendered.text)
        if restricted { restrictedApplies += 1 }
        return (rendered, restricted)
    }

    func replace(_ range: NSRange, with text: String) {
        source = (source as NSString).replacingCharacters(in: range, with: text)
        selection = NSRange(location: range.location + (text as NSString).length, length: 0)
    }

    /// A random composed-character boundary, so edits never split a surrogate pair.
    func boundary(_ random: inout OracleRandom) -> Int {
        let ns = source as NSString
        let location = random.integer(in: 0...ns.length)
        guard location < ns.length else { return location }
        return ns.rangeOfComposedCharacterSequence(at: location).location
    }

    func composedRange(from location: Int, count: Int) -> NSRange {
        let ns = source as NSString
        var end = location
        for _ in 0..<count where end < ns.length {
            end = NSMaxRange(ns.rangeOfComposedCharacterSequence(at: end))
        }
        return NSRange(location: location, length: end - location)
    }
}

private func firstDifference(_ lhs: NSAttributedString, _ rhs: NSAttributedString) -> String? {
    // Literal UTF-16 comparison: `String ==` treats "é" and "e\u{301}" as equal.
    guard lhs.length == rhs.length, lhs.string.utf16.elementsEqual(rhs.string.utf16) else {
        return "strings differ (\(lhs.length) vs \(rhs.length) units)"
    }
    var index = 0
    while index < lhs.length {
        var lhsRange = NSRange(location: 0, length: 0)
        var rhsRange = NSRange(location: 0, length: 0)
        let left = lhs.attributes(at: index, effectiveRange: &lhsRange)
        let right = rhs.attributes(at: index, effectiveRange: &rhsRange)
        if !(left as NSDictionary).isEqual(to: right) {
            return "attributes differ at UTF-16 index \(index): differing keys \(left.keys.filter { !(left[$0] as AnyObject).isEqual(right[$0]) }.map(\.rawValue).sorted()); lhs=\(left) rhs=\(right)"
        }
        index = min(NSMaxRange(lhsRange), NSMaxRange(rhsRange))
    }
    return nil
}

// Independent of the incremental sync: a storage built wholesale from the render gets
// the same AppKit attribute fixing (default tab stops) without going through it.
private let mixedFixture = """
# Mixed fixture

Intro with **bold**, *italic*, ~~strike~~, `code` and a [link](https://example.com).

> Quote line one
> quote **two**

- [ ] open task
- [x] done task
  - nested *item*
1. first
2. second

| A | B |
| --- | --- |
| 1 | 2 |

![Sample](sample.png)

```swift
let value = "text" // comment
func run() -> Int { 42 }
```

---

Emoji 😀 line and é accents.

## Second heading

Final paragraph with `inline` code.
"""

@MainActor
@Suite("Dirty range attribute sync", .serialized)
struct DirtyRangeSyncTests {
    private static let tokens = ["a", "Z", " ", "*", "**", "`", "#", "# ", "|", "\n", "\n\n", "- [ ] ", "- ", "```", "```\n", "> ", "---\n", "😀", "é", "[x]", "~~", "1. "]

    private static let independentCheckInterval = 25

    private var fixtureDirectory: URL { LargeDocumentFixture.documentURL.deletingLastPathComponent() }

    /// Seeded random edits, caret moves, selections and mode switches; after every
    /// step the hinted storage must equal the fully synced one.
    private func runOracle(source: String, documentURL: URL?, seed: UInt64, steps: Int) async throws {
        let rig = OracleRig(source, documentURL: documentURL)
        var random = OracleRandom(seed: seed)
        var previousRestricted = rig.render().restricted
        for step in 0..<steps {
            let roll = random.integer(in: 0...99)
            switch roll {
            case 0..<45:
                // Typing at the caret, like a user: a token replaces the selection.
                let token = Self.tokens[random.integer(in: 0...(Self.tokens.count - 1))]
                rig.replace(rig.selection, with: token)
            case 45..<55:
                let location = rig.boundary(&random)
                rig.replace(NSRange(location: location, length: 0), with: Self.tokens[random.integer(in: 0...(Self.tokens.count - 1))])
            case 55..<68:
                let location = rig.selection.length > 0 ? rig.selection.location : max(0, rig.selection.location - 1)
                let start = location < rig.length ? (rig.source as NSString).rangeOfComposedCharacterSequence(at: location).location : location
                let range = rig.selection.length > 0 ? rig.selection : rig.composedRange(from: start, count: random.integer(in: 1...3))
                rig.replace(range, with: "")
            case 68..<83:
                rig.selection = NSRange(location: rig.boundary(&random), length: 0)
            case 83..<91:
                let start = rig.boundary(&random)
                rig.selection = rig.composedRange(from: start, count: random.integer(in: 1...40))
            case 91..<94:
                rig.revealAll.toggle()
            case 94..<98:
                if rig.blockEditing, random.chance(50) {
                    let codeBlocks = MarkdownAnalysis(source: rig.source).codeBlocks
                    rig.editingBlockRange = codeBlocks.isEmpty ? nil : codeBlocks[random.integer(in: 0...(codeBlocks.count - 1))].range
                } else {
                    rig.blockEditing.toggle()
                    rig.editingBlockRange = nil
                }
            default:
                // Let pending image decodes land so attachments change between renders.
                try await Task.sleep(for: .milliseconds(40))
            }
            let (rendered, restricted) = rig.render()
            if let difference = firstDifference(rig.hinted, rig.full) {
                Issue.record("seed=0x\(String(seed, radix: 16)) step=\(step) roll=\(roll): \(difference); dirty=\(String(describing: rendered.attributeDirtyRange?.range))")
                return
            }
            // The independent reference (a fresh storage built from the render) is costly, so
            // it runs every `independentCheckInterval` steps, on the final step, and after
            // any step that changed the restricted/full-sync mode (a fallback boundary).
            let modeChanged = restricted != previousRestricted
            previousRestricted = restricted
            if step % Self.independentCheckInterval == 0 || step == steps - 1 || modeChanged,
               let difference = firstDifference(rig.hinted, NSTextStorage(attributedString: rendered.text)) {
                Issue.record("seed=0x\(String(seed, radix: 16)) step=\(step) roll=\(roll): hinted storage differs from the rendered text: \(difference)")
                return
            }
            #expect(rig.full.string == rendered.text.string, "seed=0x\(String(seed, radix: 16)) step=\(step): text splice diverged")
        }
        #expect(rig.restrictedApplies > steps / 4, "The dirty-range path must actually be exercised: \(rig.restrictedApplies)/\(steps)")
        print("DIRTY_RANGE_ORACLE seed=0x\(String(seed, radix: 16)) steps=\(steps) restricted=\(rig.restrictedApplies)")
    }

    @Test("hinted sync equals full sync on a mixed document", arguments: [UInt64(0x51DE_C0DE), 0xBADC_0FFE_E0DD_F00D, 0x0123_4567_89AB_CDEF])
    func mixedOracle(seed: UInt64) async throws {
        try await runOracle(source: mixedFixture, documentURL: fixtureDirectory.appendingPathComponent("mixed.md"), seed: seed, steps: 400)
    }

    @Test("hinted sync equals full sync on the large fixture")
    func largeOracle() async throws {
        try await runOracle(source: LargeDocumentFixture.markdown(), documentURL: LargeDocumentFixture.documentURL, seed: 0x7A11_5EED, steps: 40)
    }

    @Test("a character typed mid-paragraph yields a small dirty range")
    func typingDirtiesOnlyTheParagraph() throws {
        let source = LargeDocumentFixture.markdown()
        let rig = OracleRig(source, documentURL: LargeDocumentFixture.documentURL)
        let paragraph = (source as NSString).range(of: "Paragraph 600 carries")
        try #require(paragraph.location != NSNotFound)
        rig.selection = NSRange(location: NSMaxRange(paragraph) + 20, length: 0)
        rig.render()
        rig.replace(rig.selection, with: "x")
        let (rendered, restricted) = rig.render()
        let dirty = try #require(rendered.attributeDirtyRange)
        #expect(restricted)
        #expect(dirty.range.length < 1_000, "dirty=\(dirty.range) of \(rendered.text.length)")
        #expect(firstDifference(rig.hinted, rig.full) == nil)
        #expect(firstDifference(rig.hinted, NSTextStorage(attributedString: rendered.text)) == nil)
    }

    @Test("an opening fence dirties the rest of the document")
    func openingFenceDirtiesToTheEnd() throws {
        let source = LargeDocumentFixture.markdown()
        let rig = OracleRig(source, documentURL: LargeDocumentFixture.documentURL)
        // After the last fenced block, so the new fence stays unclosed to the end.
        let paragraph = (source as NSString).range(of: "Paragraph 1150 carries")
        try #require(paragraph.location != NSNotFound)
        rig.selection = NSRange(location: paragraph.location, length: 0)
        rig.render()
        rig.replace(rig.selection, with: "```\n")
        // The storage may still take the full walk here: re-styling the rest of the
        // document changes more lines than the direct splice handles.
        let (rendered, _) = rig.render()
        let dirty = try #require(rendered.attributeDirtyRange)
        #expect(dirty.range.location > rendered.text.length / 2, "dirty=\(dirty.range) of \(rendered.text.length)")
        #expect(NSMaxRange(dirty.range) == rendered.text.length, "dirty=\(dirty.range) of \(rendered.text.length)")
        #expect(firstDifference(rig.hinted, rig.full) == nil)
        #expect(firstDifference(rig.hinted, NSTextStorage(attributedString: rendered.text)) == nil)
    }

    @Test("an edit made outside the render path forces a full sync")
    func externalEditFallsBack() throws {
        let rig = OracleRig("Plain **bold** text\n\nSecond paragraph\n", documentURL: nil)
        rig.render()
        rig.hinted.addAttribute(.foregroundColor, value: NSColor.systemPink, range: NSRange(location: 20, length: 6))
        rig.replace(NSRange(location: 0, length: 0), with: "x")
        let (rendered, restricted) = rig.render()
        #expect(rendered.attributeDirtyRange != nil)
        #expect(!restricted)
        #expect(firstDifference(rig.hinted, rig.full) == nil)
        #expect(firstDifference(rig.hinted, NSTextStorage(attributedString: rendered.text)) == nil)
        rig.replace(rig.selection, with: "y")
        #expect(rig.render().restricted, "The chain resumes once the storage holds a known render again")
    }

    @Test("a storage that skipped a render forces a full sync")
    func skippedRenderFallsBack() throws {
        let rig = OracleRig("One\n\nTwo **bold**\n", documentURL: nil)
        rig.render()
        let other = NSTextStorage()
        rig.replace(NSRange(location: 0, length: 0), with: "a")
        other.applyIncrementally(rig.render().render)
        rig.replace(NSRange(location: 0, length: 0), with: "b")
        // A render nobody applies becomes the base of the next one.
        _ = rig.presentation.render(analysis: MarkdownAnalysis(source: rig.source), selection: rig.selection, documentURL: nil, revealAll: false, onReplaceSource: { _, _ in })
        rig.replace(NSRange(location: 0, length: 0), with: "c")
        let last = rig.presentation.render(analysis: MarkdownAnalysis(source: rig.source), selection: rig.selection, documentURL: nil, revealAll: false, onReplaceSource: { _, _ in })
        #expect(last.attributeDirtyRange != nil)
        #expect(!other.applyIncrementally(last), "`other` never received the base render")
        #expect(firstDifference(other, last.text) == nil)
    }
}
