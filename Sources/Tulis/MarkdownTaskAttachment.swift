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
        allowsTextAttachmentView = true
        bounds = CGRect(x: 0, y: -3, width: 20, height: 20)
    }

    required init?(coder: NSCoder) { nil }

    override func viewProvider(for parentView: NSView?, location: NSTextLocation, textContainer: NSTextContainer?) -> NSTextAttachmentViewProvider? {
        MarkdownTaskAttachmentProvider(
            textAttachment: self,
            parentView: parentView,
            textLayoutManager: textContainer?.textLayoutManager,
            location: location
        )
    }
}

private final class MarkdownTaskAttachmentProvider: NSTextAttachmentViewProvider {
    override func loadView() {
        let box = ProviderReference(self)
        MainActor.assumeIsolated {
            guard let provider = box.value,
                  let attachment = provider.textAttachment as? MarkdownTaskAttachment else { return }
            let button = NSButton(checkboxWithTitle: "", target: attachment, action: #selector(MarkdownTaskAttachment.toggleTask))
            button.state = attachment.checked ? .on : .off
            button.setAccessibilityLabel(attachment.checked ? "Mark task incomplete" : "Mark task complete")
            button.toolTip = attachment.checked ? "Mark task incomplete" : "Mark task complete"
            button.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
            provider.view = button
        }
    }
}

/// AppKit invokes `loadView` on the main thread; this weak box lets the synchronous
/// actor assertion avoid transferring the provider itself across isolation domains.
private final class ProviderReference: @unchecked Sendable {
    weak var value: MarkdownTaskAttachmentProvider?
    init(_ value: MarkdownTaskAttachmentProvider) { self.value = value }
}

private extension MarkdownTaskAttachment {
    @objc func toggleTask() { onToggle() }
}
