import AppKit
import TulisCore

/// Image import, including the deferred import that waits for a first save.
extension MarkdownEditor.Coordinator {
    func importImage(_ data: Data, ext: String, at selection: NSRange) {
        guard !isMarkedTextActive else { return }
        guard let view = textView else { return }
        view.finishTableCellEditing()
        guard let projection else { return }
        let sourceRange = sourceRange(forDisplayRange: selection, projection: projection)
        guard let documentURL else {
            let alert = NSAlert(); alert.messageText = "Save this document before adding an image."; alert.addButton(withTitle: "Save…"); alert.addButton(withTitle: "Cancel")
            if presentAlert(alert) == .alertFirstButtonReturn {
                if let document = textView?.window.flatMap({ NSDocumentController.shared.document(for: $0) }) {
                    // Armed only once the save actually succeeds (see document(_:didSave:contextInfo:)).
                    pendingSaveImport = (data, ext, sourceRange)
                    document.save(withDelegate: self, didSave: #selector(document(_:didSave:contextInfo:)), contextInfo: nil)
                } else {
                    pendingImageImport = (data, ext, sourceRange, Date())
                    pendingImageImportIsUnconfirmed = true
                    NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
                }
            }
            return
        }
        do {
            let asset = try MarkdownAssetStore().importImage(data: data, fileExtension: ext, documentURL: documentURL)
            presentation.invalidateAssets()
            apply(TextEdit(range: sourceRange, replacement: asset.markdown), selection: NSRange(location: sourceRange.location + asset.markdown.utf16.count, length: 0))
        } catch let error as MarkdownAssetStore.AssetError {
            let alert = NSAlert()
            switch error {
            case .unableToRemoveLocation:
                alert.messageText = "The photo's location could not be removed, so the photo was not added."
            default:
                alert.messageText = "Could not add this image."
            }
            alert.informativeText = "The document was left unchanged."
            _ = presentAlert(alert)
        } catch {
            let alert = NSAlert(); alert.messageText = "Could not add this image."; alert.informativeText = "The document was left unchanged."; _ = presentAlert(alert)
        }
    }

    @objc func document(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        guard let saved = pendingSaveImport else { return }
        pendingSaveImport = nil
        guard didSave, document.fileURL != nil else { return }
        pendingImageImport = (saved.data, saved.ext, saved.range, Date())
        pendingImageImportIsUnconfirmed = false
        scheduleCompletePendingImageImport()
    }

    /// Runs on the next main turn so the import never writes state during a SwiftUI view update.
    func scheduleCompletePendingImageImport() {
        guard pendingImageImport != nil else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.completePendingImageImport() }
        }
    }

    static func range(_ range: NSRange, after edit: TextEdit) -> NSRange? {
        if NSMaxRange(edit.range) <= range.location {
            let location = range.location + edit.replacement.utf16.count - edit.range.length
            return NSRange(location: location, length: range.length)
        }
        if NSMaxRange(range) <= edit.range.location { return range }
        return nil
    }

    func completePendingImageImport() {
        guard pendingImageImport != nil else { return }
        guard documentURL != nil, !isMarkedTextActive else { return }
        textView?.finishTableCellEditing()
        guard let pending = pendingImageImport else { return }
        pendingImageImport = nil
        pendingImageImportIsUnconfirmed = false
        guard Date().timeIntervalSince(pending.date) < Self.pendingImportLifetime,
              NSMaxRange(pending.range) <= (source as NSString).length,
              let projection, let view = textView else { return }
        // importImage maps display ranges; convert the saved source range back.
        let display = projection.displayRange(forSourceRange: pending.range) ?? view.selectedRange()
        importImage(pending.data, ext: pending.ext, at: display)
    }
}
