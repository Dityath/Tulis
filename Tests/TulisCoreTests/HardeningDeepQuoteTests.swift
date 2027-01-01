import Foundation
import Testing
@testable import TulisCore

@Suite("Hardening: deeply nested quotes")
struct HardeningDeepQuoteTests {

    @Test("H09: 30,000 nested blockquote markers are parsed without crashing the process")
    func deepQuoteDoesNotCrash() async {
        // A stack overflow kills the whole process, so it has to run in a child process.
        await #expect(processExitsWith: .success) {
            // The app parses on the main thread; other threads have smaller stacks and would crash sooner.
            await MainActor.run {
                _ = MarkdownAnalysis(source: String(repeating: "> ", count: 30_000) + "boom")
            }
        }
    }

    @Test("H09: 30,000 nested images are parsed without crashing the process")
    func deepImagesDoNotCrash() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                _ = MarkdownAnalysis(source: String(repeating: "![", count: 30_000) + "x" + String(repeating: "](u)", count: 30_000))
            }
        }
    }

    @Test("H09: 30,000 nested emphasis levels are parsed without crashing the process")
    func deepEmphasisDoesNotCrash() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                _ = MarkdownAnalysis(source: String(repeating: "*a _b ", count: 15_000) + "x" + String(repeating: " b_ a*", count: 15_000))
            }
        }
    }

    @Test("H09: 3,000 nested two-space list lines are parsed without crashing the process")
    func deepTwoSpaceListDoesNotCrash() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                let source = (0..<3_000).map { String(repeating: "  ", count: $0) + "- x" }.joined(separator: "\n")
                _ = MarkdownAnalysis(source: source)
            }
        }
    }

    @Test("H09: 3,000 nested tab list lines are parsed without crashing the process")
    func deepTabListDoesNotCrash() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                let source = (0..<3_000).map { String(repeating: "\t", count: $0) + "-\tx" }.joined(separator: "\n")
                _ = MarkdownAnalysis(source: source)
            }
        }
    }

    @Test("H09: 3,000 nested two-space list lines in a quote are parsed without crashing the process")
    func deepQuotedTwoSpaceListDoesNotCrash() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                let source = (0..<3_000).map { "> " + String(repeating: "  ", count: $0) + "- x" }.joined(separator: "\n")
                _ = MarkdownAnalysis(source: source)
            }
        }
    }

    @Test("H09: 3,000 nested tab list lines in a quote are parsed without crashing the process")
    func deepQuotedTabListDoesNotCrash() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                let source = (0..<3_000).map { "> " + String(repeating: "\t", count: $0) + "-\tx" }.joined(separator: "\n")
                _ = MarkdownAnalysis(source: source)
            }
        }
    }

    @Test("H09: Twenty nested blockquote levels are still parsed as quotes")
    @MainActor func twentyLevelsAreQuotes() {
        let analysis = MarkdownAnalysis(source: String(repeating: "> ", count: 20) + "deep")
        #expect(analysis.spans.filter { $0.kind == .blockQuote }.count == 20)
        #expect(analysis.blocks.filter { $0.kind == .quote }.count == 20)
    }
}
