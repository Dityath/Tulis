# Native app manual verification

Status: **pending native macOS GUI run**. Automated core/native tests and builds provide regression coverage, but do not establish end-to-end behavior in the packaged app. Record app version/commit, macOS version, result, and any issue for each check below after running the app with [the fixture](fixtures/priority-1.md). Do not mark a check passed based on source tests alone.

Build with `scripts/bundle.sh`, then open `build/Tulis.app`. Copy the entire
`docs/fixtures/` directory to a temporary location so the relative `sample.png`
reference still resolves and edits do not modify repository fixtures. Open the
copied `priority-1.md`, then exercise the UI. Include real typing and selection;
verify the saved Markdown text, not only its rendered appearance.

## Editor checks

1. **Reveal and canonical source:** move and select the caret through headings and emphasis. Markers should hide outside the active construct and reveal around the selection. Save, close, and reopen; confirm canonical source is intact and contains no U+FFFC replacement characters.
2. **Lists:** use real Enter, Tab, and Shift+Tab in bullet, ordered, and nested items. Confirm continuation, numbering, subtree depth changes, and source updates. Outdent the first root item; it should remain unchanged. Enter on an empty nested item should outdent one level; the next empty Enter exits the list.
3. **Task checkboxes:** click an unchecked task checkbox, then a checked one. Confirm the saved Markdown changes exactly `[ ]` ↔ `[x]` and each click is exactly one Undo step (one Undo restores the prior marker). With the caret immediately beside a checkbox, test both Backspace and Delete; each should remove the whole checkbox marker, preserve the caret sensibly, and leave no partial marker. Enter on a task item should create an unchecked next item.
4. **Formatting shortcuts:** select text and run ⌘B, ⌘I, ⌘K, ⌘1–⌘6, and ⌘0. Confirm source delimiters/prefixes, preserved selected text, and Undo/Redo.
5. **Menus:** invoke Format and Paragraph menu actions and confirm they perform the same edits on the active document.
6. **Code language styling:** inspect fixture blocks for Swift, JS, TS, JSON, Python, Bash, an unknown language, and no language. Supported aliases should style tokens; unknown/absent languages should remain readable plain code. Source must not change from styling.
7. **Local image display:** open the fixture and confirm its checked-in `docs/fixtures/sample.png` displays inline; no manual image creation is needed. Click the Markdown icon, break the path, and choose Done; confirm an unavailable-image placeholder retains the Markdown icon so the path can be repaired. Do not use a remote URL as proof of image loading.
8. **Image import and cancellation:** paste and drag an image into a saved document. Confirm it is copied to `<document-name>.assets/` and the inserted Markdown points there. On an unsaved document choose Cancel in the save prompt and confirm no source or asset change; then save and repeat.
9. **Image import failure and undo:** cause an invalid/unsupported image or copy failure where practical. Confirm the document source remains unchanged. After a successful import, Undo/Redo the Markdown reference and confirm Undo leaves the copied asset on disk.
10. **Table preview and Markdown edits:** move the caret into/out of the table; it must stay rendered. Click a cell and type; only that cell should become editable, with Tab/Shift+Tab navigation and one document Undo step per cell session. Hover or keyboard-focus the table to expose the Markdown icon at the top right; click it to show the exact Markdown with Done. Edit headers, body, and escaped pipes; save before Done, then close/reopen and verify source and surrounding text.
11. **Table structure and alignment:** in Markdown editing mode, change rows, columns, and alignment delimiter cells (`:---`, `:---:`, `---:`). Undo/Redo while editing, then choose Done and verify the preview. Temporarily break the separator: editing must stay usable and preserve all text.
12. **Find and Replace:** open native find, search for literal Markdown source while markers are revealed, replace a match, and Undo. Close find and confirm the prior selection-based reveal and selection return.
13. **Auto-pair:** type `**`, `*`, backtick, `(`, `[`, and `"`; test selected text, closer skipping, and Undo. Confirm escaped characters and unsuitable closing contexts do not create unwanted pairs.
14. **IME and window appearance:** compose text with an active IME through commit and confirm composition/selection is not interrupted and saved source is correct. Repeat in narrow and wide windows and in light and dark appearance; check scrolling, tables, images, and text readability. Switch to another app and back, switch document tabs, and leave/reenter fullscreen; the titlebar must stay transparent with its title hidden and native window buttons available.
15. **Scroll anchoring:** with the long fixture/document open, scroll to its middle where a table, image, and code block are above the viewport. Move the caret among several visible blocks repeatedly. Confirm the caret line stays on screen without a visible jump; note any clip-origin change as a diagnostic if useful, not as a user-visible pass/fail outcome.
16. **Code boxes:** in both light and dark appearance, inspect a fenced code block and inline code. Confirm fenced code has a rounded box, language label, Markdown icon, and Copy icon. Copy must copy only the code body and briefly show a checkmark. The Markdown icon must expose both fences and the language; Done restores the preview. Confirm blank lines remain intact; inline code has a small rounded box that follows its text width. Confirm styling does not change source.

Full-document parsing and reprojection still occur on edits; this pass does not establish large-document typing performance. Root-item outdent with no valid parent is an intentional no-op.

## Save while a table cell is active

Use a temporary copy of the fixture, so verification does not change the repository.
These checks remain pending; a document snapshot test does not establish macOS autosave.

1. Type unique text and a pipe in a cell without leaving it. Press Cmd-S and continue typing; focus and caret should stay in the cell.
2. Save, close, and reopen. Verify the latest text and escaped pipe in the Markdown source.
3. Repeat, closing without Cmd-S. Verify the save prompt or saved contents, then reopen.
4. Repeat while allowing macOS autosave with the cell still active; inspect the file/version.
5. Undo/Redo in the active cell and after leaving it; confirm one document Undo step per session.

## Application icon

After rebuilding, fully quit and reopen `build/Tulis.app`. Inspect the T icon in Finder,
Dock, and the app switcher, including at small sizes. Icon packaging validation alone
is not evidence that an existing macOS icon cache has refreshed.


## Record a verification run

Copy this template into a dated run note when performing the checks. Link the note
from this checklist and leave unexecuted checks marked **Not run**.

| Field | Value |
| :--- | :--- |
| Date / tester | |
| Git commit / app version | |
| macOS version / hardware | |
| Build configuration | |
| Input method / appearance | |

| Check | Result (Pass / Fail / Not run) | Evidence or issue |
| :--- | :--- | :--- |
| Editor checks 1–16 (one row per check) | Not run | |
| Active table-cell save checks 1–5 (one row per check) | Not run | |
| Application icon | Not run | |
