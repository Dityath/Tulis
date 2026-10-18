import Foundation

/// A source token for lightweight code-block presentation. Ranges use UTF-16 offsets
/// relative to the code string, matching `NSTextStorage`.
public struct CodeToken: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case keyword, string, comment, number, type, function, property, `operator`
    }

    public let kind: Kind
    public let range: NSRange

    public init(kind: Kind, range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

/// A deliberately small, dependency-free tokenizer for fenced code.
/// Supported language names and aliases: Swift; JavaScript/JS/ECMAScript; TypeScript/TS;
/// JSON; Python/PY; and Bash/Shell/SH. Unknown or absent languages return no tokens.
public enum CodeSyntaxHighlighter {
    public static func tokens(in code: String, language: String?) -> [CodeToken] {
        guard let language = language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let mode = Mode(language) else { return [] }
        var scanner = Scanner(code: code, mode: mode)
        return scanner.scan()
    }
}

private struct Mode {
    enum CommentStyle { case slash, hash, none }
    let keywords: Set<String>
    let comment: CommentStyle
    let multilineComments: Bool
    let tripleStrings: Bool

    init?(_ name: String) {
        switch name {
        case "swift":
            keywords = Set("associatedtype borrowing class consuming deinit enum extension fileprivate func import init inout internal let open operator private protocol public rethrows static struct subscript typealias var async await actor throws try catch if else guard switch case default for while repeat return break continue defer do where as is nil self super true false get set willSet didSet throw some any".split(separator: " ").map(String.init))
            comment = .slash; multilineComments = true; tripleStrings = true
        case "javascript", "js", "ecmascript":
            keywords = Set("async await break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new of return super switch this throw try typeof var void while with yield true false null undefined".split(separator: " ").map(String.init))
            comment = .slash; multilineComments = true; tripleStrings = false
        case "typescript", "ts":
            keywords = Set("abstract any as asserts async await boolean break case catch class const continue declare default delete do else enum export extends finally for from function get if implements import in infer instanceof interface is keyof let module namespace never new null number object of package private protected public readonly require return set static string super switch symbol this throw try type typeof undefined unique unknown var void while with yield false true".split(separator: " ").map(String.init))
            comment = .slash; multilineComments = true; tripleStrings = false
        case "json":
            keywords = ["true", "false", "null"]
            comment = .none; multilineComments = false; tripleStrings = false
        case "python", "py":
            keywords = Set("and as assert async await break class continue def del elif else except False finally for from global if import in is lambda nonlocal not or pass raise return True try while with yield None".split(separator: " ").map(String.init))
            comment = .hash; multilineComments = false; tripleStrings = true
        case "bash", "shell", "sh":
            keywords = Set("case do done elif else esac fi for function if in select then time until while coproc".split(separator: " ").map(String.init))
            comment = .hash; multilineComments = false; tripleStrings = false
        default: return nil
        }
    }
}

private struct Scanner {
    let scalars: [Unicode.Scalar]
    let mode: Mode
    let offsets: [Int]
    var tokens: [CodeToken] = []
    var index = 0

    init(code: String, mode: Mode) {
        self.scalars = Array(code.unicodeScalars)
        self.mode = mode
        var offsets = [0]
        offsets.reserveCapacity(scalars.count + 1)
        for scalar in scalars { offsets.append(offsets.last! + scalar.utf16.count) }
        self.offsets = offsets
    }

    mutating func scan() -> [CodeToken] {
        while index < scalars.count {
            let start = index
            if isCommentStart {
                if mode.multilineComments, matches("/*") {
                    index += 2
                    var depth = 1
                    while index < scalars.count, depth > 0 {
                        if matches("/*") { depth += 1; index += 2 }
                        else if matches("*/") { depth -= 1; index += 2 }
                        else { index += 1 }
                    }
                } else {
                    while index < scalars.count, scalars[index] != "\n" { index += 1 }
                }
                emit(.comment, start, index)
            } else if isStringStart {
                let quote = scalars[index]
                let triple = mode.tripleStrings && quote != "`" && matches(String(repeating: String(quote), count: 3))
                let delimiter = triple ? String(repeating: String(quote), count: 3) : String(quote)
                index += triple ? 3 : 1
                while index < scalars.count {
                    if scalars[index] == "\\" { index = min(index + 2, scalars.count); continue }
                    if matches(delimiter) { index += triple ? 3 : 1; break }
                    if !triple && scalars[index] == "\n" { break }
                    index += 1
                }
                emit(.string, start, index)
            } else if isIdentifierStart(scalars[index]) {
                index += 1
                while index < scalars.count && isIdentifierContinue(scalars[index]) { index += 1 }
                let word = String(String.UnicodeScalarView(scalars[start..<index]))
                if mode.keywords.contains(word) { emit(.keyword, start, index) }
            } else if scalars[index].properties.numericValue != nil && isASCIIDigit(scalars[index]) {
                index += 1
                while index < scalars.count && (isIdentifierContinue(scalars[index]) || scalars[index] == ".") { index += 1 }
                emit(.number, start, index)
            } else {
                index += 1
                if isOperator(scalars[start]) { emit(.operator, start, index) }
            }
        }
        return tokens
    }

    private var isCommentStart: Bool {
        switch mode.comment {
        case .slash: return matches("//") || (mode.multilineComments && matches("/*"))
        case .hash: return scalars[index] == "#"
        case .none: return false
        }
    }

    private var isStringStart: Bool {
        let value = scalars[index]
        return value == "\"" || value == "'" || (mode.tripleStrings && value == "`")
    }

    private func matches(_ text: String) -> Bool {
        let pattern = Array(text.unicodeScalars)
        guard index + pattern.count <= scalars.count else { return false }
        for offset in pattern.indices where scalars[index + offset] != pattern[offset] { return false }
        return true
    }

    private mutating func emit(_ kind: CodeToken.Kind, _ start: Int, _ end: Int) {
        guard end > start else { return }
        tokens.append(CodeToken(kind: kind, range: NSRange(location: offsets[start], length: offsets[end] - offsets[start])))
    }

    private func isIdentifierStart(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || scalar == "$" || scalar.properties.isAlphabetic
    }

    private func isIdentifierContinue(_ scalar: Unicode.Scalar) -> Bool {
        isIdentifierStart(scalar) || scalar.properties.numericValue != nil
    }

    private func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool { scalar.value >= 48 && scalar.value <= 57 }

    private func isOperator(_ scalar: Unicode.Scalar) -> Bool {
        "+-*/%=!<>&|^~?:.@".unicodeScalars.contains(scalar)
    }
}
