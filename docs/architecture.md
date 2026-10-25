# Editor architecture

Tulis is a SwiftUI document app with an AppKit TextKit 2 editor. `TulisCore`
handles Markdown analysis, range mapping, edit operations, tables, assets, and encoding.
`Sources/Tulis` handles documents, views, native interactions, and menus.

For build commands and the repository layout, see the [development guide](development.md).

## Source and presentation

The Markdown string is the source of truth. `MarkdownAnalysis` uses swift-markdown;
`MarkdownProjection` maps source UTF-16 ranges to the presentation. Inline syntax
is hidden outside the selection. Attachments are presentation, not document content.

`EditorPresentation` builds attributed text. `TextStorageDiff` applies local changes
and preserves unchanged attachments. `ScrollAnchor` compensates for layout changes.
Document parsing/projection still runs in full during edits, but analysis is cached,
the render key ignores plain paragraphs, and attribute sync is limited to a proven dirty
range (full sync is the fallback). Performance numbers and measurement methods are in the
[baseline](perf-baseline.md).

`MarkdownEditor.Coordinator` is split across `MarkdownEditor` plus `+Input`, `+Blocks`,
`+ImageImport`, and `+History` files. Undo stores fragment edits (inverse `TextEdit`s
computed by `SourceDiff`) instead of full-document snapshots.

## Blocks and table cells

Tables, images, and code render through attachments with overlay controls in
`EditorTextView`. The Markdown icon explicitly opens the block source; Done returns
to the preview. Edit mode stays open when the syntax is temporarily invalid.

Clicking a table cell opens a native `TableCellEditor` over the cell. IME-committed
changes immediately update the table range in the source and document binding; full
rendering is deferred during the cell session. Each session records one source Undo.
Tab/Shift+Tab moves between cells, while structural table changes are made in Markdown.

`TableCellTextView` forwards Undo/Redo actions to the document without creating a
second native Undo history. Source ranges and revisions are preserved when a session
ends or the block changes.

## Documents and input

`MarkdownDocument` is a `FileDocument`: saving writes a value snapshot, so cell edits
must be published while typing, before save/autosave takes the snapshot.
`TextFileEncoding` preserves encoding/BOM; text that cannot be written in the original
encoding is saved as UTF-8. New documents use UTF-8 without a BOM.

IME composition defers projection and rejects source mutations from other commands.
External source replacement cancels composition before rendering the new source.
Local image import copies the asset to the document's companion folder; Undo removes
the reference, not the asset file.

## Verification

Run `scripts/test.sh` for the core and native suites, `scripts/perf.sh` for isolated
performance measurements, and `scripts/bundle.sh` for the packaged app. Tests use an
AppKit harness; their results do not replace [manual testing](priority-1-verification.md)
for save, close, autosave, real IME input, and app switching.
