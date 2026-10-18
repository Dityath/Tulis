# Priority 1 Editor Design

**Status:** Approved for implementation  
**Date:** 2026-10-18  
**Scope:** Priority 1 items in [`docs/feature-gaps.md`](../feature-gaps.md)

This design turns the fourteen Priority 1 gaps into an implementation contract. The editor remains a Markdown editor: the document's canonical value is always its Markdown `String`. Native attributed text and attachment objects are a display projection over that source. Editing a projected object must produce a source operation; rendering must never silently replace or normalize source syntax.

## Existing baseline

`MarkdownDocument` currently reads and writes UTF-8 text. `MarkdownEditor` is a SwiftUI `NSViewRepresentable` around `NSTextView`, with plain-text storage and undo enabled. `MarkdownHighlighter` parses source and returns UTF-16 `NSRange` spans; `EditorTheme` resets attributes and applies those spans. The current editor dims syntax markers, reparses on each edit, and has no model or interaction for lists, images, tables, or search. This design extends those seams and keeps document I/O source-based.

## Source, edit operations, and display projection

Introduce a source edit model that applies pure, testable range replacements to a Markdown `String`. Every range crossing the AppKit boundary is explicitly UTF-16, matching `NSTextView` and the current `MarkdownSpan`. Convert carefully between Swift `String.Index` and `NSRange`; validate ranges before applying them. An operation returns the new source and the resulting source selection. User edits, formatting commands, list commands, table edits, and attachment insertions all use this path and therefore participate in normal source-based undo.

Maintain a projection map from source UTF-16 ranges to displayed ranges and attachment objects. The map must support both directions, including positions inside hidden delimiters, attachment source, and multi-unit Unicode text. If a position falls in hidden syntax, map it to the nearest meaningful visible boundary deterministically. Rebuild the map whenever the corresponding source region is reprojected. Native selection is translated to source selection before an edit, and the post-edit source selection is translated back for display. Do not derive identity from attributed text or attachment object identity.

For ordinary Markdown, the projection is derived from parsed source spans. Outside the active Markdown construct, delimiters such as heading markers, emphasis markers, and code fences are hidden from display while remaining present in the canonical source. Reveal markers around the selection when it enters the construct, so the source remains discoverable and editable. Selection-only reveal is presentation state: it must not mutate source, selection intent, or the undo stack. During marked-text input, defer projection rebuilds and selection remapping until composition commits; never disrupt an active IME composition.

Use `NSTextView(usingTextLayoutManager: true)` and TextKit 2 APIs for construction, layout, and attachment presentation. Do not read or use `layoutManager` (the TextKit 1 bridge) anywhere. Keep source operation and projection mapping logic independent of AppKit where practical, so mapping and edit behavior can be unit-tested without a view.

The default edit path preserves unknown or malformed Markdown exactly. Parsing is advisory for styling and interaction: unrecognized syntax remains ordinary source text. Any operation that must replace a recognized source range validates that the range still matches the expected construct before applying a change.

## Model and presentation

Extend parsed metadata to describe ordered and unordered list items, nesting depth, task checked state, fenced-code language, image source and alt text, and table cells, delimiter alignment, and source ranges. The parser must retain source ranges and raw text alongside semantic values. Preserve source order and line endings where an edit does not touch them. Do not round-trip the entire document through a renderer or serializer to apply a local edit.

Syntax highlighting adds language-aware code spans for a declared set of common languages. Unknown or absent info strings use readable monospaced code styling without guessed token coloring. Highlighting changes attributed presentation only and must not change source.

Inline images use `NSTextAttachment` as a view of Markdown image syntax. Resolve relative paths against the current document URL. When the document has no URL, request a save location before importing an image. For paste and drop, copy the asset into the document's asset folder first, then insert Markdown referring to the successfully copied asset. If the copy fails, do not insert syntax. Undo removes the Markdown reference through the source edit but does not delete the copied asset; cleanup is never destructive or coupled to undo. Missing or unsupported images retain visible editable Markdown fallback text.

Tables use an inline attachment backed by a local source range and parsed table model. The attachment is a grid presentation and routes cell edits, row/column insertions or deletions, and alignment changes through a local table patch. A patch may alter only the target table's source range and must preserve surrounding text and unrelated tables. The attachment remains an editor affordance, not the document's data store; source Markdown is authoritative. If parsing fails or a table is not editable, show source text and leave it intact.

## Editing behavior

List commands operate on the current item and its source ranges. Enter on a non-empty bullet or numbered item inserts the next item at the same nesting level; ordered numbering is recalculated for the affected list. Enter on an empty item removes that marker and exits the list. In a nested list, an empty-item Enter first outdents one level; a subsequent Enter on an empty top-level item exits the list. For task items, the generated next item is unchecked. Tab and Shift+Tab shift the selected list item's whole subtree by one nesting level, preserving child relative depths; invalid outdent at the root is a no-op. Indentation and marker formatting are source edits with undo.

Formatting shortcuts operate on the source selection. ⌘B and ⌘I toggle strong and emphasis delimiters; ⌘K creates or edits a Markdown link; ⌘1–⌘6 set heading level and ⌘0 sets paragraph. Each command preserves selected content and produces a source edit that can be undone. Add Format and Paragraph menu items that invoke the same commands as shortcuts; menu enabled state follows the active editor and selection.

Auto-pairing handles the supported Markdown delimiters and brackets, including `**`, backticks, parentheses, square brackets, and straight quotes. Pair insertion and skipping-over an existing closer must respect selection, escaping, and surrounding source. Do not auto-pair while marked text is active, when the typed character is escaped, or when the context makes pairing intrusive (for example, an unmatched closing delimiter). Pair edits preserve a useful source selection and undo as one user action.

Set `NSTextView.usesFindBar = true` and retain the native find bar's selection, replacement, and undo behavior. While find is active, reveal all relevant source markers so the native search UI can locate literal Markdown source. Finding and replacing edits canonical source; hiding the find bar returns to selection-based reveal. Do not let projection rebuilds invalidate an active find range or marked-text range.

## Acceptance checklist

Each item below is an acceptance condition. Source/model behavior is covered by deterministic tests; AppKit interaction is covered by native editor tests where the platform permits. Visual appearance requires a manual run of the macOS app and remains unverified until that run is recorded.

1. **Hide Markdown symbols:** With the caret outside a construct, applicable markers are hidden in the projection while canonical source remains byte-for-byte unchanged. Moving the caret into the construct reveals its markers. A selection-only reveal causes no document change or undo entry.
2. **Lists:** Bullet, ordered, and nested list metadata renders with the correct marker, order, indentation, and hierarchy. A source selection in a list maps back to the corresponding item after projection.
3. **Enter continuation and exit:** Enter after a non-empty item creates the next same-level item. Enter on an empty top-level item exits the list. Enter on an empty nested item outdents once, then exits on the next empty Enter.
4. **Tab / Shift+Tab:** Tab and Shift+Tab adjust the selected item and its complete subtree by exactly one level, retain relative nesting, and leave a root item unchanged when outdenting is invalid.
5. **Task lists:** `- [ ]` and `- [x]` parse to unchecked/checked task metadata. Clicking the displayed checkbox changes only that marker in source and is undoable. Enter creates an unchecked task item.
6. **Format shortcuts:** ⌘B, ⌘I, ⌘K, ⌘1–⌘6, and ⌘0 apply the matching Markdown source edit, preserve selected content, and undo correctly.
7. **Format and Paragraph menus:** Menu actions call the same operations as their shortcuts, target the active editor, and expose correct enabled state.
8. **Code highlighting:** A fenced block with a supported info string receives that language's token styling. Unknown and absent languages use plain code styling. Highlighting never alters source, including invalid or incomplete fences.
9. **Inline images:** A valid image reference displays inline through an attachment. Relative paths resolve from the document URL. Missing assets preserve an editable Markdown fallback.
10. **Paste / drag-drop images:** Import with a saved document copies to its asset folder and inserts a reference only after a successful copy. An unsaved document requests a save location before import. Copy failure leaves source unchanged. Undo removes the reference and leaves the copied file untouched.
11. **Table grid:** A valid Markdown table displays as an inline grid attachment. Invalid table syntax remains visible and editable as source.
12. **Table editing:** Cell editing, row and column insertion/deletion, and alignment changes update only the selected table's source. Undo restores that table; text before and after it and unrelated tables remain unchanged.
13. **Find and Replace:** Native find bar opens, finds source text while markers are revealed, replaces source text, and supports undo. Closing it restores normal selection-based reveal without losing selection.
14. **Auto-pair:** Supported delimiters pair and skip closers with correct selection and one-step undo. Escaped input, active IME composition, and unsuitable closing-delimiter contexts do not create spurious pairs.

## Implementation waves and verification

1. **Core model:** Add source operations, projection mapping, parser metadata, language highlighting, list/task transformations, and local image/table source patch models. Test pure transformations and UTF-16 mapping, including emoji and combining characters, malformed syntax, nested lists, and untouched surrounding source.
2. **Native integration:** Configure a TextKit 2 `NSTextView`, selection reveal and IME deferral, source-based undo, menus and shortcuts, find bar, auto-pairing, image import and attachments, and table attachment editing. Add native AppKit tests for interaction and source synchronization.
3. **Integration and docs:** Exercise combined workflows such as formatting then undo, list continuation with Unicode before the caret, find-and-replace during projected rendering, image import failure, and table patch isolation. Update user-facing documentation to match implemented behavior and record any platform-limited UI verification.
4. **Review and fix:** Run code, security, performance, architecture, and test reviews. Resolve findings, rerun affected checks, and perform a manual macOS editor pass for reveal, attachments, menus, find, and IME behavior. Report source tests, AppKit tests, and manual UI verification as separate evidence.

Automated verification must distinguish pure source tests from AppKit tests. A passing source suite does not prove TextKit 2 layout, visual attachment behavior, menu routing, or IME correctness. Manual UI verification is pending until the app is run on macOS; this design does not claim that proof. No build or tests are required as part of authoring this design document.

## Technical risks and constraints

- **Projection offset drift:** Hidden delimiters and attachments make displayed offsets differ from source offsets. Centralize bidirectional mapping, define boundary behavior, and test round trips over UTF-16 edge cases; never use display ranges as source ranges.
- **TextKit 2 compatibility:** Accidental access to `layoutManager` can activate the TextKit 1 bridge and undermine the chosen layout path. Keep all editor layout and attachment code on TextKit 2 APIs and inspect for forbidden bridge use during review.
- **Undo and SwiftUI synchronization:** Replacing `NSTextView.string` from a stale binding can overwrite user edits or split undo. Treat text storage edits as source operations, synchronize the binding from the committed result, and avoid full-document replacement when applying a local edit.
- **IME and find interaction:** Reprojection can invalidate marked text, selection, or find ranges. Defer while marked text is active and preserve/translate selection around rebuilds; verify on a real macOS editor session.
- **Asset lifecycle:** Import can fail or leave an orphaned copied file after undo. Insert only after copy succeeds and intentionally retain copied assets when their reference is undone; never delete assets as an undo side effect.
- **Local table serialization:** Markdown table edits must preserve unrelated source and alignment syntax. Restrict patches to the parsed table range, validate that the range is still current, and test exact surrounding-source preservation.
- **Parser limits:** Swift Markdown parsing may not recognize malformed or extension-specific syntax. Keep raw source authoritative and fall back to editable source for constructs that cannot be safely projected.
- **Incremental work and performance:** Full-document parsing/reprojection per keystroke may remain costly in long documents. Keep operations and projection ranges local where feasible; measure large-document typing before making performance claims.
