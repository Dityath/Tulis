# Typora (macOS) — Architecture Study

Historical research note. Tulis now uses the fully native SwiftUI/AppKit/TextKit 2
approach described as option B below. The original hybrid recommendation is retained
for context and is not current project direction. Observations apply only to the
inspected bundle and have not been revalidated against newer Typora releases.
See [Tulis architecture](architecture.md) for the current implementation.

Target: `/Applications/Typora.app`, version 1.14.9 (universal x86_64 + arm64).
Scope: architecture only — bundle layout, frameworks, bundled open-source libraries,
file types, native class names. The proprietary editor core (`appsrc/main.js`) was
**not** decompiled or extracted. Nothing in this folder is Typora code; the new app
is written from scratch.

REA evidence: `analyze_javascript_application` on `Resources/TypeMark`
→ `ev_b1a8c93d5eee56f1b041a32822c3c814a844a86acac8b600467f2a39dc0a520a`
(static only, coverage partial — large bundles exceeded analysis budget).
Everything else came from `ls`, `otool -L`, `nm`, `plutil`, and the bundled `Docs/Credits.md`.

## 1. Big picture

**Observed:** Typora on macOS is **not Electron**. It is a native Cocoa app
(Objective-C, 3.3 MB executable) that hosts the editor inside **WKWebView**.

```
Typora.app/Contents
├── MacOS/Typora                 native AppKit shell (ObjC)
├── Frameworks/Sparkle.framework auto-update (CocoaPods)
└── Resources/
    ├── *.lproj                  ~40 native UI localizations
    ├── Assets.car, AppIcon.icns
    └── TypeMark/                30 MB web app loaded into WKWebView
        ├── index.html           editor page → loads appsrc/main.js + MathJax
        ├── appsrc/              proprietary editor (main.js ~3 MB, minified, SystemJS bundle)
        ├── lib/                 3rd-party: CodeMirror, MathJax4, Mermaid, ripgrep, Bootstrap, aws-sdk
        ├── page-dist/           separate React-style SPA: Preferences, Welcome, License pages
        ├── style/               base CSS + themes (github, gothic, newsprint, night, pixyll, whitey)
        ├── locales/             web-side translations
        └── Docs/                built-in help .md files
```

## 2. Native shell (from ObjC class names)

| Area | Classes | Meaning (inferred from names) |
|---|---|---|
| Documents | `Document`, `DocumentController`, `TextBundleDocument`, `DocumentFileWatcher`, `DocumentSnap`, `FileCloseQueue` | NSDocument architecture; external-change watching; snapshots for recovery; TextBundle support |
| Windows | `TyWindowController`, `TTWindow`, `WKWebViewWindowController`, `Titlebar{Left,Right}AccessoryViewController` | One window per doc, custom titlebar accessories |
| JS bridge | `WebViewJavascriptBridge`, `WKWebViewJavascriptBridge`, `CommandBridge`, `JSEventHelper`, `MainThreadRunner` | Native ↔ JS message passing (open-source WebViewJavascriptBridge pattern) |
| Local assets | `WebViewProxy`, `WebViewProxyURLProtocol`, `DocWebViewURLHandler`, `WVPRequestMatcher` | Custom URL scheme to serve local images/files into the web view |
| Commands | `MenuCommands`, `DocumentCommands`, `ClipboardCommands`, `ImageCommands`, `QuickOpenCommands`, `WordCommands`, … | Menu actions mapped to bridge calls |
| Export | `TyExport`, `PandocBridge`, `TyPDFEngine`, `YP*` (YAPDFKit), PDFKit, `PrintPanelAccessoryController` | PDF via WebKit print + PDF post-processing (outline/bookmarks); other formats through external **Pandoc** |
| Images | `iPic*` | Upload integration with the iPic app |
| Misc | `Updater` (Sparkle), `LicenseManager`, `Setting`, `WordCountPopover`, `TyTouchBar`, `SpawnTask` | — |

Linked system frameworks: WebKit, AppKit, PDFKit, Quartz, CoreText, UniformTypeIdentifiers, Security, SystemConfiguration.
Minimum macOS: 11.0. AppleScript enabled.

## 3. Web side (editor)

- **Editor core:** custom (`appsrc/main.js`), jQuery + **rangy** (selection/range handling).
  The live "type Markdown, see it rendered in place" behaviour lives here — this is
  the part to design ourselves.
- **Code blocks:** CodeMirror (`lib/codemirror/mode.min.js` for language modes).
- **Math:** MathJax 4 (`tex-svg-full.js`).
- **Diagrams:** Mermaid (+ ZenUML), flowchart/sequence (`diagram.min.js`).
- **Search in folder:** bundled **ripgrep** binaries (`lib/bin/{arm,x64}/rg`).
- **Image upload to S3:** `aws-sdk.min.js`.
- **PDF tweaks:** pdf-lib.
- **Themes:** plain CSS files; user themes dropped into a themes folder (documented in `Docs/Custom Themes.md`).

## 4. File types (Info.plist)

- Markdown: `md markdown mmd mdown mkd mdwn mdtxt mdtext rmarkdown rmd apib qmd mdx`
  (UTIs `io.typora.markdown`, `net.daringfireball.markdown`)
- Plain text: `txt text`
- Folders (`public.folder`) — opens a folder as a library/sidebar.

## 5. Original design options

Two viable designs:

**A. Hybrid (same shape as Typora) — initial recommendation (not adopted)**
SwiftUI/AppKit shell + `WKWebView` running an **open-source** WYSIWYG Markdown editor
(Milkdown or Tiptap, both ProseMirror-based). Swift owns files, windows, menus,
export, settings; JS owns editing. Bridge via `WKScriptMessageHandler` +
`evaluateJavaScript`. Local images via `WKURLSchemeHandler`.
- Pros: tables, math, Mermaid, code highlight come "free"; closest to Typora feel.
- Cons: two languages; web view memory cost.

**B. Fully native**
TextKit 2 (`NSTextView`) + `swift-markdown` / cmark-gfm parser, styling ranges live
and hiding syntax markers outside the caret's block.
- Pros: pure Swift, light, very native.
- Cons: tables, math and diagrams in-line are hard; much more work to reach Typora parity.

Building blocks to reuse (all open source):
- `swift-markdown` (Apple) or `cmark-gfm` — parsing / export to HTML
- Milkdown / Tiptap — WYSIWYG editing (design A)
- MathJax or KaTeX, Mermaid, highlight.js / Shiki
- Sparkle — updates
- ripgrep (or Swift `FileManager` + regex) — folder search
- Pandoc (optional, user-installed) — DOCX/EPUB/etc. export

## 6. Not examined (on purpose)

- Internals of `appsrc/main.js` (editor algorithms, license checks).
- `LicenseManager` / `Crypto` logic.
These are irrelevant to the rewrite and are Typora's proprietary implementation.
