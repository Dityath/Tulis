import AppKit
import TulisCore

/// Read-only block content. Editing always returns to the canonical source editor.
@MainActor
final class MarkdownBlockPreview {
    enum Content {
        case table(MarkdownTable)
        case image(NSImage?, alt: String, status: String)
        case code(String, language: String?)
    }

    let content: Content
    var onEdit: () -> Void
    private(set) var cells: [[NSAttributedString]] = []
    private var measuredRows: (width: CGFloat, heights: [CGFloat])?
    private var measuredCode: (width: CGFloat, height: CGFloat)?
    private(set) var codeMeasurementCount = 0
    private var cachedFallback: (width: CGFloat, image: NSImage)?
    private var drawingView: MarkdownBlockPreviewView?
    private(set) var codeText: NSAttributedString?
    static let toolbarHeight: CGFloat = 32
    static let padding: CGFloat = 10

    init(content: Content, onEdit: @escaping () -> Void) {
        self.content = content
        self.onEdit = onEdit
        switch content {
        case .table(let table):
            cells = ([table.headers] + table.rows).enumerated().map { row, values in
                values.enumerated().map { column, value in
                    Self.inlineText(value, header: row == 0, alignment: table.alignments[column])
                }
            }
        case .code(let source, let language):
            let text = NSMutableAttributedString(string: source, attributes: [
                .font: EditorTheme.codeFont, .foregroundColor: NSColor.labelColor,
            ])
            for token in CodeSyntaxHighlighter.tokens(in: source, language: language) {
                text.addAttribute(.foregroundColor, value: EditorTheme.codeTokenColor(token.kind), range: token.range)
            }
            codeText = text
        case .image: break
        }
    }

    var title: String {
        switch content {
        case .table: return "Table"
        case .image: return "Image"
        case .code(_, let language): return language?.isEmpty == false ? language! : "Code"
        }
    }

    var accessibilityText: String {
        switch content {
        case .table: return cells.map { $0.map(\.string).joined(separator: ", ") }.joined(separator: "\n")
        case .image(_, let alt, let status): return alt.isEmpty ? status : alt
        case .code(let source, _): return source
        }
    }

    func rowHeights(width: CGFloat) -> [CGFloat] {
        if let measuredRows, measuredRows.width == width { return measuredRows.heights }
        let columnWidth = max(1, width / CGFloat(max(1, cells.first?.count ?? 1)) - 2 * Self.padding)
        let heights = cells.map { row in
            max(38, (row.map { Self.textHeight($0, width: columnWidth) }.max() ?? 0) + 16)
        }
        measuredRows = (width, heights)
        return heights
    }

    func cellRect(row: Int, column: Int, width: CGFloat) -> NSRect? {
        guard cells.indices.contains(row), cells[row].indices.contains(column) else { return nil }
        let heights = rowHeights(width: width)
        let columnWidth = width / CGFloat(cells[row].count)
        return NSRect(x: CGFloat(column) * columnWidth,
                      y: Self.toolbarHeight + heights.prefix(row).reduce(0, +),
                      width: columnWidth, height: heights[row])
    }

    func cell(at point: NSPoint, width: CGFloat) -> (row: Int, column: Int)? {
        guard !cells.isEmpty, width > 0, point.x >= 0, point.x < width, point.y >= Self.toolbarHeight else { return nil }
        let column = min(cells[0].count - 1, Int(point.x / (width / CGFloat(cells[0].count))))
        var top = Self.toolbarHeight
        for (row, height) in rowHeights(width: width).enumerated() {
            if point.y < top + height { return (row, column) }
            top += height
        }
        return nil
    }

    func height(width: CGFloat) -> CGFloat {
        let body: CGFloat
        switch content {
        case .table: body = rowHeights(width: width).reduce(0, +)
        case .image(let image, _, _):
            body = image.map { $0.size.height * min(1, width / max(1, $0.size.width)) } ?? 88
        case .code:
            let textWidth = max(1, width - 20)
            if let measuredCode, measuredCode.width == width {
                body = measuredCode.height
            } else {
                let height = max(28, Self.textHeight(codeText!, width: textWidth)) + 20
                measuredCode = (width, height)
                codeMeasurementCount += 1
                body = height
            }
        }
        return Self.toolbarHeight + body + 2
    }

    private static func textHeight(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }

    private static func inlineText(_ source: String, header: Bool, alignment: TableAlignment) -> NSAttributedString {
        // Inline-only parsing preserves literal punctuation and escaped table pipes.
        let parsed = (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(source)
        let text = NSMutableAttributedString(attributedString: NSAttributedString(parsed))
        let full = NSRange(location: 0, length: text.length)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 3
        switch alignment {
        case .none, .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        }
        text.addAttributes([.font: NSFont.systemFont(ofSize: 14, weight: header ? .semibold : .regular),
                            .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph], range: full)
        var offset = 0
        for run in parsed.runs {
            let length = String(parsed.characters[run.range]).utf16.count
            let range = NSRange(location: offset, length: length)
            let intent = run.inlinePresentationIntent ?? []
            var font = NSFont.systemFont(ofSize: 14, weight: header || intent.contains(.stronglyEmphasized) ? .semibold : .regular)
            if intent.contains(.code) {
                font = .monospacedSystemFont(ofSize: 13, weight: .regular)
                text.addAttribute(.backgroundColor, value: NSColor.quaternarySystemFill, range: range)
            }
            if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            text.addAttribute(.font, value: font, range: range)
            if intent.contains(.strikethrough) { text.addAttribute(.strikethroughStyle, value: 1, range: range) }
            if let link = run.link { text.addAttributes([.link: link, .foregroundColor: NSColor.linkColor], range: range) }
            offset += length
        }
        return text
    }

    func fallbackImage(width: CGFloat) -> NSImage {
        if let cachedFallback, cachedFallback.width == width { return cachedFallback.image }
        let reference = BlockMainThreadReference(self)
        let size = NSSize(width: width, height: height(width: width))
        let image = NSImage(size: size, flipped: true) { rect in
            MainActor.assumeIsolated {
                guard let preview = reference.value else { return false }
                let view = preview.drawingView ?? MarkdownBlockPreviewView(preview: preview, width: rect.width, showsControls: false)
                preview.drawingView = view
                view.setFrameSize(NSSize(width: rect.width, height: rect.height))
                view.draw(rect)
                return true
            }
        }
        image.cacheMode = .never
        cachedFallback = (width, image)
        return image
    }

    func makeView(width: CGFloat) -> NSView { MarkdownBlockPreviewView(preview: self, width: width) }
}

@MainActor
final class MarkdownBlockAttachment: MarkdownPreviewAttachment {
    var sourceRange: NSRange
    init(preview: MarkdownBlockPreview, sourceRange: NSRange) {
        self.sourceRange = sourceRange
        super.init(preview: preview)
        if case .image(let image?, _, _) = preview.content { self.image = image }
        else { image = preview.fallbackImage(width: 680) }
        bounds = CGRect(x: 0, y: 0, width: 680, height: preview.height(width: 680))
    }
    required init?(coder: NSCoder) { nil }

}

@MainActor
class MarkdownPreviewAttachment: NSTextAttachment {
    let preview: MarkdownBlockPreview

    init(preview: MarkdownBlockPreview) {
        self.preview = preview
        super.init(data: nil, ofType: nil)
        allowsTextAttachmentView = false
    }
    required init?(coder: NSCoder) { nil }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation, textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        let width = max(1, min(textContainer?.size.width ?? 680, proposedLineFragment.width))
        let reference = BlockMainThreadReference(self)
        return MainActor.assumeIsolated {
            CGRect(x: 0, y: 0, width: width, height: reference.value?.preview.height(width: width) ?? 32)
        }
    }

    override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> NSImage? {
        let reference = BlockMainThreadReference(self)
        return MainActor.assumeIsolated { reference.value?.preview.fallbackImage(width: max(1, imageBounds.width)) }
    }
}

@MainActor
private final class MarkdownBlockPreviewView: NSView {
    /// Standalone views (with controls) own their preview; the cached drawing view is owned
    /// by the preview and only references it weakly to avoid a retain cycle.
    private let ownedPreview: MarkdownBlockPreview?
    private weak var weakPreview: MarkdownBlockPreview?
    private let toolbar: EditorBlockToolbar?
    override var isFlipped: Bool { true }

    init(preview: MarkdownBlockPreview, width: CGFloat, showsControls: Bool = true) {
        ownedPreview = showsControls ? preview : nil
        weakPreview = preview
        toolbar = showsControls ? EditorBlockToolbar(preview: preview) : nil
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: preview.height(width: width)))
        if let toolbar { addSubview(toolbar) }
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        toolbar?.frame = CGRect(x: 0, y: 0, width: bounds.width, height: MarkdownBlockPreview.toolbarHeight)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let preview = weakPreview else { return }
        let top = MarkdownBlockPreview.toolbarHeight
        switch preview.content {
        case .table:
            let widths = bounds.width / CGFloat(max(1, preview.cells.first?.count ?? 1))
            var y = top
            let heights = preview.rowHeights(width: bounds.width)
            for (row, cells) in preview.cells.enumerated() {
                let height = heights[row]
                if row == 0 {
                    NSColor.quaternarySystemFill.setFill()
                    NSRect(x: 0, y: y, width: bounds.width, height: height).fill()
                }
                for (column, text) in cells.enumerated() {
                    let rect = NSRect(x: CGFloat(column) * widths + 10, y: y + 8, width: max(1, widths - 20), height: height - 16)
                    text.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
                }
                NSColor.separatorColor.setFill()
                NSRect(x: 0, y: y + height - 0.5, width: bounds.width, height: 0.5).fill()
                y += height
            }
        case .image(let image, let alt, let status):
            if let image {
                let scale = min(1, bounds.width / max(1, image.size.width))
                let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: NSRect(x: (bounds.width - size.width) / 2, y: top, width: size.width, height: size.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                let message = alt.isEmpty ? status : "\(alt)\n\(status)"
                (message as NSString).draw(in: NSRect(x: 10, y: top + 16, width: max(1, bounds.width - 20), height: 64),
                                          withAttributes: [.font: EditorTheme.bodyFont, .foregroundColor: NSColor.secondaryLabelColor])
            }
        case .code:
            NSColor.quaternarySystemFill.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: top, width: bounds.width, height: bounds.height - top), xRadius: 6, yRadius: 6).fill()
            (preview.title as NSString).draw(at: NSPoint(x: 10, y: 8), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])
            preview.codeText?.draw(with: NSRect(x: 10, y: top + 10, width: max(1, bounds.width - 20), height: bounds.height - top - 20),
                                   options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }
}

/// AppKit invokes attachment layout/provider callbacks on the UI thread. A weak
/// reference bridges their nonisolated Objective-C signatures without retaining views.
final class BlockMainThreadReference<Value: AnyObject>: @unchecked Sendable {
    weak var value: Value?
    init(_ value: Value) { self.value = value }
}
