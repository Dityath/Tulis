import SwiftUI

/// Owns the command target so menu commands observe the same instance the editor drives.
struct DocumentEditorView: View {
    @Binding var text: String
    var documentURL: URL?
    @StateObject private var commandTarget = EditorCommandTarget()

    var body: some View {
        MarkdownEditor(text: $text, documentURL: documentURL, commandTarget: commandTarget)
            .focusedObject(commandTarget)
    }
}

@main
struct TulisApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            DocumentEditorView(text: file.$document.text, documentURL: file.fileURL)
                .frame(minWidth: 480, minHeight: 360)
        }
        .commands { EditorCommands() }
    }
}
