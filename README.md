# Tulis

A native macOS Markdown editor in the spirit of "type Markdown, see it styled in place".
Written from scratch in Swift: SwiftUI document app + TextKit 2 `NSTextView`, parsing with
[swift-markdown](https://github.com/swiftlang/swift-markdown).

## Layout

```
Sources/TulisCore/   Markdown → styled spans (UTF-16 ranges); no UI, unit-tested
Sources/Tulis/       App: DocumentGroup, editor view, theme
Tests/               Swift Testing suite for TulisCore
Support/Info.plist   Bundle metadata + Markdown document types
scripts/             bundle.sh (build Tulis.app), test.sh (run tests)
docs/                Architecture notes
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
  links, block quotes, and thematic breaks. Markdown symbols are hidden outside the selection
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
- Markdown tables display as grids with editable cells, row and column controls, and
  per-column alignment controls
- Auto-pairing for supported Markdown delimiters and brackets
- Light / dark mode via system colors

Priority 1 implementation is present; native GUI acceptance and manual appearance checks
are still pending. See the [manual verification checklist](docs/priority-1-verification.md)
and its [fixture](docs/fixtures/priority-1.md). Priority 2–4 remain open.

Whole-document re-projection on every keystroke is measured, not guessed: about 141.5 ms
per character on a 1,200-paragraph document, down from 206 ms, against 0.5 ms for caret
movement. Method, environment, and recorded numbers: [docs/perf-baseline.md](docs/perf-baseline.md).

Remaining gaps compared to Typora, by priority: [docs/feature-gaps.md](docs/feature-gaps.md).
