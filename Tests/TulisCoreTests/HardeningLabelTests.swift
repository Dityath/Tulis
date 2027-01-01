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

    private func linkTextsAndMarkers(_ source: String) -> (links: [String], markers: [String]) {
        let ns = source as NSString
        let spans = MarkdownHighlighter.spans(in: source)
        let links = spans.filter { $0.kind == .link }.map { ns.substring(with: $0.range) }
        let markers = spans.filter { $0.kind == .syntaxMarker }.map { ns.substring(with: $0.range) }
        return (links, markers)
    }

    @Test("H06: a stray backtick in one table cell does not drop a link in the next cell")
    func tableCellStrayBacktickBeforeLink() {
        for source in [
            "| Note | Link | Code |\n| --- | --- | --- |\n| it`s | [docs](https://example.com) | `code` |\n",
            "| A | B | C |\n| --- | --- | --- |\n| it`s | [docs](https://example.com) | don`t |\n",
        ] {
            let result = linkTextsAndMarkers(source)
            #expect(result.links == ["[docs](https://example.com)"])
            #expect(result.markers.contains("["))
            #expect(result.markers.contains("](https://example.com)"))
        }
    }

    @Test("H06: table cell links keep their exact ranges beside stray backticks")
    func tableCellStrayBacktickExactRanges() {
        let cases: [(source: String, location: Int)] = [
            ("| Note | Link | Code |\n| --- | --- | --- |\n| it`s | [docs](https://example.com) | `code` |\n", 52),
            ("| A | B | C |\n| --- | --- | --- |\n| it`s | [docs](https://example.com) | don`t |\n", 43),
        ]
        for sample in cases {
            let span = MarkdownAnalysis(source: sample.source).spans.first { $0.kind == .link }
            #expect(span?.range == NSRange(location: sample.location, length: 27))
        }
    }

    @Test("H06: a backtick in a link title does not drop the following link")
    func backtickInLinkTitleBeforeAnotherLink() {
        let source = "See [a](https://x.test \"title with `\") and [b](https://y.test) and `code`."
        let result = linkTextsAndMarkers(source)
        #expect(result.links == ["[a](https://x.test \"title with `\")", "[b](https://y.test)"])
        #expect(result.markers.contains("](https://y.test)"))
        let text = source + "\n\nend"
        let display = MarkdownProjection(
            analysis: MarkdownAnalysis(source: text),
            selection: NSRange(location: (text as NSString).length, length: 0)
        ).string
        #expect(display.contains("a and b and code"))
    }

    @Test("H06: a backtick in an HTML attribute does not drop the following link")
    func backtickInHTMLAttributeBeforeLink() {
        let source = "Look <span title=\"`\">[link](https://x.test)</span> and `code`."
        let result = linkTextsAndMarkers(source)
        #expect(result.links == ["[link](https://x.test)"])
        #expect(result.markers.contains("](https://x.test)"))
        let text = source + "\n\nend"
        let display = MarkdownProjection(
            analysis: MarkdownAnalysis(source: text),
            selection: NSRange(location: (text as NSString).length, length: 0)
        ).string
        #expect(display.contains("<span title=\"`\">link</span> and code"))
    }
}
