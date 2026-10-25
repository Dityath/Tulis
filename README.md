# Tulis

A native macOS Markdown editor in the spirit of "type Markdown, see it styled in place".
Written from scratch in Swift: SwiftUI document app + TextKit 2 `NSTextView`, parsing with
[swift-markdown](https://github.com/swiftlang/swift-markdown).

## Layout

```
Sources/TulisCore/   Markdown → styled spans (UTF-16 ranges); no UI, unit-tested
Sources/Tulis/       App: DocumentGroup, editor view, theme
Tests/               Core and native editor tests (Swift Testing)
Support/             Bundle metadata, app icon, and favicon assets
scripts/             bundle.sh (build Tulis.app), test.sh (run tests)
docs/                Documentation index, architecture, backlog, and verification
```

## Build & run

Requires macOS 14+ and Swift 6 (Command Line Tools are enough; Xcode not required).

```sh
scripts/test.sh                 # run tests
scripts/perf.sh                 # large-document typing baseline (runs one suite alone)
scripts/bundle.sh               # build build/Tulis.app (release)
open build/Tulis.app
```

## Editing

- Open / save / new `.md` and `.txt` via the standard document system (autosave, versions, tabs)
- Live styling for headings, bold, italic, strikethrough, inline code, fenced code blocks,
  links, block quotes, and thematic breaks. Inline Markdown symbols are hidden outside the selection
- Format shortcuts: ⌘B bold, ⌘I italic, ⌘K link, ⌘1–⌘6 headings, and ⌘0 paragraph;
  the same commands are available in the Format and Paragraph menus
- Bullet, numbered, nested, and task lists. Enter continues list items; Tab / Shift+Tab
  changes nesting. Clicking a task checkbox updates its Markdown source.
- Find and Replace through the native find bar, against Markdown source
- Fenced-code token styling for Swift, JavaScript (JS, ECMAScript), TypeScript (TS),
  JSON, Python (PY), and Bash (Shell, SH); other languages use plain code styling
- Local images display inline. Paste or drop an image into a saved document to copy it
  into a sibling `<document>.assets/` folder and insert a Markdown reference. Image
  insertion in an unsaved document asks you to save first; remote images are not fetched.
  Undo removes the reference but keeps the copied asset.
- Tables, images, and code blocks stay rendered until the Markdown icon at their top right is clicked.
  The icon appears on hover or keyboard focus. Edit their Markdown directly, then choose **Selesai** to return to the preview.
  Changes reach the document as you type, including before Selesai; Undo/Redo uses the editor.
- Click a table cell to edit it directly; Tab / Shift+Tab move between cells. Cell edits reach
  the document before leaving the cell, and each cell session has one document Undo step.
- Tables wrap cell text and render inline formatting. Code blocks show their language and
  a copy icon. Unavailable images keep an editable placeholder.
- Auto-pairing for supported Markdown delimiters and brackets
- Light / dark mode via system colors

Native GUI acceptance checks remain open. See the [manual verification checklist](docs/priority-1-verification.md)
and its [fixture](docs/fixtures/priority-1.md). See the [documentation index](docs/README.md) for architecture and remaining work.

Whole-document re-projection on every keystroke is measured, not guessed: about 141.5 ms
per character on a 1,200-paragraph document, down from 206 ms, against 0.5 ms for caret
movement. Method, environment, and recorded numbers: [docs/perf-baseline.md](docs/perf-baseline.md).

Remaining gaps compared to Typora, by priority: [docs/feature-gaps.md](docs/feature-gaps.md).

## App icon

The generated T monogram is packaged as `Support/Tulis.icns`. PNG and favicon
exports, the generation prompt, and regeneration instructions are in
[Support/Icons](Support/Icons/README.md).
