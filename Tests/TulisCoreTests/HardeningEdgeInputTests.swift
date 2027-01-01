import Foundation
import Testing
@testable import TulisCore

@Suite("Hardening: rare inputs at the edge of the parser")
struct HardeningEdgeInputTests {
    @Test("H06: Indented code that looks like a fence stays visible when the note ends with a backslash", arguments: [
        "    ```hello\\", "    ~~~hello\\", "    ```hello\\\\\\", ">     ```hello\\", "- a\n\n      ```hello\\",
    ])
    func indentedCodeBeforeFinalBackslash(last: String) {
        let analysis = MarkdownAnalysis(source: "start\n\n" + last)
        let display = MarkdownProjection(analysis: analysis, selection: NSRange(location: 0, length: 0)).string
        #expect(display.contains("hello"), "\(display.debugDescription)")
    }

    @Test("H09: 1100 nested images parse on the main thread")
    func nestedImages1100() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                _ = MarkdownAnalysis(source: String(repeating: "![", count: 1100) + "x" + String(repeating: "](a)", count: 1100))
            }
        }
    }

    @Test("H09: 1999 nested images parse on the main thread")
    func nestedImages1999() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                _ = MarkdownAnalysis(source: String(repeating: "![", count: 1999) + "x" + String(repeating: "](a)", count: 1999))
            }
        }
    }
}
