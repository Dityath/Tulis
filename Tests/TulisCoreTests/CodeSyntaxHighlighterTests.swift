import Foundation
import Testing
@testable import TulisCore

private func tokenTexts(_ source: String, language: String) -> [(CodeToken.Kind, String)] {
    let ns = source as NSString
    return CodeSyntaxHighlighter.tokens(in: source, language: language).map {
        ($0.kind, ns.substring(with: $0.range))
    }
}

@Test func commentsAndStringsTakePrecedenceOverKeywords() {
    let tokens = tokenTexts("let value = \"if \\\" let\" // func return\n/* class */ return", language: "swift")
    #expect(tokens.contains { $0.0 == .string && $0.1 == "\"if \\\" let\"" })
    #expect(tokens.contains { $0.0 == .comment && $0.1 == "// func return" })
    #expect(tokens.contains { $0.0 == .comment && $0.1 == "/* class */" })
    #expect(tokens.filter { $0.0 == .keyword }.map(\.1) == ["let", "return"])
}

@Test func pythonMultilineStringsAndHashComments() {
    let source = "def run():\n    text = '''if return\nstill a string'''\n    # class not a keyword\n    return None"
    let tokens = tokenTexts(source, language: "py")
    #expect(tokens.contains { $0.0 == .string && $0.1 == "'''if return\nstill a string'''" })
    #expect(tokens.contains { $0.0 == .comment && $0.1 == "# class not a keyword" })
    #expect(tokens.filter { $0.0 == .keyword }.map(\.1) == ["def", "return", "None"])
}

@Test func aliasesAndJSONTokens() {
    #expect(tokenTexts("const x = 12", language: "JS").map(\.1) == ["const", "=", "12"])
    #expect(tokenTexts("{\"key\": true}", language: "json").map(\.1) == ["\"key\"", ":", "true"])
    #expect(CodeSyntaxHighlighter.tokens(in: "let x = 1", language: nil).isEmpty)
    #expect(CodeSyntaxHighlighter.tokens(in: "let x = 1", language: "rust").isEmpty)
}

@Test func rangesAreUTF16AndValidForUnicodeAndIncompleteInput() {
    let source = "🙂 let café = \"unterminated"
    let ns = source as NSString
    let tokens = CodeSyntaxHighlighter.tokens(in: source, language: "swift")
    #expect(tokens.first?.range == NSRange(location: 3, length: 3))
    #expect(tokens.allSatisfy { NSMaxRange($0.range) <= ns.length && ns.substring(with: $0.range).count > 0 })
}

@Test func longInputReturnsOrderedNonoverlappingRanges() {
    let source = String(repeating: "let value = 123 // note\n", count: 20_000)
    let tokens = CodeSyntaxHighlighter.tokens(in: source, language: "swift")
    #expect(tokens.count == 80_000)
    #expect(zip(tokens, tokens.dropFirst()).allSatisfy { NSMaxRange($0.range) <= $1.range.location })
}
