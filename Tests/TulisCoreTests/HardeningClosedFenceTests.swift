import Foundation
import Testing
@testable import TulisCore

struct ClosedFenceCase: Sendable, CustomTestStringConvertible {
    let name: String
    let source: String
    let isClosed: Bool
    var testDescription: String { name }
}

@Suite("Hardening: closed fences")
struct HardeningClosedFenceTests {
    static let cases: [ClosedFenceCase] = [
        ClosedFenceCase(name: "backtick fence", source: "```\ncode\n```\n", isClosed: true),
        ClosedFenceCase(name: "tilde fence", source: "~~~\ncode\n~~~\n", isClosed: true),
        ClosedFenceCase(name: "longer closing run", source: "```\ncode\n````\n", isClosed: true),
        ClosedFenceCase(name: "shorter closing run", source: "```\ncode\n``\n", isClosed: false),
        ClosedFenceCase(name: "other fence character", source: "```\ncode\n~~~\n", isClosed: false),
        ClosedFenceCase(name: "fence in list item", source: "- a\n  ```\n  code\n  ```\n", isClosed: true),
        ClosedFenceCase(name: "fence on list marker line", source: "- ```\n  code\n  ```\n", isClosed: true),
        ClosedFenceCase(name: "unclosed fence in list item", source: "- a\n  ```\n  code\n\nAfter\n", isClosed: false),
        ClosedFenceCase(name: "unclosed fence on list marker line", source: "- ```\n  code\n", isClosed: false),
        ClosedFenceCase(name: "fence in quote", source: "> ```\n> code\n> ```\n", isClosed: true),
        ClosedFenceCase(name: "fence in quote without spaces", source: ">```\n>code\n>```\n", isClosed: true),
        ClosedFenceCase(name: "unclosed fence in quote", source: "> ```\n> code\n\nAfter\n", isClosed: false),
        ClosedFenceCase(name: "fence in nested quote", source: "> > ```\n> > code\n> > ```\n", isClosed: true),
        ClosedFenceCase(name: "unclosed fence in nested quote", source: "> > ```\n> > code\n\nAfter\n", isClosed: false),
        ClosedFenceCase(name: "empty block", source: "```\n```", isClosed: true),
        ClosedFenceCase(name: "empty block with newline", source: "```\n```\n", isClosed: true),
        ClosedFenceCase(name: "closing fence on last line without newline", source: "```\ncode\n```", isClosed: true),
        ClosedFenceCase(name: "closing fence on last line with newline", source: "```\ncode\n```\n", isClosed: true),
        ClosedFenceCase(name: "opening fence only without newline", source: "```", isClosed: false),
        ClosedFenceCase(name: "opening fence only with newline", source: "```\n", isClosed: false),
        ClosedFenceCase(name: "CRLF fence", source: "```\r\ncode\r\n```\r\n", isClosed: true),
        ClosedFenceCase(name: "unclosed CRLF fence", source: "```\r\ncode\r\n", isClosed: false),
        ClosedFenceCase(name: "fence indented by four spaces in a list", source: "10. a\n    ```\n    code\n    ```\n", isClosed: true),
        ClosedFenceCase(name: "unclosed fence indented by four spaces in a list", source: "10. a\n    ```\n    code\n\nAfter\n", isClosed: false),
        ClosedFenceCase(name: "fence indented by a tab in a list", source: "- a\n\n\t```\n\tcode\n\t```\n", isClosed: true),
        ClosedFenceCase(name: "unclosed fence indented by a tab in a list", source: "- a\n\n\t```\n\tcode\n", isClosed: false),
        ClosedFenceCase(name: "unclosed fence that repeats its opening line", source: "```js\n```js\nx\n", isClosed: false),
        ClosedFenceCase(name: "code with a line separator", source: "```\na\u{2028}b\n```\n", isClosed: true),
        ClosedFenceCase(name: "code with a form feed", source: "```\na\u{0C}b\n```\n", isClosed: true),
        ClosedFenceCase(name: "code with a next line character", source: "```\na\u{85}b\n```\n", isClosed: true),
        ClosedFenceCase(name: "closed fence with CR line breaks", source: "```\ra\rb\r```\r", isClosed: true),
        ClosedFenceCase(name: "code that ends in backticks", source: "```\nlet x = ```\n", isClosed: false),
        ClosedFenceCase(name: "indented code", source: "    code\n\nAfter\n", isClosed: true),
        ClosedFenceCase(name: "indented code starting with backticks", source: "    ```\n    x\n", isClosed: true),
        ClosedFenceCase(name: "indented code starting with tildes", source: "    ~~~\n", isClosed: true),
    ]

    @Test("isClosed distinguishes closed and unclosed code blocks", arguments: cases)
    func codeBlockIsClosed(_ sample: ClosedFenceCase) {
        let blocks = MarkdownAnalysis(source: sample.source).codeBlocks
        #expect(blocks.count == 1, "\(sample.source.debugDescription)")
        #expect(blocks.first?.isClosed == sample.isClosed)
    }
}

struct ClosedFenceReviewCase: Sendable, CustomTestStringConvertible {
    let name: String
    let source: String
    let closedStates: [Bool]
    var content: String? = nil
    var display: String? = nil
    var caret: Int? = nil
    var testDescription: String { name }
}

extension HardeningClosedFenceTests {
    nonisolated static let reviewCases: [ClosedFenceReviewCase] = [
        ClosedFenceReviewCase(name: "unclosed list fence before closed fence", source: "- a\n  ```\n  x\n\n```\ny\n```\n",
                              closedStates: [false, true]),
        ClosedFenceReviewCase(name: "unclosed tilde list fence before closed fence", source: "- a\n  ~~~\n  x\n\n~~~\ny\n~~~\n",
                              closedStates: [false, true]),
        ClosedFenceReviewCase(name: "unclosed nested quote fence before closed fence", source: "> > ```\n> ```\n> code\n> ```\n",
                              closedStates: [false, true]),
        ClosedFenceReviewCase(name: "four-space indented closing line is code", source: "```\ncode\n    ```\n",
                              closedStates: [false], content: "code\n    ```", display: "```\ncode\n    ```\n"),
        ClosedFenceReviewCase(name: "four-space indented CRLF closing line is code", source: "```\r\ncode\r\n    ```\r\n",
                              closedStates: [false], content: "code\r\n    ```", display: "```\r\ncode\r\n    ```\r\n"),
        ClosedFenceReviewCase(name: "tab indented closing line is code", source: "```\ncode\n\t```\n",
                              closedStates: [false], content: "code\n\t```", display: "```\ncode\n\t```\n"),
        ClosedFenceReviewCase(name: "quoted closing line is code", source: "```\n> ```\n",
                              closedStates: [false], display: "```\n> ```\n"),
        ClosedFenceReviewCase(name: "nested quoted closing line in quote is code", source: "> ```\n> > ```\n",
                              closedStates: [false], display: "> ```\n> > ```\n"),
        ClosedFenceReviewCase(name: "nested tilde quoted closing line in quote is code", source: "> ~~~\n> > ~~~\n",
                              closedStates: [false], display: "> ~~~\n> > ~~~\n"),
        ClosedFenceReviewCase(name: "quoted closing line in list is code", source: "- a\n  ```\n  code\n  > ```\n",
                              closedStates: [false], display: "- a\n  ```\n  code\n  > ```\n"),
        ClosedFenceReviewCase(name: "deeply indented closing line in list is code", source: "- a\n  ```\n  code\n      ```\n",
                              closedStates: [false], content: "  code\n      ```", display: "- a\n  ```\n  code\n      ```\n"),
        ClosedFenceReviewCase(name: "deeply indented closing line in ordered list is code", source: "10. a\n    ```\n        ```\n",
                              closedStates: [false], content: "        ```", display: "10. a\n    ```\n        ```\n"),
        ClosedFenceReviewCase(name: "spaces after fence on closing line are code", source: "```\n``` ```\n",
                              closedStates: [false], content: "``` ```"),
        ClosedFenceReviewCase(name: "lone CR fence content", source: "```\rcode\r```\r",
                              closedStates: [true], content: "code\r"),
        ClosedFenceReviewCase(name: "indented code starting with vertical tab", source: "    \u{000B}```\n",
                              closedStates: [true]),
        ClosedFenceReviewCase(name: "indented code starting with form feed", source: "    \u{000C}```\n",
                              closedStates: [true]),
        ClosedFenceReviewCase(name: "five-space indented code", source: "     ```\n     x\n",
                              closedStates: [true]),
        ClosedFenceReviewCase(name: "tab indented code with fence lines", source: "\t\t```\n\t\tx\n",
                              closedStates: [true]),
        ClosedFenceReviewCase(name: "CRLF indented code with fence lines", source: "    ```\r\n    x\r\n",
                              closedStates: [true]),
        ClosedFenceReviewCase(name: "quoted tab indented code", source: ">\t\t```\n>\t\tx\n",
                              closedStates: [true]),
        ClosedFenceReviewCase(name: "fence indented by one space is unclosed", source: " ```\ncode\n",
                              closedStates: [false], display: " ```\ncode\n"),
        ClosedFenceReviewCase(name: "fence indented by two spaces is unclosed", source: "  ```\ncode\n",
                              closedStates: [false], display: "  ```\ncode\n"),
        ClosedFenceReviewCase(name: "fence indented by three spaces is unclosed", source: "   ```\ncode\n",
                              closedStates: [false], display: "   ```\ncode\n"),
        ClosedFenceReviewCase(name: "tilde fence with backtick info", source: "~~~ `foo`\ncode\n~~~\n",
                              closedStates: [true], content: "code\n"),
        ClosedFenceReviewCase(name: "tilde fence with tildes in info", source: "~~~ ~~~\ncode\n~~~\n",
                              closedStates: [true], content: "code\n"),
        ClosedFenceReviewCase(name: "backtick fence with tilde info", source: "```~~~\ncode\n```\n",
                              closedStates: [true], content: "code\n"),
        ClosedFenceReviewCase(name: "tilde fence with backtick info and no closer", source: "~~~ ```\ncode\n",
                              closedStates: [false], content: "code"),
        ClosedFenceReviewCase(name: "unicode closed fence", source: "```日本語 🙂\nlet s = \"🙂\"\n```\n",
                              closedStates: [true], content: "let s = \"🙂\"\n"),
        ClosedFenceReviewCase(name: "unicode unclosed fence", source: "```日本語 🙂\nlet s = \"🙂\"\n",
                              closedStates: [false], content: "let s = \"🙂\""),
        ClosedFenceReviewCase(name: "empty document has no code block", source: "",
                              closedStates: []),
        ClosedFenceReviewCase(name: "six backticks is an unclosed fence", source: "``````",
                              closedStates: [false], display: "``````"),
        ClosedFenceReviewCase(name: "opening fence only", source: "```",
                              closedStates: [false], display: "```"),
        ClosedFenceReviewCase(name: "opening fence and newline", source: "```\n",
                              closedStates: [false], display: "```\n"),
        ClosedFenceReviewCase(name: "opening fence and blank line", source: "```\n\n",
                              closedStates: [false], display: "```\n\n"),
        ClosedFenceReviewCase(name: "empty closed fence with blank line", source: "```\n\n```\n",
                              closedStates: [true], content: "\n"),
        ClosedFenceReviewCase(name: "code line ending in backticks", source: "```\nlet x = ```\n",
                              closedStates: [false]),
        ClosedFenceReviewCase(name: "closing fence with trailing x", source: "```\ncode\n```x\n",
                              closedStates: [false], display: "```\ncode\n```x\n"),
        ClosedFenceReviewCase(name: "CRLF closing fence with trailing whitespace", source: "```\r\ncode\r\n```\t \r\n",
                              closedStates: [true], content: "code\r\n"),
        ClosedFenceReviewCase(name: "unclosed list fence before image", source: "- a\n  ```\n  x\n\n![alt](a.png)\n",
                              closedStates: [false], display: "- a\n  ```\n  x\n\n\u{FFFC}\n"),
        ClosedFenceReviewCase(name: "unclosed list fence before table", source: "- a\n  ```\n  x\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n",
                              closedStates: [false], display: "- a\n  ```\n  x\n\n\u{FFFC}\n"),
        ClosedFenceReviewCase(name: "fence after task marker", source: "- [x] ```\n  code\n",
                              closedStates: [], display: "- [x] ```\n  code\n", caret: 0),
    ]

    @Test("review inputs match closure, content and display", arguments: reviewCases)
    func reviewCases(_ sample: ClosedFenceReviewCase) {
        let analysis = MarkdownAnalysis(source: sample.source)
        #expect(analysis.codeBlocks.map(\.isClosed) == sample.closedStates, "\(sample.source.debugDescription)")
        if let content = sample.content, let block = analysis.codeBlocks.first {
            #expect((sample.source as NSString).substring(with: block.contentRange) == content, "\(sample.source.debugDescription)")
        }
        if let display = sample.display {
            let selection = NSRange(location: sample.caret ?? (sample.source as NSString).length, length: 0)
            let projection = MarkdownProjection(analysis: analysis, selection: selection, explicitBlockEditing: true)
            #expect(projection.string == display, "\(sample.source.debugDescription)")
        }
    }

    @Test("review table range excludes its trailing newline")
    func tableRange() {
        let source = "| A | B |\n| --- | --- |\n"
        #expect(MarkdownAnalysis(source: source).tables.first?.range == NSRange(location: 0, length: 23))
    }

    @Test("projecting 2,000 unclosed fences scales near-linearly")
    func manyUnclosedFenceCost() {
        func source(_ count: Int) -> String { String(repeating: "> ```\n\n", count: count) }
        let smallSource = source(500), largeSource = source(2000)
        let small = MarkdownAnalysis(source: smallSource), large = MarkdownAnalysis(source: largeSource)
        let selection = NSRange(location: 0, length: 0)
        // Other tests run at the same time, so this measures the CPU time of this thread instead of elapsed time.
        func cpuMilliseconds() -> Double {
            var time = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
            return Double(time.tv_sec) * 1_000 + Double(time.tv_nsec) / 1_000_000
        }
        func milliseconds(_ analysis: MarkdownAnalysis) -> Double {
            (0..<8).map { _ in
                let start = cpuMilliseconds()
                _ = MarkdownProjection(analysis: analysis, selection: selection, explicitBlockEditing: true)
                return cpuMilliseconds() - start
            }.min() ?? 0
        }
        let smallTime = max(milliseconds(small), 0.001)
        let largeTime = milliseconds(large)
        #expect(largeTime < smallTime * 10, "500 fences took \(smallTime)ms, 2,000 took \(largeTime)ms")
    }

    @Test("a code line that looks like the closing fence does not close a quoted block", arguments: [
        "> ```\n> > ```\n\nAfter\n", "> ```\n> a\n>     ```\n\nAfter\n", "> ```\n> a\n>     \t```\n\nAfter\n",
        "> ~~~\n> a\n> > ~~~\n\nAfter\n", "> ```\r\n> a\r\n>     ```\r\n\r\nAfter\r\n", "> > ```\n> > > ```\n\nAfter\n",
        "> ```\n> > ```\n\n", "> ```\n> a\u{2028}```\n\nAfter\n", "> ```\n> > ```\n\n> ```\n> y\n",
    ])
    func fenceLikeCodeLineInQuote(source: String) {
        let analysis = MarkdownAnalysis(source: source)
        #expect(!analysis.codeBlocks.isEmpty)
        #expect(analysis.codeBlocks.allSatisfy { !$0.isClosed })
        let projection = MarkdownProjection(analysis: analysis, selection: NSRange(location: 0, length: 0), explicitBlockEditing: true)
        #expect(!projection.string.contains("\u{FFFC}"))
    }

    @Test("indented code that contains a Unicode line separator is not an unclosed fence", arguments: ["\u{2028}", "\u{2029}", "\u{85}"])
    func separatorInIndentedCode(separator: String) {
        #expect(MarkdownAnalysis(source: "    ```\(separator)x\n").codeBlocks.map(\.isClosed) == [true])
    }

    @Test("a Unicode line separator in the info string is not part of the code")
    func separatorInInfoString() throws {
        let source = "```a\u{2028}b\ncode\n```\n"
        let block = try #require(MarkdownAnalysis(source: source).codeBlocks.first)
        #expect((source as NSString).substring(with: block.contentRange) == "code\n")
    }

    @Test("an unclosed fence in a list item ends before the next item", arguments: [
        "- b\n  ```\n  y\n", "- [x] b\n  ```\n  y\n", "- ![img](a.png)\n", "- b",
    ])
    func unclosedFenceEndsBeforeNextItem(nextItem: String) throws {
        let start = "- a\n  ```\n  x\n"
        let block = try #require(MarkdownAnalysis(source: start + nextItem).codeBlocks.first)
        #expect(!block.isClosed)
        #expect(NSMaxRange(block.range) <= start.utf16.count)
    }

    @Test("a list item after an unclosed fence is still a list item", arguments: [
        "- a\n  ```\n  x\n- b", "- a\n  ```\n  x\n\n- b", "- a\n  ```\n  x\n- [ ] b", "- a\n  ```\n  x\n- [x] b\n  ```\n  y\n",
        "1. a\n   ```\n   x\n2. b", "- a\r\n  ```\r\n  x\r\n- b",
    ])
    func listItemAfterUnclosedFence(source: String) {
        #expect(MarkdownAnalysis(source: source).listItems.count == 2)
    }

    @Test("Return continues the list after an unclosed fence")
    func returnAfterUnclosedFence() throws {
        let source = "- a\n  ```\n  x\n- b"
        let caret = NSRange(location: source.utf16.count, length: 0)
        let edit = try #require(MarkdownEditing.command(.newline, source: source, selection: caret, analysis: MarkdownAnalysis(source: source)))
        #expect(edit.apply(to: source)?.source == source + "\n- ")
    }

    @Test("backticks after a Unicode line separator do not close a fence above", arguments: [
        "- a\n  ```\n  x\n\nfoo\u{2028}```\n", "- a\n  ```\n  x\n\nfoo\u{2029}```\n", "- a\n  ```\n  x\n\nfoo\u{85}```\n",
        "- a\n  ```\n  x\n- foo\u{2028}```\n", "> > ```\n> > x\n> foo\u{2028}```\n",
    ])
    func separatorBeforeBackticks(source: String) throws {
        let analysis = MarkdownAnalysis(source: source)
        let block = try #require(analysis.codeBlocks.first)
        #expect(!block.isClosed)
        #expect(NSMaxRange(block.range) <= (source as NSString).range(of: "foo").location)
        let projection = MarkdownProjection(analysis: analysis, selection: NSRange(location: 0, length: 0), explicitBlockEditing: true)
        #expect(projection.string.contains("foo"))
    }

    @Test("indented code is recognised when the parser sees a changed opening line", arguments: [
        "    ```hello\\\n    x\n\nend", "    ~~~hello\\\r\n    x\r\n\r\nend", "    ```a\0b\n    x\n\nend",
    ])
    func indentedCodeWithReplacedCharacters(source: String) {
        #expect(MarkdownAnalysis(source: source).codeBlocks.map(\.isClosed) == [true])
    }
}
