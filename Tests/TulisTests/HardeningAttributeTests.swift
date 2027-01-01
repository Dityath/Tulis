import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite("Hardening H02: attribute-only changes", .serialized)
struct HardeningAttributeTests {
    private static let sentence = "Keep **this** sentence."

    @Test("H02: Underline on a selected word leaves the source unchanged")
    func underlineKeepsSource() throws {
        let h = try HardeningEditor(Self.sentence)
        try h.select(displayed: "Keep")
        h.view.underline(nil)
        withKnownIssue("H02") {
            #expect(h.source == Self.sentence, "\(h.state)")
        }
    }

    @Test("H02: Align Center leaves the paragraph in the source")
    func alignCenterKeepsSource() throws {
        let h = try HardeningEditor(Self.sentence)
        try h.select(displayed: "Keep")
        h.view.alignCenter(nil)
        withKnownIssue("H02") {
            #expect(h.source == Self.sentence, "\(h.state)")
        }
    }

    @Test("H02: a change request without replacement strings leaves the selection in the source")
    func changeWithoutReplacementStringsKeepsSource() throws {
        let h = try HardeningEditor(Self.sentence)
        let word = try h.displayRange(of: "Keep")
        h.view.setSelectedRange(word)
        _ = h.view.shouldChangeText(inRanges: [NSValue(range: word)], replacementStrings: nil)
        withKnownIssue("H02") {
            #expect(h.source == Self.sentence, "\(h.state)")
        }
    }

    @Test("H02: a change request with an empty replacement string still deletes the selection")
    func emptyReplacementStringStillDeletes() throws {
        let h = try HardeningEditor(Self.sentence)
        let word = try h.displayRange(of: "Keep")
        h.view.setSelectedRange(word)
        _ = h.view.shouldChangeText(in: word, replacementString: "")
        #expect(h.source == " **this** sentence.", "\(h.state)")
    }

    @Test("H02: typing over a selected word still replaces it")
    func typingOverSelectionReplacesIt() throws {
        let h = try HardeningEditor(Self.sentence)
        try h.select(displayed: "Keep")
        h.insert("Save")
        #expect(h.source == "Save **this** sentence.", "\(h.state)")
    }
}
