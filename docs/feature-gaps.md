# Remaining work

Open capabilities and technical improvements for Tulis. The historical
[Typora study](typora-architecture-study.md) informed this backlog; this is not a
verified comparison with the latest Typora release or a delivery schedule.
Priority numbers retain the original roadmap ordering after the initial editor work.

This document lists only open work. Available features are in the
[README](../README.md); pending manual testing is in the
[verification checklist](priority-1-verification.md).

## Priority 2 — Workspace & navigation

- [ ] **Sidebar outline**: heading list, click to jump
- [ ] **Open folder** as a library (register `public.folder` in Info.plist)
- [ ] File tree / file list in the sidebar
- [ ] **Quick Open** (⌘⇧O) to search for files in a folder
- [ ] **Search the entire folder** (ripgrep or native search)
- [ ] **Word count**, character count, and reading time in the status bar
- [ ] **Focus mode** — dim everything except the active paragraph
- [ ] **Typewriter mode** — keep the active line centered on screen
- [ ] Click links to other `.md` files or to headings (`#anchor`)
- [ ] **Source code mode** (⌘/) — show raw Markdown without styling

## Priority 3 — Output & customization

- [ ] **Export HTML**
- [ ] **Export PDF** with bookmarks / outline
- [ ] Print
- [ ] Export & import via **Pandoc** (Word, EPUB, LaTeX, RTF, etc.)
- [ ] **Custom themes** beyond the built-in light/dark modes
- [ ] Custom font and font size
- [ ] **Preferences** window
- [ ] **Smart paste**: paste HTML from the web → automatically convert it to Markdown
- [ ] Copy as HTML / Markdown
- [ ] Custom shortcuts
- [ ] Localization (at least English & Indonesian)
- [ ] Auto-update (Sparkle)

## Priority 4 — Advanced syntax

- [ ] **Inline math** `$...$` and **block math** `$$...$$` (requires an additional parser; native rendering, e.g. SwiftMath)
- [ ] **Mermaid diagrams** / flowcharts / sequences (no native renderer yet — offscreen WKWebView → image, or defer)
- [ ] Footnote `[^1]`
- [ ] Highlight `==text==`
- [ ] Superscript `^x^` / subscript `~x~`
- [ ] Emoji `:smile:` with autocomplete
- [ ] YAML front matter
- [ ] `[toc]` — automatic table of contents
- [ ] HTML inline

## Technical / non-feature work

- [ ] **Incremental styling** — the document is still reparsed on every keystroke. Measured median: **106.3–107.1 ms per character** in the latest recorded historical runs, down from 206 ms, on the 1,200-paragraph fixture, with a recorded caret-movement median of 0.4 ms — see the [large-document performance baseline](perf-baseline.md).
- [ ] **Normalize TextKit fallback fonts** — `NSTextStorage` can replace emoji/CJK fonts with fallback fonts, while the render target continues to use the theme font. The attribute dictionary comparison in `TextStorageDiff.syncAttributes` then treats that run as perpetually different and rewrites its attributes on every refresh. Markdown content remains safe, but documents with many emoji/CJK characters may incur layout invalidation and repeated attribute writes. Compare resolved TextKit/CoreText fonts without masking explicit attribute changes, and measure performance separately.
- [ ] Explicitly enable **spell check**

## Known editor issues

None of these lose text without a visible change, and Undo restores the earlier text.

- [ ] Typing over a selected link, heading, or bold word from another paragraph also replaces its hidden syntax, including the URL
- [ ] ⌘B or ⌘I on a whole word that is already bold or italic adds markers instead of removing them
- [ ] Typing a backtick directly before a folded code block moves the caret past the block and inserts nothing
- [ ] Typing a space in the indentation of a nested list item leaves the caret one position to the left
- [ ] Return at the start of `1. [x] done` drops the checkbox
- [ ] Tables with one or two dashes in the delimiter row are not recognised
- [ ] The list item right after an unclosed code block can be styled as code
- [ ] A file in an older encoding is saved as UTF-8 without a message when it contains characters that the encoding lacks

## Pending manual verification

- [ ] **Packaged GUI validation: checkbox clicks and table lifecycle** — open the built app with the Priority 1 fixture; send real mouse clicks to task checkboxes in both states (`[ ]` and `[x]`), and confirm toggling and a single Undo step. Move the caret into and out of the table, then click the Markdown icon and Done and inspect the preview visually. Current automated tests exercise `EditorTextView.mouseDown` hit testing and the in-process delegate callback, not OS/window-server clicks; offscreen `cacheDisplay` also does not prove that provider subview pixels were captured. Inspect the view hierarchy and visuals in the live app. Related manual steps: [Priority 1 checklist, steps 3 and 10](priority-1-verification.md). This is pending validation, not a known production bug.
