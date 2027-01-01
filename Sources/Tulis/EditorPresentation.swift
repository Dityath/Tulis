import AppKit
import ImageIO
import TulisCore

/// Everything the editor needs from one render pass.
struct EditorRender {
    let projection: MarkdownProjection
    let text: NSAttributedString
    /// Table and block (image/code) attachments in display order, as the editor's overlay controls need them.
    let blockControls: [EditorBlockControl]
    /// True when any code block or inline code decoration attribute was applied (may be conservatively true).
    let hasCodeDecorations: Bool
    /// Identifies this render, so a storage can tell which render it holds.
    let serial: UInt64
    /// Where attributes may differ from the previous render; nil means compare everything.
    let attributeDirtyRange: AttributeDirtyRange?
}

/// A display range of a render outside which its attributes provably equal those of
/// the base render (after aligning the two display strings by their common edges).
struct AttributeDirtyRange: Equatable {
    /// In the new display string; may be empty when only the spliced text changed.
    let range: NSRange
    let baseSerial: UInt64
    let baseLength: Int
    /// Common UTF-16 prefix/suffix lengths of the base and new display strings.
    let commonPrefix: Int
    let commonSuffix: Int
}

/// One attribute mutation of a render, in display coordinates. Every attribute the
/// render sets goes through exactly one recorded op, and each op's effect depends only
/// on its kind, its attachment and the attributes already at a position.
private struct AttributeOp {
    enum Kind: Equatable {
        case span(MarkdownSpan.Kind, codeBlockID: Int?)
        case marker
        case list(depth: Int)
        case token(CodeToken.Kind)
        case attachment
        case editingBlock
        case editingFirstLine
    }
    let range: NSRange
    let kind: Kind
    /// Compared by identity, as the storage diff does; held strongly so an identity is never reused.
    let attachment: NSTextAttachment?

    func matches(_ old: AttributeOp, shift: Int) -> Bool {
        range.length == old.range.length && range.location == old.range.location + shift
            && attachment === old.attachment && kind == old.kind
    }
}

/// Ops in application order, split into the render's passes. Ops of one pass are
/// applied before any op of the next, so passes can be aligned independently.
private struct AttributeLog {
    enum Pass: Int, CaseIterable { case spans, markers, lists, tokens, attachments, editing }
    private(set) var passes = [[AttributeOp]](repeating: [], count: Pass.allCases.count)

    mutating func record(_ pass: Pass, _ kind: AttributeOp.Kind, _ range: NSRange, attachment: NSTextAttachment? = nil) {
        passes[pass.rawValue].append(AttributeOp(range: range, kind: kind, attachment: attachment))
    }
}

/// Inputs that select a different rendering mode; any change forces a full attribute sync.
private struct RenderMode: Equatable {
    let documentURL: URL?
    let revealAll: Bool
    let forcedRenderedTableRanges: [NSRange]
    let editingBlockRange: NSRange?
    let explicitBlockEditing: Bool
}

/// Builds the native attributed display from canonical Markdown source.
@MainActor
final class EditorPresentation {
    private let assetStore = MarkdownAssetStore()
    private var tableSessions: [Int: MarkdownTableSession] = [:]
    /// Attachments from the previous render, keyed by ordinal. Reusing an unchanged
    /// instance keeps its attribute run equal, so incremental storage updates leave
    /// its layout fragment and hosted view alone.
    private var taskAttachments: [Int: MarkdownTaskAttachment] = [:]
    private var tableAttachments: [Int: MarkdownTableAttachment] = [:]
    private var imageAttachments: [Int: MarkdownImageAttachment] = [:]
    private var blockAttachments: [String: MarkdownBlockAttachment] = [:]
    private var ruleAttachments: [Int: NSTextAttachment] = [:]
    private struct AssetKey: Hashable {
        let path: String
        let byteCount: Int
        let modified: TimeInterval

    }
    private struct CodeTokenKey: Hashable {
        let code: String
        let language: String?
    }
    private enum ImageState: Equatable { case loading, ready, failed }
    private var imageStates: [AssetKey: ImageState] = [:]
    private var codeTokenCache: [CodeTokenKey: [CodeToken]] = [:]
    private var tableModelCache: [String: MarkdownTable] = [:]
    private struct FontTraitKey: Hashable {
        let font: NSFont
        let bold: Bool
    }
    private var fontTraitCache: [FontTraitKey: NSFont] = [:]
    private var listParagraphs: [Int: NSParagraphStyle] = [:]
    private var pendingAssetRefresh: (() -> Void)?
    /// Decoded thumbnails stay strongly held while the current analysis references
    /// them, so an in-use image can never be evicted and re-requested.
    private var decodedImageStore: [AssetKey: NSImage] = [:]
    private var referencedAssetKeys: Set<AssetKey> = []
    private var refreshScheduled = false
    private var usedCodeTokenKeys: Set<CodeTokenKey> = []
    /// Number of completed decodes per file path (test hook).
    private(set) var decodeCounts: [String: Int] = [:]

    private static var lastSerial: UInt64 = 0
    /// What the next render diffs its attributes against.
    private struct Baseline {
        let serial: UInt64
        let display: String
        let log: AttributeLog
        let mode: RenderMode
    }
    private var baseline: Baseline?
    private var assetsChangedSinceRender = false

    private struct CachedStat { let key: AssetKey?; let checked: Date }
    private var statCache: [URL: CachedStat] = [:]
    private var statCacheDocumentURL: URL?
    private static let statTTL: TimeInterval = 1
    nonisolated private static let maxImageBytes = 50 * 1024 * 1024
    nonisolated private static let maxThumbnailPixels = 1400
    nonisolated private static let decodableImageTypes: Set<String> = [
        "public.png",
        "public.jpeg",
        "com.compuserve.gif",
        "public.tiff",
        "public.heic",
        "public.heif",
        "org.webmproject.webp",
        "com.microsoft.bmp",
    ]
    private static let thematicBreakImage = NSImage(size: NSSize(width: 680, height: 1), flipped: false) { rect in
        NSColor.separatorColor.setFill()
        rect.fill()
        return true
    }

    /// Drops cached file stats so the next render re-reads size/mtime for every image.
    func invalidateAssets() { statCache.removeAll() }

    init() {}

    func render(
        analysis: MarkdownAnalysis,
        selection: NSRange,
        documentURL: URL?,
        revealAll: Bool,
        forcedRenderedTableRanges: [NSRange] = [],
        editingBlockRange: NSRange? = nil,
        onEditBlock: ((NSRange) -> Void)? = nil,
        onAssetsReady: @escaping () -> Void = {},
        onReplaceSource: @escaping (NSRange, String) -> Void
    ) -> EditorRender {
        pendingAssetRefresh = onAssetsReady
        if statCacheDocumentURL != documentURL {
            statCacheDocumentURL = documentURL
            statCache.removeAll()
        }
        usedCodeTokenKeys.removeAll()
        var usedAssetKeys: Set<AssetKey> = []
        var imageRanges: [NSRange] = []
        var imageURLs: [Int: URL] = [:]
        var decodedImages: [Int: NSImage] = [:]
        for (index, image) in analysis.images.enumerated() {
            guard let url = assetStore.resolveImagePath(image.destination, documentURL: documentURL),
                  let key = resolvedAssetKey(url) else { continue }
            usedAssetKeys.insert(key)
            if let decoded = decodedImageStore[key] {
                imageRanges.append(image.range)
                imageURLs[index] = url
                decodedImages[index] = decoded
                continue
            }
            if imageStates[key] == nil { startImageLoad(url: url, key: key) }
        }
        referencedAssetKeys = usedAssetKeys
        decodedImageStore = decodedImageStore.filter { usedAssetKeys.contains($0.key) }
        imageStates = imageStates.filter { usedAssetKeys.contains($0.key) }

        var usedTableSources: Set<String> = []
        let validTables: [(NSRange, MarkdownTable)?] = analysis.tables.map { info -> (NSRange, MarkdownTable)? in
            let source = analysis.source as NSString
            guard info.range.location >= 0, NSMaxRange(info.range) <= source.length else { return nil }
            let raw = source.substring(with: info.range)
            guard let table = cachedTable(source: raw) else { return nil }
            usedTableSources.insert(raw)
            return (info.range, table)
        }
        // Sessions are keyed by table ordinal so typing above a table (which shifts
        // its location) keeps the same session and live grid view.
        var tableSessionsByID: [Int: MarkdownTableSession] = [:]
        for (tableID, value) in validTables.enumerated() {
            guard let (range, table) = value else { continue }
            let session: MarkdownTableSession
            if let existing = tableSessions[tableID] {
                existing.update(table: table, sourceRange: range, onReplaceSource: onReplaceSource)
                session = existing
            } else {
                session = MarkdownTableSession(table: table, sourceRange: range, onReplaceSource: onReplaceSource)
            }
            tableSessionsByID[tableID] = session
        }
        tableSessions = tableSessionsByID
        tableModelCache = tableModelCache.filter { usedTableSources.contains($0.key) }
        let projection = MarkdownProjection(
            analysis: analysis,
            selection: selection,
            revealAll: revealAll,
            renderedImageRanges: onEditBlock == nil ? imageRanges : analysis.images.map(\.range),
            renderedTableRanges: validTables.compactMap { $0?.0 },
            forcedRenderedTableRanges: forcedRenderedTableRanges,
            explicitBlockEditing: onEditBlock != nil,
            editingBlockRange: editingBlockRange
        )

        // Every attribute mutation below is recorded in `log`; the dirty range relies on it.
        var log = AttributeLog()
        let result = NSMutableAttributedString(string: projection.string, attributes: EditorTheme.baseAttributes)
        var hasCodeDecorations = false
        var codeBlockCount = 0
        for span in analysis.spans where span.kind != .syntaxMarker {
            // An ordinal rather than the source offset, so typing above a code block
            // leaves its attribute run (and its layout fragments) unchanged.
            let codeBlockID = span.kind == .codeBlock ? codeBlockCount : nil
            if span.kind == .codeBlock { codeBlockCount += 1 }
            guard let range = projection.displayRange(forSourceRange: span.range), range.length > 0,
                  NSMaxRange(range) <= result.length else { continue }
            if span.kind == .codeBlock || span.kind == .inlineCode { hasCodeDecorations = true }
            apply(span.kind, range: range, codeBlockID: codeBlockID, to: result)
            log.record(.spans, .span(span.kind, codeBlockID: codeBlockID), range)
        }
        // Only visible marker glyphs are dimmed; a hidden marker maps to a zero-length boundary.
        for span in analysis.spans where span.kind == .syntaxMarker {
            guard let range = projection.displayRange(forSourceRange: span.range), range.length > 0,
                  NSMaxRange(range) <= result.length else { continue }
            result.addAttribute(.foregroundColor, value: EditorTheme.syntaxMarkerColor, range: range)
            log.record(.markers, .marker, range)
        }
        let sourceText = analysis.source as NSString
        for item in analysis.listItems {
            let itemLine = sourceText.lineRange(for: NSRange(location: item.markerRange.location, length: 0))
            guard let range = projection.displayRange(forSourceRange: itemLine), range.length > 0,
                  NSMaxRange(range) <= result.length else { continue }
            result.addAttribute(.paragraphStyle, value: listParagraph(depth: item.depth), range: range)
            log.record(.lists, .list(depth: item.depth), range)
        }

        applyCodeTokens(analysis: analysis, projection: projection, to: result, log: &log)
        let blockControls = applyAttachments(
            analysis: analysis,
            projection: projection,
            validTables: validTables,
            tableSessionsByID: tableSessionsByID,
            imageURLs: imageURLs,
            decodedImages: decodedImages,
            onReplaceSource: onReplaceSource,
            onEditBlock: onEditBlock,
            to: result,
            log: &log
        )
        if let editingBlockRange, let range = projection.displayRange(forSourceRange: editingBlockRange), range.length > 0 {
            result.setAttributes(EditorTheme.codeBlockAttributes, range: range)
            log.record(.editing, .editingBlock, range)
            let firstLine = (result.string as NSString).lineRange(for: NSRange(location: range.location, length: 0))
            let paragraph = EditorTheme.codeParagraph.mutableCopy() as! NSMutableParagraphStyle
            paragraph.paragraphSpacingBefore = 34
            result.addAttribute(.paragraphStyle, value: paragraph, range: firstLine)
            log.record(.editing, .editingFirstLine, firstLine)
        }

        let mode = RenderMode(documentURL: documentURL, revealAll: revealAll,
                              forcedRenderedTableRanges: forcedRenderedTableRanges,
                              editingBlockRange: editingBlockRange, explicitBlockEditing: onEditBlock != nil)
        Self.lastSerial &+= 1
        let serial = Self.lastSerial
        let dirtyRange = attributeDirtyRange(display: result.mutableString, log: log, mode: mode)
        baseline = Baseline(serial: serial, display: projection.string, log: log, mode: mode)
        assetsChangedSinceRender = false
        return EditorRender(projection: projection, text: result, blockControls: blockControls,
                            hasCodeDecorations: hasCodeDecorations, serial: serial, attributeDirtyRange: dirtyRange)
    }

    /// The new display range that contains every attribute difference from the
    /// previous render once both display strings are aligned by their common prefix
    /// and suffix (exactly how `applyIncrementally` splices the text).
    ///
    /// Each pass of ops is aligned by its longest common prefix (identical ops lying
    /// wholly inside the common display prefix) and suffix (identical ops shifted by
    /// the length delta, lying wholly inside the common display suffix). A position
    /// outside every unmatched op, old or new, is then covered by the same ops in the
    /// same order in both renders, so its attributes are equal. The result is
    /// expanded to whole paragraphs.
    ///
    /// Returns nil (compare everything) when there is no previous render, the
    /// rendering mode (document URL, reveal-all, forced tables, block editing)
    /// changed, or an image finished decoding since the previous render.
    private func attributeDirtyRange(display: NSString, log: AttributeLog, mode: RenderMode) -> AttributeDirtyRange? {
        guard let baseline, baseline.mode == mode, !assetsChangedSinceRender else { return nil }
        let old = baseline.display as NSString
        let (prefix, suffix) = old.commonUTF16Edges(with: display)
        let oldLength = old.length
        let newLength = display.length
        let delta = newLength - oldLength
        let oldTail = oldLength - suffix
        let newTail = newLength - suffix
        var lower = Int.max
        var upper = Int.min
        func cover(_ start: Int, _ end: Int) {
            lower = min(lower, start)
            upper = max(upper, end)
        }
        for (pass, ops) in log.passes.enumerated() {
            let previous = baseline.log.passes[pass]
            let shared = min(ops.count, previous.count)
            var head = 0
            while head < shared, NSMaxRange(ops[head].range) <= prefix, ops[head].matches(previous[head], shift: 0) {
                head += 1
            }
            var tail = 0
            while tail < shared - head {
                let op = ops[ops.count - 1 - tail]
                guard op.range.location >= newTail, op.matches(previous[previous.count - 1 - tail], shift: delta) else { break }
                tail += 1
            }
            for op in ops[head..<(ops.count - tail)] { cover(op.range.location, NSMaxRange(op.range)) }
            // Old ops map into new coordinates; anything inside the changed middle maps
            // to the new middle, which the splice rewrites anyway.
            for op in previous[head..<(previous.count - tail)] {
                let start = op.range.location, end = NSMaxRange(op.range)
                cover(start < prefix ? start : (start >= oldTail ? start + delta : prefix),
                      end <= prefix ? end : (end > oldTail ? end + delta : newTail))
            }
        }
        var range = NSRange(location: prefix, length: 0)
        if lower < upper {
            let start = min(max(0, lower), newLength)
            range = display.paragraphRange(for: NSRange(location: start, length: min(upper, newLength) - start))
        }
        return AttributeDirtyRange(range: range, baseSerial: baseline.serial, baseLength: oldLength,
                                   commonPrefix: prefix, commonSuffix: suffix)
    }

    private func apply(_ kind: MarkdownSpan.Kind, range: NSRange, codeBlockID: Int?, to text: NSMutableAttributedString) {
        switch kind {
        case .heading(let level):
            text.addAttributes([
                .font: EditorTheme.headingFont(level: level),
                .paragraphStyle: EditorTheme.headingParagraph(level: level),
            ], range: range)
        case .strong:
            transformFont(in: text, range: range, bold: true)
        case .emphasis:
            transformFont(in: text, range: range, bold: false)
        case .strikethrough:
            text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        case .inlineCode:
            text.addAttributes([.font: EditorTheme.codeFont, .tulisInlineCode: true], range: range)
        case .codeBlock:
            var attributes: [NSAttributedString.Key: Any] = [
                .font: EditorTheme.codeFont,
                .paragraphStyle: EditorTheme.codeParagraph,
            ]
            if let codeBlockID { attributes[.tulisCodeBlock] = codeBlockID }
            text.addAttributes(attributes, range: range)
        case .link:
            text.addAttribute(.foregroundColor, value: NSColor.linkColor, range: range)
        case .blockQuote:
            text.addAttributes([.foregroundColor: EditorTheme.quoteTextColor, .paragraphStyle: EditorTheme.quoteParagraph], range: range)
        case .syntaxMarker: break
        }
    }

    private func applyCodeTokens(analysis: MarkdownAnalysis, projection: MarkdownProjection, to text: NSMutableAttributedString, log: inout AttributeLog) {
        let source = analysis.source as NSString
        for code in analysis.codeBlocks {
            guard code.contentRange.location >= 0, NSMaxRange(code.contentRange) <= source.length else { continue }
            let codeString = source.substring(with: code.contentRange)
            for token in cachedCodeTokens(code: codeString, language: code.language) {
                let sourceRange = NSRange(location: code.contentRange.location + token.range.location, length: token.range.length)
                guard let range = projection.displayRange(forSourceRange: sourceRange), range.length > 0,
                      NSMaxRange(range) <= text.length else { continue }
                text.addAttribute(.foregroundColor, value: EditorTheme.codeTokenColor(token.kind), range: range)
                log.record(.tokens, .token(token.kind), range)
            }
        }
        codeTokenCache = codeTokenCache.filter { usedCodeTokenKeys.contains($0.key) }
    }

    private func cachedTable(source: String) -> MarkdownTable? {
        if let table = tableModelCache[source] { return table }
        guard let table = MarkdownTable(source: source) else { return nil }
        tableModelCache[source] = table
        return table
    }

    private func cachedCodeTokens(code: String, language: String?) -> [CodeToken] {
        let key = CodeTokenKey(code: code, language: language)
        usedCodeTokenKeys.insert(key)
        if let tokens = codeTokenCache[key] { return tokens }
        let tokens = CodeSyntaxHighlighter.tokens(in: code, language: language)
        codeTokenCache[key] = tokens
        return tokens
    }

    private func applyAttachments(analysis: MarkdownAnalysis, projection: MarkdownProjection, validTables: [(NSRange, MarkdownTable)?], tableSessionsByID: [Int: MarkdownTableSession], imageURLs: [Int: URL], decodedImages: [Int: NSImage], onReplaceSource: @escaping (NSRange, String) -> Void, onEditBlock: ((NSRange) -> Void)?, to text: NSMutableAttributedString, log: inout AttributeLog) -> [EditorBlockControl] {
        var controls: [EditorBlockControl] = []
        var blocks: [String: MarkdownBlockAttachment] = [:]
        var tasks: [Int: MarkdownTaskAttachment] = [:]
        var tables: [Int: MarkdownTableAttachment] = [:]
        var images: [Int: MarkdownImageAttachment] = [:]
        var rules: [Int: NSTextAttachment] = [:]
        for segment in projection.segments {
            guard case .attachment(let attachment) = segment.kind, segment.displayRange.length == 1,
                  NSMaxRange(segment.displayRange) <= text.length else { continue }
            let native: NSTextAttachment?
            switch attachment {
            case .task(let itemID, let checked):
                guard analysis.listItems.indices.contains(itemID), let sourceRange = analysis.listItems[itemID].checkboxRange else { continue }
                let toggle = { onReplaceSource(sourceRange, checked ? "[ ]" : "[x]") }
                let ordinal = tasks.count
                let task: MarkdownTaskAttachment
                if let existing = taskAttachments[ordinal], existing.checked == checked {
                    existing.onToggle = toggle
                    task = existing
                } else {
                    task = MarkdownTaskAttachment(checked: checked, onToggle: toggle)
                }
                tasks[ordinal] = task
                native = task
            case .image(let imageID) where onEditBlock != nil:
                let info = analysis.images[imageID]
                let image = decodedImages[imageID]
                let key = "image:\(imageID):\(info.destination):\(info.alt):\(image.map { ObjectIdentifier($0).hashValue } ?? 0)"
                let attachment = blockAttachments[key] ?? MarkdownBlockAttachment(
                    preview: MarkdownBlockPreview(content: .image(image, alt: info.alt, status: "Image not available. Edit to check the path."), onEdit: {}), sourceRange: segment.sourceRange)
                attachment.sourceRange = segment.sourceRange
                attachment.preview.onEdit = { onEditBlock?(segment.sourceRange) }
                blocks[key] = attachment
                controls.append(EditorBlockControl(identity: ObjectIdentifier(attachment), location: segment.displayRange.location, preview: attachment.preview, table: nil))
                native = attachment
            case .code(let codeID):
                let code = analysis.codeBlocks[codeID]
                let raw = (analysis.source as NSString).substring(with: code.contentRange)
                let key = "code:\(codeID):\(code.language ?? ""):\(raw)"
                let attachment = blockAttachments[key] ?? MarkdownBlockAttachment(
                    preview: MarkdownBlockPreview(content: .code(raw, language: code.language), onEdit: {}), sourceRange: segment.sourceRange)
                attachment.sourceRange = segment.sourceRange
                attachment.preview.onEdit = { onEditBlock?(segment.sourceRange) }
                blocks[key] = attachment
                controls.append(EditorBlockControl(identity: ObjectIdentifier(attachment), location: segment.displayRange.location, preview: attachment.preview, table: nil))
                native = attachment
            case .image(let imageID):
                guard imageURLs[imageID] != nil, let image = decodedImages[imageID] else { continue }
                let ordinal = images.count
                let attachment = imageAttachments[ordinal].flatMap { $0.image === image ? $0 : nil } ?? MarkdownImageAttachment(image: image)
                images[ordinal] = attachment
                native = attachment
            case .table(let tableID):
                guard validTables.indices.contains(tableID), validTables[tableID] != nil,
                      let session = tableSessionsByID[tableID] else { continue }
                let table: MarkdownTableAttachment
                if let existing = tableAttachments[tableID], existing.session === session,
                   case .table(let previous) = existing.preview.content, previous == session.table {
                    table = existing
                } else {
                    table = MarkdownTableAttachment(session: session)
                }
                table.preview.onEdit = { onEditBlock?(segment.sourceRange) }
                tables[tableID] = table
                controls.append(EditorBlockControl(identity: ObjectIdentifier(table), location: segment.displayRange.location, preview: table.preview, table: table))
                native = table
            case .thematicBreak:
                let ordinal = rules.count
                let rule = ruleAttachments[ordinal] ?? {
                    let rule = MarkdownRuleAttachment()
                    rule.image = Self.thematicBreakImage
                    rule.bounds = CGRect(x: 0, y: -2, width: 680, height: 1)
                    return rule
                }()
                rules[ordinal] = rule
                native = rule
            }
            if let native {
                text.removeAttribute(.tulisCodeBlock, range: segment.displayRange)
                text.removeAttribute(.tulisInlineCode, range: segment.displayRange)
                text.addAttribute(.attachment, value: native, range: segment.displayRange)
                text.addAttribute(.font, value: EditorTheme.bodyFont, range: segment.displayRange)
                log.record(.attachments, .attachment, segment.displayRange, attachment: native)
            }
        }
        blockAttachments = blocks
        taskAttachments = tasks
        tableAttachments = tables
        imageAttachments = images
        ruleAttachments = rules
        return controls
    }

    private func transformFont(in text: NSMutableAttributedString, range: NSRange, bold: Bool) {
        text.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let current = value as? NSFont ?? EditorTheme.bodyFont
            let key = FontTraitKey(font: current, bold: bold)
            let converted: NSFont
            if let cached = fontTraitCache[key] {
                converted = cached
            } else {
                converted = NSFontManager.shared.convert(current, toHaveTrait: bold ? .boldFontMask : .italicFontMask).withSize(current.pointSize)
                fontTraitCache[key] = converted
            }
            text.addAttribute(.font, value: converted, range: subrange)
        }
    }

    private func listParagraph(depth: Int) -> NSParagraphStyle {
        if let cached = listParagraphs[depth] { return cached }
        let paragraph = (EditorTheme.bodyParagraph.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        // The projection already inserts a small depth prefix on the marker line;
        // use the paragraph indent for wrapped lines to keep both aligned.
        paragraph.firstLineHeadIndent = 0
        paragraph.headIndent = CGFloat(depth) * 20 + 18
        listParagraphs[depth] = paragraph
        return paragraph
    }

    private func resolvedAssetKey(_ url: URL) -> AssetKey? {
        let now = Date()
        if let cached = statCache[url], now.timeIntervalSince(cached.checked) < Self.statTTL { return cached.key }
        let key = Self.assetKey(url)
        statCache[url] = CachedStat(key: key, checked: now)
        return key
    }

    nonisolated private static func assetKey(_ url: URL) -> AssetKey? {
        guard url.isFileURL else { return nil }
        let resolved = url.resolvingSymlinksInPath()
        guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size <= maxImageBytes,
              let modified = values.contentModificationDate else { return nil }
        return AssetKey(path: url.standardizedFileURL.path, byteCount: size, modified: modified.timeIntervalSince1970)
    }

    private func startImageLoad(url: URL, key: AssetKey) {
        imageStates[key] = .loading
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let image = Self.decodeImage(url: url)
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.referencedAssetKeys.contains(key) else {
                    self.imageStates.removeValue(forKey: key)
                    return
                }
                guard let image else {
                    self.imageStates[key] = .failed
                    return
                }
                self.decodeCounts[key.path, default: 0] += 1
                self.decodedImageStore[key] = NSImage(cgImage: image.value, size: NSSize(width: image.value.width, height: image.value.height))
                self.imageStates[key] = .ready
                self.assetsChangedSinceRender = true
                self.scheduleAssetRefresh()
            }
        }
    }

    /// One refresh follows a batch of completions.
    private func scheduleAssetRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshScheduled = false
                self.pendingAssetRefresh?()
            }
        }
    }

    nonisolated private static func decodeImage(url: URL) -> DecodedImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxThumbnailPixels, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let rawType = CGImageSourceGetType(source),
              decodableImageTypes.contains(rawType as String),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return DecodedImage(value: image)
    }
}

private struct DecodedImage: @unchecked Sendable { let value: CGImage }

@MainActor
private final class MarkdownRuleAttachment: NSTextAttachment {
    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation, textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        let available = [textContainer?.size.width ?? 0, proposedLineFragment.width].first(where: { $0.isFinite && $0 > 120 }) ?? 680
        return CGRect(x: 0, y: -2, width: available, height: 1)
    }
}

@MainActor
private final class MarkdownImageAttachment: NSTextAttachment {
    nonisolated let imageSize: NSSize
    init(image: NSImage) {
        imageSize = image.size
        super.init(data: nil, ofType: nil)
        self.image = image
        bounds = boundsForWidth(680)
    }
    required init?(coder: NSCoder) { nil }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation, textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        let available = [textContainer?.size.width ?? 0, proposedLineFragment.width].first(where: { $0.isFinite && $0 > 120 }) ?? 680
        return boundsForWidth(available)
    }

    private nonisolated func boundsForWidth(_ width: CGFloat) -> CGRect {
        let scale = min(1, width / max(1, imageSize.width))
        return CGRect(x: 0, y: 0, width: imageSize.width * scale, height: imageSize.height * scale)
    }
}
