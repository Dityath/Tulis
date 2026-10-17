import Foundation
import Testing
@testable import TulisCore

private func texts(_ kind: MarkdownSpan.Kind, in source: String) -> [String] {
    let ns = source as NSString
    return MarkdownHighlighter.spans(in: source)
        .filter { $0.kind == kind }
        .map { ns.substring(with: $0.range) }
}

@Test func headingMarksLeadingHashes() {
    let source = "## Hello\n"
    #expect(texts(.heading(level: 2), in: source) == ["## Hello"])
    #expect(texts(.syntaxMarker, in: source) == ["## "])
}

@Test func headingOnLaterLine() {
    #expect(texts(.heading(level: 1), in: "intro\n\n# Judul") == ["# Judul"])
}

@Test func strongAndEmphasisDelimiters() {
    let source = "a **bold** and *it*"
    #expect(texts(.strong, in: source) == ["**bold**"])
    #expect(texts(.emphasis, in: source) == ["*it*"])
    #expect(texts(.syntaxMarker, in: source) == ["**", "**", "*", "*"])
}

@Test func strikethroughDelimiters() {
    let source = "~~gone~~"
    #expect(texts(.strikethrough, in: source) == ["~~gone~~"])
    #expect(texts(.syntaxMarker, in: source) == ["~~", "~~"])
}

@Test func inlineCodeBackticks() {
    let source = "use `x` here"
    #expect(texts(.inlineCode, in: source) == ["`x`"])
    #expect(texts(.syntaxMarker, in: source) == ["`", "`"])
}

@Test func fencedCodeBlockMarksFences() {
    let source = "```swift\nlet a = 1\n```\n"
    #expect(texts(.codeBlock, in: source).first?.hasPrefix("```swift\nlet a = 1") == true)
    #expect(texts(.syntaxMarker, in: source) == ["```swift", "```"])
}

@Test func linkMarksBracketsAndDestination() {
    let source = "see [site](https://x.y)"
    #expect(texts(.link, in: source) == ["[site](https://x.y)"])
    #expect(texts(.syntaxMarker, in: source) == ["[", "](https://x.y)"])
}

@Test func blockQuoteMarksEachLine() {
    let source = "> one\n> two\n"
    #expect(texts(.syntaxMarker, in: source) == ["> ", "> "])
}

@Test func multibyteTextMapsToUTF16Offsets() {
    #expect(texts(.strong, in: "é 🙂 **tebal**") == ["**tebal**"])
    #expect(texts(.heading(level: 1), in: "😀\n\n# Ünï") == ["# Ünï"])
}
