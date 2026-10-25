import AppKit
import TulisCore

@MainActor
final class MarkdownTableAttachment: NSTextAttachment {
    let session: MarkdownTableSession
    let preview: MarkdownBlockPreview
    var sourceRange: NSRange { session.sourceRange }
    var table: MarkdownTable { session.table }

    init(session: MarkdownTableSession) {
        self.session = session
        preview = MarkdownBlockPreview(content: .table(session.table), onEdit: {})
        super.init(data: nil, ofType: nil)
        allowsTextAttachmentView = false
        bounds = CGRect(x: 0, y: 0, width: 680, height: preview.height(width: 680))
        image = preview.fallbackImage(width: 680)
    }
    required init?(coder: NSCoder) { nil }

    func makeHostView() -> NSView { preview.makeView(width: bounds.width) }
    func replace(with updated: MarkdownTable) { session.commit(updated) }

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

/// Ordinal identity and the latest source range survive edits above the table.
@MainActor
final class MarkdownTableSession {
    private(set) var sourceRange: NSRange
    private(set) var table: MarkdownTable
    private var onReplaceSource: (NSRange, String) -> Void

    init(table: MarkdownTable, sourceRange: NSRange, onReplaceSource: @escaping (NSRange, String) -> Void) {
        self.table = table
        self.sourceRange = sourceRange
        self.onReplaceSource = onReplaceSource
    }

    func update(table: MarkdownTable, sourceRange: NSRange, onReplaceSource: @escaping (NSRange, String) -> Void) {
        self.sourceRange = sourceRange
        self.table = table
        self.onReplaceSource = onReplaceSource
    }

    func commit(_ table: MarkdownTable) {
        guard table != self.table else { return }
        onReplaceSource(sourceRange, table.serialized())
    }
}
