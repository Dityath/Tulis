import Foundation

public enum TableAlignment: Equatable, Sendable {
    case none, left, center, right
}

/// A small editable model for one GitHub Flavored Markdown pipe table.
/// Row indices address data rows; column indices include the header.
public struct MarkdownTable: Equatable, Sendable {
    public private(set) var headers: [String]
    public private(set) var rows: [[String]]
    public private(set) var alignments: [TableAlignment]

    private var newline: String
    private var hasTerminalNewline: Bool
    private var originalSource: String?
    private var originalHeaders: [String]
    private var originalRows: [[String]]
    private var originalAlignments: [TableAlignment]
    private var originalDelimiter: String

    public init?(source: String) {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
        guard !source.isEmpty else { return nil }
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2 else { return nil }
        let nonterminal = lines.last == "" ? Array(lines.dropLast()) : lines
        guard nonterminal.count >= 2,
              let header = Self.parseRow(nonterminal[0]),
              let delimiterCells = Self.parseRow(nonterminal[1]),
              header.count == delimiterCells.count, !header.isEmpty else { return nil }
        var parsedAlignments: [TableAlignment] = []
        for cell in delimiterCells {
            let trimmed = cell.trimmingCharacters(in: .whitespaces)
            guard trimmed.range(of: #"^:?-{3,}:?$"#, options: .regularExpression) != nil else { return nil }
            let left = trimmed.hasPrefix(":")
            let right = trimmed.hasSuffix(":")
            parsedAlignments.append(left && right ? .center : left ? .left : right ? .right : .none)
        }
        var parsedRows: [[String]] = []
        for line in nonterminal.dropFirst(2) {
            guard let row = Self.parseRow(line), row.count == header.count else { return nil }
            parsedRows.append(row)
        }
        self.headers = header
        self.rows = parsedRows
        self.alignments = parsedAlignments
        self.newline = source.contains("\r\n") ? "\r\n" : "\n"
        self.hasTerminalNewline = source.hasSuffix("\r\n") || source.hasSuffix("\n")
        self.originalSource = source
        self.originalHeaders = header
        self.originalRows = parsedRows
        self.originalAlignments = parsedAlignments
        self.originalDelimiter = nonterminal[1]
    }

    @discardableResult public mutating func setHeader(column: Int, text: String) -> Bool {
        guard !text.contains("\n"), !text.contains("\r"), headers.indices.contains(column) else { return false }
        headers[column] = text
        return true
    }

    @discardableResult public mutating func setCell(row: Int, column: Int, text: String) -> Bool {
        guard !text.contains("\n"), !text.contains("\r"), headers.indices.contains(column), rows.indices.contains(row) else { return false }
        rows[row][column] = text
        return true
    }

    @discardableResult public mutating func insertRow(at index: Int) -> Bool {
        guard (0...rows.count).contains(index) else { return false }
        rows.insert(Array(repeating: "", count: headers.count), at: index)
        return true
    }

    @discardableResult public mutating func removeRow(at index: Int) -> Bool {
        guard rows.indices.contains(index) else { return false }
        rows.remove(at: index)
        return true
    }

    @discardableResult public mutating func insertColumn(at index: Int) -> Bool {
        guard (0...headers.count).contains(index) else { return false }
        headers.insert("", at: index)
        for i in rows.indices { rows[i].insert("", at: index) }
        alignments.insert(.none, at: index)
        return true
    }

    @discardableResult public mutating func removeColumn(at index: Int) -> Bool {
        guard headers.count > 1, headers.indices.contains(index) else { return false }
        headers.remove(at: index)
        for i in rows.indices { rows[i].remove(at: index) }
        alignments.remove(at: index)
        return true
    }

    @discardableResult public mutating func setAlignment(_ alignment: TableAlignment, column: Int) -> Bool {
        guard alignments.indices.contains(column) else { return false }
        alignments[column] = alignment
        return true
    }

    public func serialized() -> String {
        if headers == originalHeaders, rows == originalRows, alignments == originalAlignments, let originalSource { return originalSource }
        let delimiter = alignments.map { value -> String in
            switch value { case .none: return "---"; case .left: return ":---"; case .center: return ":---:"; case .right: return "---:" }
        }
        let output = [Self.renderRow(headers), Self.renderRow(delimiter)] + rows.map(Self.renderRow)
        return output.joined(separator: newline) + (hasTerminalNewline ? newline : "")
    }

    private static func renderRow(_ cells: [String]) -> String {
        "| " + cells.map(escapePipes).joined(separator: " | ") + " |"
    }

    private static func escapePipes(_ cell: String) -> String {
        let chars = Array(cell.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " "))
        var result = ""
        var ticks = 0
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" {
                result.append(chars[i])
                i += 1
                if i < chars.count { result.append(chars[i]); i += 1 }
                continue
            }
            if chars[i] == "`" {
                var end = i
                while end < chars.count && chars[end] == "`" { end += 1 }
                let run = end - i
                ticks = ticks == 0 ? run : (ticks == run ? 0 : ticks)
                result += String(chars[i..<end])
                i = end
                continue
            }
            if chars[i] == "|" && ticks == 0 { result.append("\\") }
            result.append(chars[i])
            i += 1
        }
        return result
    }

    /// Splits at pipes that are neither escaped nor inside a code span.
    private static func parseRow(_ line: String) -> [String]? {
        let chars = Array(line)
        var boundaries: [Int] = []
        var ticks = 0
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" { i += min(2, chars.count - i); continue }
            if chars[i] == "`" {
                var end = i + 1
                while end < chars.count && chars[end] == "`" { end += 1 }
                let count = end - i
                if ticks == 0 { ticks = count } else if ticks == count { ticks = 0 }
                i = end
                continue
            }
            if chars[i] == "|" && ticks == 0 { boundaries.append(i) }
            i += 1
        }
        guard !boundaries.isEmpty else { return nil }
        let hasLeading = boundaries.first == 0
        let hasTrailing = boundaries.last == chars.count - 1
        var ranges: [(Int, Int)] = []
        var start = hasLeading ? 1 : 0
        for (index, boundary) in boundaries.enumerated() {
            if hasLeading && index == 0 { continue }
            ranges.append((start, boundary))
            if hasTrailing && index == boundaries.count - 1 { continue }
            start = boundary + 1
        }
        if !hasTrailing {
            ranges.append((start, chars.count))
        }
        guard !ranges.isEmpty else { return nil }
        return ranges.map { a, b in
            String(chars[a..<b]).trimmingCharacters(in: .whitespaces)
        }
    }
}
