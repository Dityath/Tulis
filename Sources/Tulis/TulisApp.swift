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

/// DocumentGroup creates an untitled document on launch even when the app was launched
/// to open files (Finder, `open`, or the `tulis` command), and it never asks
/// `applicationShouldOpenUntitledFile`. Once launch-time documents have opened, close
/// any untitled document that is still pristine, so only the requested files remain.
@MainActor
final class TulisAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Opening the requested files can finish after launch; check a few times.
        for delay in [0.3, 1.0, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { Self.closePristineUntitledDocuments() }
            }
        }
    }

    static func closePristineUntitledDocuments(in controller: NSDocumentController = .shared) {
        let documents = controller.documents
        guard documents.contains(where: { $0.fileURL != nil }) else { return }
        // Never autosaved and unedited: nothing the user typed or restored can be lost.
        for document in documents where document.fileURL == nil
            && document.autosavedContentsFileURL == nil && !document.isDocumentEdited {
            document.close()
        }
    }
}

@main
struct TulisApp: App {
    @NSApplicationDelegateAdaptor(TulisAppDelegate.self) private var appDelegate

    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            DocumentEditorView(text: file.$document.text, documentURL: file.fileURL)
                .frame(minWidth: 480, minHeight: 360)
        }
        .defaultSize(width: 960, height: 720)
        .commands { EditorCommands() }
    }
}
