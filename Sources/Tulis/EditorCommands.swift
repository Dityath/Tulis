import AppKit
import SwiftUI
import TulisCore

@MainActor
final class EditorCommandTarget: ObservableObject {
    weak var coordinator: MarkdownEditor.Coordinator?
    @Published private(set) var isActive = false
    @Published private(set) var hasSelection = false

    func update(isActive: Bool, hasSelection: Bool) {
        if self.isActive != isActive { self.isActive = isActive }
        if self.hasSelection != hasSelection { self.hasSelection = hasSelection }
    }

    func perform(_ command: MarkdownCommand) { coordinator?.perform(command) }
}

struct EditorCommands: Commands {
    @FocusedObject private var editor: EditorCommandTarget?

    var body: some Commands {
        CommandMenu("Format") {
            Button("Bold") { editor?.perform(.bold) }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(editor?.isActive != true || editor?.hasSelection != true)
            Button("Italic") { editor?.perform(.italic) }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(editor?.isActive != true || editor?.hasSelection != true)
            Button("Link…") { editor?.perform(.link) }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(editor?.isActive != true)
        }
        CommandMenu("Paragraph") {
            ForEach(1...6, id: \.self) { level in
                Button("Heading \(level)") { editor?.perform(.heading(level)) }
                    .keyboardShortcut(KeyEquivalent(Character(String(level))), modifiers: .command)
                    .disabled(editor?.isActive != true)
            }
            Button("Paragraph") { editor?.perform(.paragraph) }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(editor?.isActive != true)
        }
    }
}
