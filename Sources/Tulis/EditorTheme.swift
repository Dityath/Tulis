import AppKit
import TulisCore

@MainActor
enum EditorTheme {
    static let bodyFont = NSFont.systemFont(ofSize: 15)
    static let codeFontSize: CGFloat = 13.5
    static let headingSizes: [Int: CGFloat] = [1: 28, 2: 22, 3: 18, 4: 16, 5: 15, 6: 14]

    static let bodyParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 8
        return style
    }()

    static let quoteParagraph: NSParagraphStyle = {
        let style = bodyParagraph.mutableCopy() as! NSMutableParagraphStyle
        style.firstLineHeadIndent = 16
        style.headIndent = 16
        return style
    }()

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: bodyParagraph,
        ]
    }

    /// Applies styling for ordinary source text. Projected renderers should map spans
    /// through `MarkdownProjection` before calling this so hidden delimiters stay hidden.
    static func apply(_ spans: [MarkdownSpan], to storage: NSTextStorage) {
        let whole = NSRange(location: 0, length: storage.length)
        storage.setAttributes(baseAttributes, range: whole)

        for span in spans where span.kind != .syntaxMarker {
            guard NSMaxRange(span.range) <= storage.length else { continue }
            switch span.kind {
            case .heading(let level):
                let size = headingSizes[level] ?? bodyFont.pointSize
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size, weight: .bold), range: span.range)
            case .strong:
                convertFonts(in: storage, range: span.range) { NSFontManager.shared.convert($0, toHaveTrait: .boldFontMask) }
            case .emphasis:
                convertFonts(in: storage, range: span.range) { NSFontManager.shared.convert($0, toHaveTrait: .italicFontMask) }
            case .strikethrough:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.range)
            case .inlineCode:
                convertFonts(in: storage, range: span.range) { _ in .monospacedSystemFont(ofSize: codeFontSize, weight: .regular) }
                storage.addAttribute(.backgroundColor, value: NSColor.quaternarySystemFill, range: span.range)
            case .codeBlock:
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: codeFontSize, weight: .regular),
                    .backgroundColor: NSColor.quaternarySystemFill,
                ], range: span.range)
            case .link:
                storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: span.range)
            case .blockQuote:
                storage.addAttributes([
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: quoteParagraph,
                ], range: span.range)
            case .syntaxMarker:
                break
            }
        }

        for span in spans where span.kind == .syntaxMarker && NSMaxRange(span.range) <= storage.length {
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: span.range)
        }
    }

    private static func convertFonts(in storage: NSTextStorage, range: NSRange, _ transform: (NSFont) -> NSFont) {
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = value as? NSFont ?? bodyFont
            storage.addAttribute(.font, value: transform(font), range: subrange)
        }
    }
}
