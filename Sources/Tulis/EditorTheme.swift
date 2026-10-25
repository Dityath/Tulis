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

    static var codeBlockAttributes: [NSAttributedString.Key: Any] {
        [.font: codeFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: codeParagraph]
    }

    static func codeTokenColor(_ kind: CodeToken.Kind) -> NSColor {
        switch kind {
        case .keyword: .systemPurple
        case .string: .systemRed
        case .comment, .operator: .secondaryLabelColor
        case .number: .systemOrange
        case .type: .systemTeal
        case .function: .systemBlue
        case .property: .systemIndigo
        }
    }
}
