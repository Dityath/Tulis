import AppKit
import Testing
import TulisCore
@testable import Tulis

/// Operation families that reproduce known audit issues. The random editing test leaves
/// them out by default; add one to `HardeningRandomEditingTests.enabledIssues` once its fix lands.
enum HardeningRandomIssue: String, CaseIterable, Sendable {
    /// Fences and image references typed key by key. While disabled, any step that forms a ``` run is undone.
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

/// SplitMix64, so a seed replays the same operations on every machine and Swift version.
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
        case .type(let text): h.step { h.insert(text) }
        case .newline: h.step { h.command(#selector(NSResponder.insertNewline(_:))) }
        case .backspace: h.step { h.command(#selector(NSResponder.deleteBackward(_:))) }
        case .move(let arrow): h.step { h.command(arrow.selector) }
        case .click(let location): h.step { h.view.setSelectedRange(NSRange(location: location, length: 0)) }
        case .select(let range): h.step { h.view.setSelectedRange(range) }
        case .cell(let table, let row, let column, let text):
            h.step {
                h.view.beginTableCellEditing(sourceLocation: table, row: row, column: column)
                guard let cell = h.view.activeTableCell else { return }
                h.typeAtEnd(of: cell, text)
                h.view.finishTableCellEditing()
            }
        case .typedBlock(let text): h.step { h.type(text) }
        case .underline(let range):
            h.step {
                h.view.setSelectedRange(range)
                h.view.underline(nil)
            }
        case .alignCenter(let range):
            h.step {
                h.view.setSelectedRange(range)
                h.view.alignCenter(nil)
            }
        case .outsideEditDuringCell(let table, let row, let column, let text, let insertion, let at):
            h.step {
                h.view.beginTableCellEditing(sourceLocation: table, row: row, column: column)
                guard let cell = h.view.activeTableCell else { return }
                h.typeAtEnd(of: cell, text)
                _ = h.coordinator.textView(h.view, shouldChangeTextIn: NSRange(location: min(at, h.view.string.utf16.count), length: 0),
                                           replacementString: insertion)
                if let open = h.view.activeTableCell { h.typeAtEnd(of: open, text) }
                h.view.finishTableCellEditing()
            }
        case .forwardDelete: h.step { h.command(#selector(NSResponder.deleteForward(_:))) }
        case .indent: h.step { h.command(#selector(NSResponder.insertTab(_:))) }
        case .outdent: h.step { h.command(#selector(NSResponder.insertBacktab(_:))) }
        case .compose(let reading, let commit):
            h.step {
                h.view.setMarkedText(reading, selectedRange: NSRange(location: reading.utf16.count, length: 0), replacementRange: none)
                h.view.insertText(commit, replacementRange: none)
            }
        case .clearMarkedTextThenBackspace:
            h.step {
                h.view.setMarkedText("k", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
                h.view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: none)
                h.command(#selector(NSResponder.deleteBackward(_:)))
            }
        case .replaceDuringComposition:
            h.step {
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
    static let enabledIssues: Set<HardeningRandomIssue> = []
    static let operationCount = 300

    static func startText(for issues: Set<HardeningRandomIssue>) -> String {
        var text = "# Notes\n\nSome **bold** and *soft* words with a [link](https://example.com).\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\n- one\n- two\n\nEnd of note."
        if issues.contains(.h06ContinuationLines) { text += "\n\n- [ ] task\n  **bold** tail" }
        if issues.contains(.h10CRLF) { text = text.replacingOccurrences(of: "\n", with: "\r\n") }
        return text
    }

    @Test("Random editing keeps the source equal to the binding, and undoing everything restores the start",
          arguments: [UInt64(1), 2027, 0x7475_6C69_73])
    func randomEditingStaysConsistent(seed: UInt64) throws {
        let issues = Self.enabledIssues
        let start = Self.startText(for: issues)
        let h = try HardeningEditor(start)
        h.undoManager.groupsByEvent = false
        var session = HardeningRandomSession(editor: h, issues: issues, random: HardeningRandom(seed: seed))
        var trace: [String] = []
        func report(_ problem: String) -> Comment {
            let enabled = issues.map(\.rawValue).sorted().joined(separator: ", ")
            return "\(problem)\nseed \(seed), enabled issues [\(enabled)]\n\(h.state)\noperations:\n\(trace.joined(separator: "\n"))"
        }

        for index in 0..<Self.operationCount {
            let operation = session.nextOperation()
            trace.append("\(index): \(operation)")
            let before = h.source
            session.perform(operation)
            guard h.source == h.box.value else {
                Issue.record(report("the coordinator source and the binding differ"))
                return
            }
            guard !h.source.contains("\u{FFFC}") else {
                Issue.record(report("an attachment character reached the source"))
                return
            }
            // Keeps H01 out of the mix until it is enabled: an unclosed fence folds the rest of the note.
            if !issues.contains(.h01TypedBlocks), !operation.isUndo, h.source != before, h.source.contains("```") {
                h.undoManager.undo()
                trace.append("\(index): undone because it formed a code fence (H01)")
                guard h.source == before, h.box.value == before else {
                    Issue.record(report("undoing the step that formed a fence did not restore the source"))
                    return
                }
            }
        }

        var undoCount = 0
        while h.undoManager.canUndo, undoCount < Self.operationCount * 4 {
            h.undoManager.undo()
            undoCount += 1
        }
        #expect(h.source == start, report("undoing everything did not restore the starting text"))
        #expect(h.box.value == start, report("undoing everything did not restore the binding"))
    }
}
