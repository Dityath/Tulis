import AppKit
import TulisCore

@MainActor
enum EditorTheme {
    static let bodyFont = NSFont.systemFont(ofSize: 16)
    static let codeFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
    static let canvasColor = NSColor.textBackgroundColor
    static let quoteTextColor = adaptiveLabelColor(alpha: 0.68)
    static let syntaxMarkerColor = adaptiveLabelColor(alpha: 0.55)
    nonisolated static var codeBackgroundColor: NSColor { .quaternarySystemFill }
    nonisolated static let codeCornerRadius: CGFloat = 6
    nonisolated static let codeBlockHorizontalPadding: CGFloat = 10
    static let maxContentWidth: CGFloat = 720
    static let minimumHorizontalInset: CGFloat = 28
    static let verticalInset: CGFloat = 40

    private static let headingSizes: [Int: CGFloat] = [1: 32, 2: 25, 3: 20, 4: 18, 5: 16, 6: 15]

    static func headingFont(level: Int) -> NSFont {
        let size = headingSizes[level] ?? bodyFont.pointSize
        return .systemFont(ofSize: size, weight: level == 1 ? .bold : .semibold)
    }

    private static func adaptiveLabelColor(alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(calibratedWhite: isDark ? 1 : 0, alpha: alpha)
        }
    }

    static let bodyParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        style.paragraphSpacing = 10
        return style
    }()

    static let codeParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 0
        return style
    }()

    static let quoteParagraph: NSParagraphStyle = {
        let style = bodyParagraph.mutableCopy() as! NSMutableParagraphStyle
        style.firstLineHeadIndent = 20
        style.headIndent = 20
        style.tailIndent = -12
        return style
    }()

    static func headingParagraph(level: Int) -> NSParagraphStyle {
        let style = bodyParagraph.mutableCopy() as! NSMutableParagraphStyle
        style.lineSpacing = 2
        style.paragraphSpacingBefore = level <= 2 ? 14 : 10
        style.paragraphSpacing = 8
        return style
    }

    static func canvasInsets(viewportWidth: CGFloat) -> NSSize {
        let centeredInset = (viewportWidth - maxContentWidth) / 2
        let horizontal = viewportWidth.isFinite && viewportWidth > 0
            ? max(minimumHorizontalInset, centeredInset)
            : minimumHorizontalInset
        return NSSize(width: horizontal, height: verticalInset)
    }

    static func configure(window: NSWindow) {
        guard window.styleMask.contains(.titled) else { return }
        if !window.styleMask.contains(.fullSizeContentView) { window.styleMask.insert(.fullSizeContentView) }
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.titleVisibility = .hidden
        window.backgroundColor = canvasColor
    }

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
                storage.addAttributes([
                    .font: headingFont(level: level),
                    .paragraphStyle: headingParagraph(level: level),
                ], range: span.range)
            case .strong:
                convertFonts(in: storage, range: span.range) { NSFontManager.shared.convert($0, toHaveTrait: .boldFontMask) }
            case .emphasis:
                convertFonts(in: storage, range: span.range) { NSFontManager.shared.convert($0, toHaveTrait: .italicFontMask) }
            case .strikethrough:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.range)
            case .inlineCode:
                convertFonts(in: storage, range: span.range) { _ in codeFont }
            case .codeBlock:
                storage.addAttributes([
                    .font: codeFont,
                    .paragraphStyle: codeParagraph,
                ], range: span.range)
            case .link:
                storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: span.range)
            case .blockQuote:
                storage.addAttributes([
                    .foregroundColor: quoteTextColor,
                    .paragraphStyle: quoteParagraph,
                ], range: span.range)
            case .syntaxMarker:
                break
            }
        }

        for span in spans where span.kind == .syntaxMarker && NSMaxRange(span.range) <= storage.length {
            storage.addAttribute(.foregroundColor, value: syntaxMarkerColor, range: span.range)
        }
    }

    private static func convertFonts(in storage: NSTextStorage, range: NSRange, _ transform: (NSFont) -> NSFont) {
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = value as? NSFont ?? bodyFont
            storage.addAttribute(.font, value: transform(font), range: subrange)
        }
    }
}
