import AppKit
import SwiftUI
import Testing
import TulisCore
@testable import Tulis

@MainActor
private final class GapBox {
    var value: String
    init(_ value: String) { self.value = value }
    var binding: Binding<String> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@MainActor
private struct GapHarness {
    let box: GapBox
    let view: EditorTextView
    let coordinator: MarkdownEditor.Coordinator
    let window: NSWindow

    init(_ source: String, documentURL: URL? = nil, target: EditorCommandTarget? = nil, caret: NSRange? = nil) {
        _ = NSApplication.shared
        box = GapBox(source)
        view = EditorTextView(usingTextLayoutManager: true)
        view.isRichText = true
        view.allowsUndo = true
        coordinator = MarkdownEditor.Coordinator(text: box.binding, documentURL: documentURL, commandTarget: target)
        view.handler = coordinator
        view.delegate = coordinator
        coordinator.attach(view)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView?.addSubview(view)
        TestWindowRetainer.retain(window)
        coordinator.refresh(preserving: caret ?? NSRange(location: (source as NSString).length, length: 0))
    }

    func range(_ text: String) -> NSRange { (view.string as NSString).range(of: text) }

    func tableAttachments() -> [MarkdownTableAttachment] {
        guard let storage = view.textStorage else { return [] }
        var found: [MarkdownTableAttachment] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let table = value as? MarkdownTableAttachment { found.append(table) }
        }
        return found
    }
}

/// Polls (yielding to the main queue) until the condition holds or the deadline passes.
@MainActor
private func waitUntil(timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() && ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private func makePNG() -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    return rep.representation(using: .png, properties: [:])!
}

@Suite("Editor acceptance gaps", .serialized)
@MainActor
struct EditorAcceptanceGapTests {
    // MARK: 1. Hide / reveal

    @Test func inlineDelimitersHideOutsideAndRevealInsideWithoutTouchingSourceOrUndo() {
        let source = "**bold** text\n\nelsewhere"
        let h = GapHarness(source)
        h.view.setSelectedRange(NSRange(location: h.range("elsewhere").location + 2, length: 0))
        #expect(!h.view.string.contains("**"))
        h.view.setSelectedRange(NSRange(location: h.range("bold").location + 1, length: 0))
        #expect(h.view.string.contains("**bold**"))
        h.view.setSelectedRange(NSRange(location: h.range("elsewhere").location + 2, length: 0))
        #expect(!h.view.string.contains("**"))
        #expect(h.box.value == source)
        #expect(h.view.undoManager?.canUndo == false)
    }

    @Test func headingMarkerHidesOutsideAndRevealsInside() {
        let source = "# Heading\n\nelsewhere"
        let h = GapHarness(source)
        h.view.setSelectedRange(NSRange(location: h.range("elsewhere").location + 2, length: 0))
        #expect(!h.view.string.contains("#"))
        h.view.setSelectedRange(NSRange(location: h.range("Heading").location + 2, length: 0))
        #expect(h.view.string.contains("# Heading"))
        h.view.setSelectedRange(NSRange(location: h.view.string.utf16.count, length: 0))
        #expect(!h.view.string.contains("#"))
        #expect(h.box.value == source)
        #expect(h.view.undoManager?.canUndo == false)
    }

    // MARK: 2. Copy with hidden delimiters

    @Test func copySpanningHiddenBoldReturnsDelimitersWithoutSelectAll() {
        let h = GapHarness("**bold** text\n\nelsewhere")
        h.view.setSelectedRange(NSRange(location: h.range("elsewhere").location + 2, length: 0))
        let end = NSMaxRange(h.range("text"))
        #expect(h.range("bold").location == 0)
        h.view.setSelectedRange(NSRange(location: 0, length: end))
        #expect(h.coordinator.copySelection() == "**bold** text")
    }

    @Test func copyFromInsideBoldToEndOfTextIncludesTrailingDelimiter() {
        let h = GapHarness("**bold** text\n\nelsewhere")
        h.view.setSelectedRange(NSRange(location: h.range("elsewhere").location + 2, length: 0))
        let end = NSMaxRange(h.range("text"))
        h.view.setSelectedRange(NSRange(location: 1, length: end - 1))
        #expect(h.coordinator.copySelection() == "old** text")
    }

    // MARK: 3. Find reveal

    @Test func findVisibleRevealsDelimitersAndClosingRestoresHidingAndSelection() {
        let h = GapHarness("**bold** text\n\nelsewhere")
        h.view.setSelectedRange(h.range("else"))
        #expect(!h.view.string.contains("**"))
        #expect(h.coordinator.copySelection() == "else")
        h.coordinator.setFindVisible(true)
        #expect(h.view.string.contains("**bold**"))
        #expect(h.coordinator.copySelection() == "else")
        h.coordinator.setFindVisible(false)
        #expect(!h.view.string.contains("**"))
        #expect(h.coordinator.copySelection() == "else")
        #expect(h.box.value == "**bold** text\n\nelsewhere")
    }

    // MARK: 4. Replace all single undo

    @Test func pluralShouldChangeTextInRangesAppliesAllEditsAsOneUndo() throws {
        let source = "alpha beta gamma"
        let h = GapHarness(source)
        let undo = try #require(h.view.undoManager)
        undo.groupsByEvent = false
        let ranges = [NSValue(range: h.range("alpha")), NSValue(range: h.range("gamma"))]
        undo.beginUndoGrouping()
        let allowed = h.coordinator.textView(h.view, shouldChangeTextInRanges: ranges, replacementStrings: ["A", "G"])
        undo.endUndoGrouping()
        #expect(allowed == false)
        #expect(h.box.value == "A beta G")
        undo.undo()
        #expect(h.box.value == source)
        #expect(!undo.canUndo)
        undo.redo()
        #expect(h.box.value == "A beta G")
    }

    // MARK: 5. Menus

    @Test func commandTargetIsWiredAndTracksActiveAndSelection() async {
        let target = EditorCommandTarget()
        let h = GapHarness("hello world", target: target)
        #expect(target.coordinator === h.coordinator)
        #expect(await waitUntil { target.isActive })
        #expect(!target.hasSelection)
        h.view.setSelectedRange(h.range("world"))
        #expect(await waitUntil { target.hasSelection })
        h.view.setSelectedRange(NSRange(location: 2, length: 0))
        #expect(await waitUntil { !target.hasSelection })
    }

    @Test func commandTargetBindAfterCreationWiresCoordinator() async {
        let target = EditorCommandTarget()
        let h = GapHarness("hello")
        #expect(target.coordinator == nil)
        h.coordinator.bind(commandTarget: target)
        #expect(target.coordinator === h.coordinator)
        #expect(await waitUntil { target.isActive })
    }

    @Test func commandTargetPerformMatchesShortcutBehavior() {
        let target = EditorCommandTarget()
        let h = GapHarness("hello world", target: target)
        h.view.setSelectedRange(h.range("world"))
        target.perform(.bold)
        #expect(h.box.value == "hello **world**")

        let viaKey = GapHarness("hello world")
        viaKey.view.setSelectedRange(viaKey.range("world"))
        viaKey.view.toggleBold(nil)
        #expect(viaKey.box.value == h.box.value)
    }

    @Test func commandTargetItalicLinkHeadingAndParagraph() {
        let italicTarget = EditorCommandTarget()
        let italic = GapHarness("hello world", target: italicTarget)
        italic.view.setSelectedRange(italic.range("world"))
        italicTarget.perform(.italic)
        #expect(italic.box.value == "hello *world*")

        let linkTarget = EditorCommandTarget()
        let link = GapHarness("hello world", target: linkTarget)
        link.view.setSelectedRange(link.range("world"))
        linkTarget.perform(.link)
        #expect(link.box.value == "hello [world](url)")

        let headingTarget = EditorCommandTarget()
        let heading = GapHarness("title\n\nbody", target: headingTarget)
        heading.view.setSelectedRange(NSRange(location: 2, length: 0))
        headingTarget.perform(.heading(2))
        #expect(heading.box.value == "## title\n\nbody")
        headingTarget.perform(.paragraph)
        #expect(heading.box.value == "title\n\nbody")
    }

    @Test func commandTargetWithoutCoordinatorDoesNothing() {
        let target = EditorCommandTarget()
        target.perform(.bold)
        #expect(target.coordinator == nil)
    }

    // MARK: 6. Image import

    @Test func importImageWritesAssetInsertsReferenceAndUndoKeepsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("note.md")
        let h = GapHarness("hello", documentURL: document)
        h.coordinator.importImage(makePNG(), ext: "png", at: NSRange(location: 5, length: 0))

        let assets = folder.appendingPathComponent("note.assets", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: assets.path)
        #expect(files.count == 1)
        #expect(h.box.value.hasPrefix("hello!["))
        let match = try #require(h.box.value.range(of: #"\]\((.+)\)"#, options: .regularExpression))
        let destination = String(h.box.value[match]).dropFirst(2).dropLast()
        let resolved = try #require(MarkdownAssetStore().resolveImagePath(String(destination), documentURL: document))
        #expect(FileManager.default.fileExists(atPath: resolved.path))
        #expect(resolved.deletingLastPathComponent().lastPathComponent == "note.assets")

        h.view.undoManager?.undo()
        #expect(h.box.value == "hello")
        #expect(FileManager.default.fileExists(atPath: resolved.path))
    }

    @Test func importImageWithInvalidDataLeavesSourceAndCreatesNoFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("note.md")
        let h = GapHarness("hello", documentURL: document)
        // The failure path shows a modal NSAlert; dismiss it as soon as the modal session starts.
        let dismiss = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { if NSApp.modalWindow != nil { NSApp.abortModal() } }
        }
        RunLoop.main.add(dismiss, forMode: .common)
        defer { dismiss.invalidate() }
        let garbage = Data((0..<64).map { _ in UInt8.random(in: 0...255) })
        h.coordinator.importImage(garbage, ext: "png", at: NSRange(location: 5, length: 0))
        #expect(h.box.value == "hello")
        let assets = folder.appendingPathComponent("note.assets", isDirectory: true)
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []
        #expect(contents.isEmpty)
        #expect(h.view.undoManager?.canUndo == false)
    }

    // MARK: 7. Code highlighting

    @Test func swiftFenceColorsKeywordAndOtherFencesStayMonospacedWithoutKeywordColor() throws {
        let source = "```swift\nlet value = 1\n```\n\n```unknownlang\nlet value = 1\n```\n\n```\nlet value = 1\n```\n\nbody text"
        let h = GapHarness(source)
        let storage = try #require(h.view.textStorage)
        let display = h.view.string as NSString
        let lets = (0..<display.length).filter { display.substring(from: $0).hasPrefix("let") }
        #expect(lets.count == 3)
        let bodyIndex = display.range(of: "body").location
        let plain = storage.attribute(.foregroundColor, at: bodyIndex, effectiveRange: nil) as? NSColor
        let swiftColor = storage.attribute(.foregroundColor, at: lets[0], effectiveRange: nil) as? NSColor
        #expect(swiftColor != nil)
        #expect(swiftColor != plain)
        for index in lets {
            let font = try #require(storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont)
            #expect(font.fontDescriptor.symbolicTraits.contains(.monoSpace))
        }
        for index in lets.dropFirst() {
            let color = storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
            #expect(color == plain)
        }
        #expect(h.box.value == source)
    }

    // MARK: 8. Table isolation

    private static let twoTables = "| A | B |\n| --- | --- |\n| a1 | b1 |\n\nmiddle text\n\n| C | D |\n| --- | --- |\n| c1 | d1 |\n\ntail"

    @Test func editingSecondTableLeavesFirstTableAndTextByteIdentical() throws {
        let h = GapHarness(Self.twoTables, caret: NSRange(location: (Self.twoTables as NSString).length, length: 0))
        let undo = try #require(h.view.undoManager)
        undo.groupsByEvent = false
        let attachments = h.tableAttachments()
        #expect(attachments.count == 2)
        let second = try #require(attachments.last)
        var model = second.table
        let changed = model.setCell(row: 0, column: 0, text: "edited")
        #expect(changed)
        undo.beginUndoGrouping()
        second.replace(with: model)
        undo.endUndoGrouping()
        let firstBlock = "| A | B |\n| --- | --- |\n| a1 | b1 |\n\nmiddle text\n\n"
        #expect(h.box.value.hasPrefix(firstBlock))
        #expect(h.box.value.hasSuffix("\n\ntail"))
        #expect(h.box.value.contains("| edited | d1 |"))
        undo.undo()
        #expect(h.box.value == Self.twoTables)
    }

    @Test func rowAndColumnAdditionsAreEachUndoable() throws {
        let h = GapHarness(Self.twoTables)
        let undo = try #require(h.view.undoManager)
        undo.groupsByEvent = false
        let prefix = "| A | B |\n| --- | --- |\n| a1 | b1 |\n\nmiddle text\n\n"

        var second = try #require(h.tableAttachments().last)
        var model = second.table
        let rowAdded = model.insertRow(at: model.rows.count)
        #expect(rowAdded)
        undo.beginUndoGrouping(); second.replace(with: model); undo.endUndoGrouping()
        let afterRow = h.box.value
        #expect(afterRow != Self.twoTables)
        #expect(afterRow.hasPrefix(prefix))
        #expect(afterRow.hasSuffix("\n\ntail"))

        second = try #require(h.tableAttachments().last)
        model = second.table
        #expect(model.rows.count == 2)
        let columnAdded = model.insertColumn(at: model.headers.count)
        #expect(columnAdded)
        undo.beginUndoGrouping(); second.replace(with: model); undo.endUndoGrouping()
        let afterColumn = h.box.value
        #expect(afterColumn != afterRow)
        #expect(afterColumn.hasPrefix(prefix))
        #expect(afterColumn.hasSuffix("\n\ntail"))

        undo.undo()
        #expect(h.box.value == afterRow)
        undo.undo()
        #expect(h.box.value == Self.twoTables)
    }

    // MARK: 9. Lists

    @Test func tabIndentsLastItemUnderNestedList() {
        let source = "- a\n  - b\n- c"
        let h = GapHarness(source)
        h.view.setSelectedRange(NSRange(location: h.range("c").location, length: 0))
        h.view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(h.box.value == "- a\n  - b\n  - c")
    }

    @Test func enterOnOrderedItemContinuesNumberingAndTabNestsWithThreeSpaces() {
        let h = GapHarness("1. a")
        h.view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.box.value == "1. a\n2. ")
        h.view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(h.box.value == "1. a\n   1. ")
    }
}
