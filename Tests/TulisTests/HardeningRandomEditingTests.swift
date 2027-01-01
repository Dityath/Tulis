import AppKit
import Testing
import TulisCore
@testable import Tulis

/// Operation families that reproduce known audit issues. An open one runs on its own as a known issue until its fix
/// lands; then remove it from `HardeningRandomEditingTests.openIssues`, which also adds it to the regular run.
enum HardeningRandomIssue: String, CaseIterable, Sendable {
    /// Fences and image references typed key by key. While disabled, any step that forms a code block is undone.
    case h01TypedBlocks
    /// Underline and Align Center on a selection.
    case h02AttributeCommands
    /// A text drop outside the table while a cell has unsaved typing, followed by more cell typing.
    case h03OutsideEditDuringCell
    /// Forward delete.
    case h04ForwardDelete
    /// Tab and Shift+Tab.
    case h05ListIndent
    /// A task item with a formatted continuation line in the starting text.
    case h06ContinuationLines
    /// Input-method compositions, clearing marked text, and Replace during a composition.
    case h07Composition
    /// Backticks and pipes typed into table cells.
    case h08CellSyntax
    /// CRLF line endings in the starting text.
    case h10CRLF
}

/// SplitMix64, so a seed gives the same numbers on every machine. Up and Down still depend on the text layout.
struct HardeningRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func below(_ bound: Int) -> Int {
        bound <= 1 ? 0 : Int(next() % UInt64(bound))
    }

    mutating func pick<Element>(_ items: [Element]) -> Element {
        items[below(items.count)]
    }
}

private enum HardeningArrow: String, CaseIterable {
    case left, right, up, down

    var selector: Selector {
        switch self {
        case .left: #selector(NSResponder.moveLeft(_:))
        case .right: #selector(NSResponder.moveRight(_:))
        case .up: #selector(NSResponder.moveUp(_:))
        case .down: #selector(NSResponder.moveDown(_:))
        }
    }
}

private enum HardeningRandomOperation: CustomStringConvertible {
    case type(String)
    case newline
    case backspace
    case move(HardeningArrow)
    case click(Int)
    case select(NSRange)
    case cell(table: Int, row: Int, column: Int, text: String)
    case undo
    case typedBlock(String)
    case underline(NSRange)
    case alignCenter(NSRange)
    case outsideEditDuringCell(table: Int, row: Int, column: Int, text: String, insertion: String, at: Int)
    case forwardDelete
    case indent
    case outdent
    case compose(reading: String, commit: String)
    case clearMarkedTextThenBackspace
    case replaceDuringComposition

    var description: String {
        switch self {
        case .type(let text): "type(\(text.debugDescription))"
        case .newline: "enter"
        case .backspace: "backspace"
        case .move(let arrow): "arrow(\(arrow.rawValue))"
        case .click(let location): "click(display: \(location))"
        case .select(let range): "select(display: \(range))"
        case .cell(let table, let row, let column, let text): "cell(table at \(table), row \(row), column \(column), type \(text.debugDescription))"
        case .undo: "undo"
        case .typedBlock(let text): "typeKeys(\(text.debugDescription))"
        case .underline(let range): "underline(display: \(range))"
        case .alignCenter(let range): "alignCenter(display: \(range))"
        case .outsideEditDuringCell(let table, let row, let column, let text, let insertion, let at):
            "cellWithOutsideDrop(table at \(table), row \(row), column \(column), type \(text.debugDescription), drop \(insertion.debugDescription) at display \(at))"
        case .forwardDelete: "forwardDelete"
        case .indent: "tab"
        case .outdent: "shiftTab"
        case .compose(let reading, let commit): "compose(\(reading.debugDescription) -> \(commit.debugDescription))"
        case .clearMarkedTextThenBackspace: "clearMarkedTextThenBackspace"
        case .replaceDuringComposition: "replaceDuringComposition"
        }
    }

    var isUndo: Bool {
        if case .undo = self { return true }
        return false
    }

    var mustKeepSource: Bool {
        switch self {
        case .move, .click, .select, .underline, .alignCenter: true
        default: false
        }
    }
}

@MainActor
private struct HardeningRandomSession {
    private enum Kind {
        case type, newline, backspace, move, click, select, cell, undo
        case typedBlock, attribute, outsideEditDuringCell, forwardDelete, indent, compose, clearMarkedText, replaceDuringComposition
    }

    private static let alphabet = ["a", "b", "c", "d", " ", " ", "`", "(", ")", "[", "]", "*", "-"]
    private static let typedBlocks = ["```", "```swift", "~~~", "![a](b.png)"]
    private static let compositions = [("にほん", "日本"), ("´", "é"), ("かな", "かな")]

    let editor: HardeningEditor
    let issues: Set<HardeningRandomIssue>
    var random: HardeningRandom

    private var menu: [Kind] {
        var kinds: [Kind] = Array(repeating: .type, count: 10)
        kinds += Array(repeating: .newline, count: 2)
        kinds += Array(repeating: .backspace, count: 3)
        kinds += Array(repeating: .move, count: 3)
        kinds += Array(repeating: .click, count: 2)
        kinds += [.select, .cell, .cell, .undo]
        if issues.contains(.h01TypedBlocks) { kinds.append(.typedBlock) }
        if issues.contains(.h02AttributeCommands) { kinds.append(.attribute) }
        if issues.contains(.h03OutsideEditDuringCell) { kinds.append(.outsideEditDuringCell) }
        if issues.contains(.h04ForwardDelete) { kinds += [.forwardDelete, .forwardDelete] }
        if issues.contains(.h05ListIndent) { kinds.append(.indent) }
        if issues.contains(.h07Composition) { kinds += [.compose, .clearMarkedText, .replaceDuringComposition] }
        return kinds
    }

    private var displayLength: Int { editor.view.string.utf16.count }

    private var cellAlphabet: [String] {
        ["a", "b", "c", " "] + (issues.contains(.h08CellSyntax) ? ["`", "|"] : [])
    }

    private func cellTargets() -> [(location: Int, rows: Int, columns: Int)] {
        let source = editor.source as NSString
        return MarkdownAnalysis(source: editor.source).tables.compactMap { info -> (location: Int, rows: Int, columns: Int)? in
            guard NSMaxRange(info.range) <= source.length,
                  let table = MarkdownTable(source: source.substring(with: info.range)) else { return nil }
            return (info.range.location, table.rows.count, table.headers.count)
        }
    }

    private mutating func word() -> String {
        let letters = cellAlphabet
        let count = random.below(4) + 1
        var result = ""
        for _ in 0..<count { result += random.pick(letters) }
        return result
    }

    private mutating func displayRange() -> NSRange {
        let length = displayLength
        let start = random.below(length + 1)
        let span = random.below(min(12, length - start) + 1)
        return NSRange(location: start, length: span)
    }

    mutating func nextOperation() -> HardeningRandomOperation {
        let kinds = menu
        let length = displayLength
        switch random.pick(kinds) {
        case .type: return .type(random.pick(Self.alphabet))
        case .newline: return .newline
        case .backspace: return .backspace
        case .move: return .move(random.pick(HardeningArrow.allCases))
        case .click: return .click(random.below(length + 1))
        case .select: return .select(displayRange())
        case .undo: return .undo
        case .cell, .outsideEditDuringCell:
            let targets = cellTargets()
            guard !targets.isEmpty else { return .type(random.pick(Self.alphabet)) }
            let target = random.pick(targets)
            let row = random.below(target.rows + 1)
            let column = random.below(target.columns)
            let text = word()
            if issues.contains(.h03OutsideEditDuringCell), random.below(2) == 0 {
                let insertion = word()
                return .outsideEditDuringCell(table: target.location, row: row, column: column, text: text,
                                              insertion: insertion, at: random.below(length + 1))
            }
            return .cell(table: target.location, row: row, column: column, text: text)
        case .typedBlock: return .typedBlock(random.pick(Self.typedBlocks))
        case .attribute: return random.below(2) == 0 ? .underline(displayRange()) : .alignCenter(displayRange())
        case .forwardDelete: return .forwardDelete
        case .indent: return random.below(2) == 0 ? .indent : .outdent
        case .compose:
            let (reading, commit) = random.pick(Self.compositions)
            return .compose(reading: reading, commit: commit)
        case .clearMarkedText: return .clearMarkedTextThenBackspace
        case .replaceDuringComposition: return .replaceDuringComposition
        }
    }

    func perform(_ operation: HardeningRandomOperation) {
        let h = editor
        let none = HardeningEditor.noReplacement
        switch operation {
        case .undo:
            if h.undoManager.canUndo { h.undoManager.undo() }
        case .type(let text): h.event { h.insert(text) }
        case .newline: h.event { h.command(#selector(NSResponder.insertNewline(_:))) }
        case .backspace: h.event { h.command(#selector(NSResponder.deleteBackward(_:))) }
        case .move(let arrow): h.event { h.command(arrow.selector) }
        case .click(let location): h.event { h.view.setSelectedRange(NSRange(location: location, length: 0)) }
        case .select(let range): h.event { h.view.setSelectedRange(range) }
        case .cell(let table, let row, let column, let text):
            h.event {
                h.view.beginTableCellEditing(sourceLocation: table, row: row, column: column)
                guard let cell = h.view.activeTableCell else { return }
                h.typeAtEnd(of: cell, text)
                h.view.finishTableCellEditing()
            }
        case .typedBlock(let text): h.event { h.type(text) }
        case .underline(let range):
            h.event {
                h.view.setSelectedRange(range)
                h.view.underline(nil)
            }
        case .alignCenter(let range):
            h.event {
                h.view.setSelectedRange(range)
                h.view.alignCenter(nil)
            }
        case .outsideEditDuringCell(let table, let row, let column, let text, let insertion, let at):
            h.event {
                h.view.beginTableCellEditing(sourceLocation: table, row: row, column: column)
                guard let cell = h.view.activeTableCell else { return }
                h.typeAtEnd(of: cell, text)
                _ = h.view.shouldChangeText(in: NSRange(location: min(at, h.view.string.utf16.count), length: 0), replacementString: insertion)
                if let open = h.view.activeTableCell { h.typeAtEnd(of: open, text) }
                h.view.finishTableCellEditing()
            }
        case .forwardDelete: h.event { h.command(#selector(NSResponder.deleteForward(_:))) }
        case .indent: h.event { h.command(#selector(NSResponder.insertTab(_:))) }
        case .outdent: h.event { h.command(#selector(NSResponder.insertBacktab(_:))) }
        case .compose(let reading, let commit):
            h.event {
                h.view.setMarkedText(reading, selectedRange: NSRange(location: reading.utf16.count, length: 0), replacementRange: none)
                h.view.insertText(commit, replacementRange: none)
            }
        case .clearMarkedTextThenBackspace:
            h.event {
                h.view.setMarkedText("k", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
                h.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: none)
                h.command(#selector(NSResponder.deleteBackward(_:)))
            }
        case .replaceDuringComposition:
            h.event {
                h.view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
                h.coordinator.beginFindReplacement()
                h.coordinator.endFindReplacement()
                h.view.unmarkText()
            }
        }
    }
}

@MainActor
@Suite("Hardening: random editing through the editor", .serialized)
struct HardeningRandomEditingTests {
    /// Issues that this test detects and whose fix has not landed yet. The other families always take part: their bugs
    /// keep source, screen and history consistent, so only the dedicated tests can see them.
    nonisolated static let openIssues: [HardeningRandomIssue] = []
    nonisolated static let seeds: [UInt64] = [1, 2027, 0x7475_6C69_73]
    static let operationCount = 300

    static func startText(for issues: Set<HardeningRandomIssue>) -> String {
        var text = "# Notes\n\nSome **bold** and *soft* words with a [link](https://example.com).\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\n- one\n- two\n\nEnd of note."
        if issues.contains(.h06ContinuationLines) { text += "\n\n- [ ] task\n  **bold** tail" }
        if issues.contains(.h10CRLF) { text = text.replacingOccurrences(of: "\n", with: "\r\n") }
        return text
    }

    @Test("Random editing keeps screen, source and binding consistent, and Undo returns to earlier states", arguments: seeds)
    func randomEditingStaysConsistent(seed: UInt64) throws {
        let fixed = Set(HardeningRandomIssue.allCases).subtracting(Self.openIssues)
        let problem = try firstProblem(seed: seed, issues: fixed)
        #expect(problem == nil)
    }

    @Test("Random editing that includes an open issue still finds it", arguments: openIssues)
    func randomEditingFindsOpenIssue(_ issue: HardeningRandomIssue) throws {
        let fixed = Set(HardeningRandomIssue.allCases).subtracting(Self.openIssues)
        var problem: String?
        for seed in Self.seeds + Array(10..<20) where problem == nil {
            problem = try firstProblem(seed: seed, issues: fixed.union([issue]))
        }
        withKnownIssue(Comment(rawValue: issue.rawValue)) {
            #expect(problem == nil)
        }
    }

    /// Runs one random session and describes the first broken rule, or returns nil.
    private func firstProblem(seed: UInt64, issues: Set<HardeningRandomIssue>) throws -> String? {
        let start = Self.startText(for: issues)
        let h = try HardeningEditor(start)
        h.undoManager.groupsByEvent = true
        h.event {}
        var session = HardeningRandomSession(editor: h, issues: issues, random: HardeningRandom(seed: seed))
        var trace: [String] = []
        // The source before each step that changed it. Undo may join typing steps, but only ever returns to one of these.
        var earlier: [String] = []

        func report(_ problem: String) -> String {
            let enabled = issues.map(\.rawValue).sorted().joined(separator: ", ")
            return "\(problem)\nseed \(seed), enabled issues [\(enabled)]\n\(h.state)\nlast operations:\n\(trace.suffix(12).joined(separator: "\n"))"
        }
        func inconsistency() -> String? {
            if h.source != h.box.value { return "the coordinator source and the binding differ" }
            if h.source.contains("\u{FFFC}") { return "an attachment character reached the source" }
            if h.coordinator.isMarkedTextActive { return "a composition is still active" }
            guard let projection = h.coordinator.projection else { return "there is no projection" }
            if projection.analysis.source != h.source { return "the projection was made from another source" }
            if h.view.string != projection.string { return "the screen does not show the projection" }
            return nil
        }
        func undoOnce() -> String? {
            let before = h.source
            h.undoManager.undo()
            if h.source == before { return "Undo changed nothing" }
            while let state = earlier.popLast() { if state == h.source { return nil } }
            return "Undo led to a state that never existed"
        }

        for index in 0..<Self.operationCount {
            let operation = session.nextOperation()
            trace.append("\(index): \(operation)")
            if operation.isUndo {
                if h.undoManager.canUndo, let problem = undoOnce() { return report(problem) }
                if let problem = inconsistency() { return report(problem) }
                continue
            }
            let before = h.source
            let selection = h.coordinator.sourceSelection
            // The text view hands out its live text, so this copies what is shown before the operation.
            let shown = NSString(string: String(decoding: Array(h.view.string.utf16), as: UTF16.self))
            let caret = h.view.selectedRange()
            // Asked before the key, because a key can close the code block that it is typed into.
            let isLiteral = h.coordinator.takesLiteralInput(at: selection)
            session.perform(operation)
            if let problem = inconsistency() { return report(problem) }
            if operation.mustKeepSource, h.source != before { return report("a step that edits nothing changed the source") }
            if h.source != before { earlier.append(before) }

            switch operation {
            case .type(let text) where selection.length == 0 && (isLiteral || h.coordinator.editingBlockRange == nil):
                let plain = NSRange(location: selection.location + text.utf16.count, length: 0)
                let typed = (isLiteral ? nil : MarkdownEditing.typedText(text, source: before, selection: selection))
                    ?? EditTransaction(edits: [TextEdit(range: selection, replacement: text)], selection: plain)
                let expected = typed.apply(to: before)
                if h.source != expected?.source { return report("typing changed something else") }
                let analysis = MarkdownAnalysis(source: h.source)
                let target = expected?.selection.location ?? 0
                let formedBlock = !analysis.codeBlocks.isEmpty
                    || analysis.tables.contains { $0.range.location < target && target < NSMaxRange($0.range) }
                if !formedBlock || issues.contains(.h01TypedBlocks), h.coordinator.sourceSelection != expected?.selection {
                    return report("typing moved the caret to \(h.coordinator.sourceSelection), expected \(String(describing: expected?.selection))")
                }
            case .typedBlock(let keys) where selection.length == 0 && MarkdownAnalysis(source: before).codeBlocks.isEmpty:
                var expected: (source: String, selection: NSRange) = (before, selection)
                for key in keys {
                    let plain = EditTransaction(edits: [TextEdit(range: expected.selection, replacement: String(key))],
                                                selection: NSRange(location: expected.selection.location + 1, length: 0))
                    let typed = MarkdownEditing.typedText(String(key), source: expected.source, selection: expected.selection) ?? plain
                    guard let result = typed.apply(to: expected.source) else { return report("the expected typing does not apply") }
                    expected = result
                }
                if h.source != expected.source { return report("typing a block produced another text than its keys") }
            case .forwardDelete where caret.length == 0 && caret.location < shown.length:
                var next = shown.rangeOfComposedCharacterSequence(at: caret.location)
                // NSString counts the two halves of a CRLF line break separately, but one key removes both.
                for start in [caret.location, caret.location - 1] where start >= 0 && start + 2 <= shown.length {
                    let pair = NSRange(location: start, length: 2)
                    if shown.substring(with: pair) == "\r\n" { next = pair }
                }
                // Attachments stand for whole blocks, and the spaces of a list prefix differ from the source.
                guard !["\u{FFFC}", " "].contains(shown.substring(with: next)) else { break }
                if before.utf16.count - h.source.utf16.count != next.length {
                    return report("forward delete removed \(before.utf16.count - h.source.utf16.count) units instead of \(next.length)")
                }
            default: break
            }

            // Keeps H01 out of the mix until it is enabled: a new code block folds text while it is being typed.
            if !issues.contains(.h01TypedBlocks), h.source != before, !MarkdownAnalysis(source: h.source).codeBlocks.isEmpty {
                trace.append("\(index): undone because it formed a code block (H01)")
                while !MarkdownAnalysis(source: h.source).codeBlocks.isEmpty, h.undoManager.canUndo {
                    if let problem = undoOnce() { return report(problem) }
                }
            }
        }

        while h.undoManager.canUndo {
            if let problem = undoOnce() ?? inconsistency() { return report("while undoing everything: \(problem)") }
        }
        return h.source == start ? nil : report("undoing everything did not restore the starting text")
    }
}
