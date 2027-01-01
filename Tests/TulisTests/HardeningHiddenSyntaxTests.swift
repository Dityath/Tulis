import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
@Suite("Hardening H04: hidden syntax in a neighbouring paragraph", .serialized)
struct HardeningHiddenSyntaxTests {
    @Test("H04: forward delete on the blank line above a heading keeps the heading marker")
    func forwardDeleteAboveHeadingKeepsMarker() throws {
        let h = try HardeningEditor("Intro\n\n## Heading", caret: 6)
        h.command(#selector(NSResponder.deleteForward(_:)))
        withKnownIssue("H04") {
            #expect(h.source == "Intro\n## Heading", "\(h.state)")
        }
    }

    @Test("H04: forward delete on the blank line above bold text keeps the opening marker")
    func forwardDeleteAboveBoldKeepsMarker() throws {
        let h = try HardeningEditor("Intro\n\n**Bold** text", caret: 6)
        h.command(#selector(NSResponder.deleteForward(_:)))
        withKnownIssue("H04") {
            #expect(h.source == "Intro\n**Bold** text", "\(h.state)")
        }
    }

    @Test("H04: forward delete on the blank line above plain text joins the lines")
    func forwardDeleteAbovePlainTextJoinsLines() throws {
        let h = try HardeningEditor("Intro\n\nplain text", caret: 6)
        h.command(#selector(NSResponder.deleteForward(_:)))
        #expect(h.source == "Intro\nplain text", "\(h.state)")
    }

    @Test("H04: copying the text after a bold word, selected from outside its paragraph, leaves out the bold marker")
    func copyAfterBoldLeavesOutMarker() throws {
        let source = "**bold** text\n\nelsewhere"
        let h = try HardeningEditor(source, caret: (source as NSString).range(of: "elsewhere").location)
        try h.select(displayed: " text")
        withKnownIssue("H04") {
            #expect(h.coordinator.copySelection() == " text", "\(h.state)")
        }
    }

    @Test("H04: copying a whole bold word, selected from outside its paragraph, keeps both markers")
    func copyWholeBoldWordKeepsMarkers() throws {
        let source = "**bold** text\n\nelsewhere"
        let h = try HardeningEditor(source, caret: (source as NSString).range(of: "elsewhere").location)
        try h.select(displayed: "bold")
        #expect(h.coordinator.copySelection() == "**bold**", "\(h.state)")
    }
}
