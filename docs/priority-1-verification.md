# Priority 1 manual verification

Status: **pending native macOS GUI run**. Core source tests and the build passed in wave 2, but those checks do not establish native TextKit layout, attachment interaction, menus, find behavior, or IME correctness. Record app version/commit, macOS version, result, and any issue for each check below after running the app with [the fixture](fixtures/priority-1.md). Do not mark a check passed based on source tests alone.

Use the fixture as a document, then exercise the UI. Include real typing and selection; verify the saved Markdown text, not only its rendered appearance.

1. **Reveal and canonical source:** move and select the caret through headings, emphasis, and fenced code. Markers should hide outside the active construct and reveal around the selection. Save, close, and reopen; confirm canonical source is intact and contains no U+FFFC replacement characters.
2. **Lists:** use real Enter, Tab, and Shift+Tab in bullet, ordered, and nested items. Confirm continuation, numbering, subtree depth changes, and source updates. Outdent the first root item; it should remain unchanged. Enter on an empty nested item should outdent one level; the next empty Enter exits the list.
3. **Tasks:** click checked and unchecked task attachments. Confirm only the checkbox marker changes in saved Markdown and Undo restores it. Enter on a task item should create an unchecked next item.
4. **Formatting shortcuts:** select text and run ⌘B, ⌘I, ⌘K, ⌘1–⌘6, and ⌘0. Confirm source delimiters/prefixes, preserved selected text, and Undo/Redo.
5. **Menus:** invoke Format and Paragraph menu actions and confirm they perform the same edits on the active document.
6. **Code language styling:** inspect fixture blocks for Swift, JS, TS, JSON, Python, Bash, an unknown language, and no language. Supported aliases should style tokens; unknown/absent languages should remain readable plain code. Source must not change from styling.
7. **Local image display:** create a local image referenced by the fixture, save the document beside it, and confirm it displays inline. Break the path and confirm the Markdown fallback remains visible and editable. Do not use a remote URL as proof of image loading.
8. **Image import and cancellation:** paste and drag an image into a saved document. Confirm it is copied to `<document-name>.assets/` and the inserted Markdown points there. On an unsaved document choose Cancel in the save prompt and confirm no source or asset change; then save and repeat.
9. **Image import failure and undo:** cause an invalid/unsupported image or copy failure where practical. Confirm the document source remains unchanged. After a successful import, Undo/Redo the Markdown reference and confirm Undo leaves the copied asset on disk.
10. **Table grid and cell edits:** confirm the fixture table displays as a grid. Edit header and body cells, including text containing a pipe, then save/reopen. Confirm Markdown escaping and that text around the table remains intact.
11. **Table structure and alignment:** add a row and column, remove the last row and column, and change alignment for each supported setting. Confirm source serialization and Undo/Redo for each edit; verify any unrelated table and surrounding text remain intact.
12. **Find and Replace:** open native find, search for literal Markdown source while markers are revealed, replace a match, and Undo. Close find and confirm the prior selection-based reveal and selection return.
13. **Auto-pair:** type `**`, `*`, backtick, `(`, `[`, and `"`; test selected text, closer skipping, and Undo. Confirm escaped characters and unsuitable closing contexts do not create unwanted pairs.
14. **IME and window appearance:** compose text with an active IME through commit and confirm composition/selection is not interrupted and saved source is correct. Repeat in narrow and wide windows and in light and dark appearance; check scrolling, tables, images, and text readability.

Full-document parsing and reprojection still occur on edits; this pass does not establish large-document typing performance. Root-item outdent with no valid parent is an intentional no-op.
