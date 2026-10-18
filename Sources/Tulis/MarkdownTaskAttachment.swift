@preconcurrency import AppKit

@MainActor
final class MarkdownTaskAttachment: NSTextAttachment {
    let checked: Bool
    /// Rebound on every render so a reused attachment toggles the current source range.
    var onToggle: () -> Void

    init(checked: Bool, onToggle: @escaping () -> Void) {
        self.checked = checked
        self.onToggle = onToggle
        super.init(data: nil, ofType: nil)
        allowsTextAttachmentView = false
        image = Self.checkboxImage(checked: checked)
        bounds = CGRect(x: 0, y: -3, width: 20, height: 20)
    }

    required init?(coder: NSCoder) { nil }

    private static func checkboxImage(checked: Bool) -> NSImage {
        let size = NSSize(width: 20, height: 20)
        let image = NSImage(size: size)
        image.lockFocus()

        let drawingView = NSView(frame: CGRect(origin: .zero, size: size))
        let cell = NSButtonCell(textCell: "")
        cell.setButtonType(.switch)
        cell.controlSize = .small
        cell.state = checked ? .on : .off
        cell.draw(withFrame: CGRect(origin: .zero, size: size), in: drawingView)

        image.unlockFocus()
        return image
    }
}
