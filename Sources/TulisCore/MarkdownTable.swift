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
    private var headerLine: String
    private var rowLines: [String?]
    private var rowLineCells: [[String]?]

    public init?(source: String) {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
        guard !source.isEmpty else { return nil }
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2 else { return nil }
        let nonterminal = lines.last == "" ? Array(lines.dropLast()) : lines
        guard nonterminal.count >= 2,
              let delimiterCells = Self.parseRow(nonterminal[1]),
              let header = Self.parseRow(nonterminal[0], columns: delimiterCells.count),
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
            guard let row = Self.parseRow(line, columns: header.count), row.count == header.count else { return nil }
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
        self.headerLine = nonterminal[0]
        self.rowLines = nonterminal.dropFirst(2).map { Optional($0) }
        self.rowLineCells = parsedRows.map { Optional($0) }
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
        rowLines.insert(nil, at: index)
        rowLineCells.insert(nil, at: index)
        return true
    }

    @discardableResult public mutating func removeRow(at index: Int) -> Bool {
        guard rows.indices.contains(index) else { return false }
        rows.remove(at: index)
        rowLines.remove(at: index)
        rowLineCells.remove(at: index)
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
        let headerOutput = headers == originalHeaders ? headerLine : Self.indent(headerLine) + Self.renderRow(headers)
        let delimiterOutput = alignments == originalAlignments ? originalDelimiter : Self.indent(originalDelimiter) + Self.renderRow(delimiter)
        let rowsOutput: [String] = rows.indices.map { index in
            let oldLine = rowLines[index]
            if let oldLine, rowLineCells[index] == rows[index] { return oldLine }
            let prefix = oldLine.map { Self.indent($0) } ?? Self.indent(originalDelimiter)
            return prefix + Self.renderRow(rows[index])
        }
        let output = [headerOutput, delimiterOutput] + rowsOutput
        return output.joined(separator: newline) + (hasTerminalNewline ? newline : "")
    }

    private static func indent(_ line: String) -> String {
        String(line.prefix { $0 == " " || $0 == "\t" })
    }

    private static func renderRow(_ cells: [String]) -> String {
        "| " + cells.map(escapePipes).joined(separator: " | ") + " |"
    }

    private static func escapePipes(_ cell: String) -> String {
        let chars = Array(cell.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " "))
        var result = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" {
                result.append(chars[i])
                i += 1
                if i < chars.count { result.append(chars[i]); i += 1 }
                continue
            }
            if chars[i] == "|" { result.append("\\") }
            result.append(chars[i])
            i += 1
        }
        return result
    }

    /// GFM splits a row at every pipe without a backslash before it, also inside code spans.
    private static func parseRow(_ line: String) -> [String]? {
        let chars = Array(line.trimmingCharacters(in: .whitespaces))
        var boundaries: [Int] = []
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" { i += min(2, chars.count - i); continue }
            if chars[i] == "|" { boundaries.append(i) }
            i += 1
        }
        return cells(in: chars, boundaries: boundaries)
    }

    /// Older notes may hold an unescaped pipe inside a closed code span; retry with those spans shielded.
    private static func parseRow(_ line: String, columns: Int) -> [String]? {
        let gfm = parseRow(line)
        if gfm?.count == columns { return gfm }
        let codeAware = parseRowTreatingCodeSpans(line)
        if codeAware?.count == columns { return codeAware }
        return gfm ?? codeAware
    }

    private static func parseRowTreatingCodeSpans(_ line: String) -> [String]? {
        let chars = Array(line.trimmingCharacters(in: .whitespaces))
        var runs: [(start: Int, length: Int)] = []
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" {
                i += min(2, chars.count - i)
            } else if chars[i] == "`" {
                let start = i
                while i < chars.count && chars[i] == "`" { i += 1 }
                runs.append((start, i - start))
            } else {
                i += 1
            }
        }
        var nextSame = [Int?](repeating: nil, count: runs.count)
        var lastByLength: [Int: Int] = [:]
        for index in stride(from: runs.count - 1, through: 0, by: -1) {
            let length = runs[index].length
            nextSame[index] = lastByLength[length]
            lastByLength[length] = index
        }
        var boundaries: [Int] = []
        var runIndex = 0
        i = 0
        while i < chars.count {
            if chars[i] == "\\" { i += min(2, chars.count - i); continue }
            if chars[i] == "`", runIndex < runs.count, runs[runIndex].start == i {
                let run = runs[runIndex]
                if let close = nextSame[runIndex] {
                    i = runs[close].start + runs[close].length
                    runIndex = close + 1
                } else {
                    i = run.start + run.length
                    runIndex += 1
                }
                continue
            }
            if chars[i] == "|" { boundaries.append(i) }
            i += 1
        }
        return cells(in: chars, boundaries: boundaries)
    }

    private static func cells(in chars: [Character], boundaries: [Int]) -> [String]? {
        guard !boundaries.isEmpty else { return nil }
        let hasLeading = boundaries.first == 0
        let hasTrailing = boundaries.last == chars.count - 1
        var result: [String] = []
        var start = hasLeading ? 1 : 0
        for (index, boundary) in boundaries.enumerated() {
            if hasLeading && index == 0 { continue }
            result.append(String(chars[start..<boundary]).trimmingCharacters(in: .whitespaces))
            if hasTrailing && index == boundaries.count - 1 { continue }
            start = boundary + 1
        }
        if !hasTrailing {
            result.append(String(chars[start..<chars.count]).trimmingCharacters(in: .whitespaces))
        }
        return result.isEmpty ? nil : result
    }
}
