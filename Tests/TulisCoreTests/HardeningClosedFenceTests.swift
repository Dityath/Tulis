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
