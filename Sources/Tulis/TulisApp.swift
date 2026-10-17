import SwiftUI

@main
struct TulisApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            MarkdownEditor(text: file.$document.text)
                .frame(minWidth: 480, minHeight: 360)
        }
    }
}
