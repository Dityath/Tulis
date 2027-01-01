# Tulis

A native macOS Markdown editor in the spirit of "type Markdown, see it styled in place".
Written from scratch in Swift: SwiftUI document app + TextKit 2 `NSTextView`, parsing with
[swift-markdown](https://github.com/swiftlang/swift-markdown).

## Build & run

Requires macOS 14 or later and a Swift 6 toolchain. Command Line Tools can build
and test the app; compiling the Icon Composer asset also requires Xcode with a
compatible `actool`. Without it, the bundle uses the checked-in ICNS fallback.

```sh
git clone https://github.com/Dityath/Tulis.git
cd Tulis

scripts/test.sh                 # run tests
scripts/perf.sh                 # large-document typing baseline (runs one suite alone)
scripts/bundle.sh               # build build/Tulis.app (release)
open build/Tulis.app
scripts/install.sh              # build, install to /Applications, link `tulis` into ~/.local/bin
```

After installing, open files from the terminal with `tulis notes.md` (several files
work too). A file that doesn't exist yet is created empty; `tulis` alone launches the
app. Pass another directory to link the command elsewhere, for example
`scripts/install.sh /usr/local/bin`. Quit Tulis before reinstalling.

The bundle is ad-hoc signed for local use. For build options, focused tests, and
packaging details, see the [development guide](docs/development.md).

## Editing

- Open / save / new `.md` and `.txt` via the standard document system (autosave, versions, tabs)
- Live styling for headings, bold, italic, strikethrough, inline code, fenced code blocks,
  links, block quotes, and thematic breaks. Inline Markdown symbols are hidden outside the selection
- Formatting through the Format and Paragraph menus and keyboard shortcuts
  (bold and italic require selected text)
- Bullet, numbered, nested, and task lists. Enter continues list items; Tab / Shift+Tab
  changes nesting. Clicking a task checkbox updates its Markdown source.
- Find and Replace through the native find bar, against Markdown source
- Fenced-code token styling for Swift, JavaScript (JS, ECMAScript), TypeScript (TS),
  JSON, Python (PY), and Bash (Shell, SH); other languages use plain code styling
- Local images display inline. Paste or drop an image into a saved document to copy it
  into a sibling `<document>.assets/` folder and insert a Markdown reference. Image
  insertion in an unsaved document asks you to save first; remote images are not fetched.
  Undo removes the reference but keeps the copied asset.
  Location data is removed from the copy, and the original photo is not changed. A photo whose
  location cannot be removed is not added.
- Tables, images, and code blocks are rendered. Click the Markdown icon at their top right to edit their
  Markdown directly, then choose **Done** to return to the preview. The icon appears on hover or keyboard focus.
  Changes reach the document as you type, including before Done; Undo/Redo uses the editor.
- A new table, image, or code block stays open as Markdown while you type it, and is rendered when the
  caret leaves it. A code block without a closing fence is not folded.
- Undo and Redo go word by word while typing. Moving the caret, Return, Backspace, paste, formatting,
  and saving start a new step.
- Click a table cell to edit it directly; Tab / Shift+Tab move between cells. Cell edits reach
  the document before leaving the cell, and each cell session has one document Undo step.
- Tables wrap cell text and render inline formatting. Code blocks show their language and
  a **Copy** icon. Unavailable images keep an editable placeholder.
- Auto-pairing for supported Markdown delimiters and brackets, except inside code blocks
- Light / dark mode via system colors

## Keyboard shortcuts

| Action | Shortcut |
| :--- | :--- |
| Bold selection | ⌘B |
| Italic selection | ⌘I |
| Insert link | ⌘K |
| Heading level 1–6 | ⌘1–⌘6 |
| Plain paragraph | ⌘0 |
| Continue list | Enter |
| Indent / outdent list item | Tab / Shift+Tab |
| Next / previous table cell | Tab / Shift+Tab |

## Status and documentation

Native GUI acceptance checks remain open. See the [manual verification checklist](docs/priority-1-verification.md)
and its [fixture](docs/fixtures/priority-1.md). See the [documentation index](docs/README.md) for architecture and remaining work.

Edits still parse and project the full document. Historical debug measurements on a
1,200-paragraph fixture recorded about 106–107 ms per character after optimization.
These are test-harness measurements, not current packaged-app benchmarks. See the
[performance baseline](docs/perf-baseline.md) for commits, methods, and limitations.

Remaining work, by priority: [docs/feature-gaps.md](docs/feature-gaps.md).

## App icon

The T monogram is supplied as an Icon Composer asset with an ICNS fallback.
See the [icon guide](Support/Icons/README.md) for source assets, PNG exports,
and regeneration instructions.
