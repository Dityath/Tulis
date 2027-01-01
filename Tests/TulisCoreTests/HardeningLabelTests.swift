import Foundation
import Testing
@testable import TulisCore

@Suite("Hardening H06: link and image labels")
struct HardeningLabelTests {
    static let samples: [(source: String, shown: String)] = [
        ("it`s\n\n[link](https://x.test) and ![i](p.png)\n\ndon`t", "it`s\n\nlink and \u{FFFC}\n\ndon`t"),
        ("`C:\\` then [link](https://x.test) and `x`", "C:\\ then link and x"),
        ("path `C:\\`\n\n[link](https://x.test)\n\nmore `code`", "path C:\\\n\nlink\n\nmore code"),
        ("    a ` b\n\n[link](https://x.test)\n\ndon`t", "    a ` b\n\nlink\n\ndon`t"),
        ("> it`s\n>\n> [link](https://x.test)\n>\n> don`t", "it`s\n\nlink\n\ndon`t"),
        ("# it`s\n[link](https://x.test) ![i](p.png)\n# don`t", "it`s\nlink \u{FFFC}\ndon`t"),
        ("- it`s\n- [link](https://x.test)\n- don`t", "- it`s\n- link\n- don`t"),
        ("array[0 and\n\n[link](https://x.test) ]", "array[0 and\n\nlink ]"),
        ("[a `]` b](https://x.test) c", "a ] b c"),
    ]

    @Test("H06: a stray backtick or bracket does not affect links and images elsewhere", arguments: samples)
    func labelsPairUpWithinTheirBlock(source: String, shown: String) {
        let text = source + "\n\nend"
        let projection = MarkdownProjection(analysis: MarkdownAnalysis(source: text), selection: NSRange(location: text.utf16.count, length: 0))
        #expect(projection.string == shown + "\n\nend")
    }

    @Test("H06: a link in a table cell is styled next to a stray backtick")
    func linkInTableCell() {
        let source = "| A | B |\n| --- | --- |\n| [link](https://x.test) | it`s |\n| x | don`t |\n"
        #expect(MarkdownHighlighter.spans(in: source).contains { $0.kind == .link })
    }
}
