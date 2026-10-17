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
scripts/bundle.sh               # build build/Tulis.app (release)
open build/Tulis.app
```

## Status (v0.1)

- Open / save / new `.md` and `.txt` via the standard document system (autosave, versions, tabs)
- Live styling: headings, bold, italic, strikethrough, inline code, fenced code blocks,
  links, block quotes, thematic breaks; Markdown punctuation is dimmed
- Light / dark mode via system colors

Missing features compared to Typora, by priority: [docs/feature-gaps.md](docs/feature-gaps.md).
