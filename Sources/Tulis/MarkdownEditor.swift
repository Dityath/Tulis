import AppKit
import SwiftUI
import TulisCore

/// TextKit 2 `NSTextView` that keeps Markdown as plain text and restyles it live.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        let textView = scrollView.documentView as! NSTextView
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.textContainerInset = NSSize(width: 48, height: 32)
        textView.font = EditorTheme.bodyFont
        textView.typingAttributes = EditorTheme.baseAttributes
        textView.delegate = context.coordinator
        textView.string = text

        context.coordinator.textView = textView
        context.coordinator.restyle()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = context.coordinator.textView, textView.string != text else { return }
        textView.string = text
        context.coordinator.restyle()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        weak var textView: NSTextView?

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            text.wrappedValue = textView.string
            restyle()
        }

        func restyle() {
            guard let textView, let storage = textView.textStorage else { return }
            let spans = MarkdownHighlighter.spans(in: storage.string)
            storage.beginEditing()
            EditorTheme.apply(spans, to: storage)
            storage.endEditing()
            textView.typingAttributes = EditorTheme.baseAttributes
        }
    }
}
