import AppKit
import SwiftUI

/// Owns the command target so menu commands observe the same instance the editor drives.
struct DocumentEditorView: View {
    @Binding var text: String
    var documentURL: URL?
    @StateObject private var commandTarget = EditorCommandTarget()

    var body: some View {
        MarkdownEditor(text: $text, documentURL: documentURL, commandTarget: commandTarget)
            .focusedObject(commandTarget)
            .background(WindowCanvas())
    }
}

private struct WindowCanvas: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowCanvasView { WindowCanvasView() }
    func updateNSView(_ view: WindowCanvasView, context: Context) { view.configureWindow() }
}

private final class WindowCanvasView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowPresentationDidChange(_:)), name: name, object: window)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(windowPresentationDidChange(_:)),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        configureWindow()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func windowPresentationDidChange(_ notification: Notification) {
        configureWindow()
        // SwiftUI/AppKit may restore titlebar properties later in activation.
        DispatchQueue.main.async { [weak self] in self?.configureWindow() }
    }

    func configureWindow() {
        guard let window else { return }
        EditorTheme.configure(window: window)
    }
}

@main
struct TulisApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            DocumentEditorView(text: file.$document.text, documentURL: file.fileURL)
                .frame(minWidth: 480, minHeight: 360)
        }
        .defaultSize(width: 960, height: 720)
        .commands { EditorCommands() }
    }
}
