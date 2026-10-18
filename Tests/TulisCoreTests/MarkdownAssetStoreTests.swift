import Foundation
import Testing
@testable import TulisCore

private let validPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p1sAAAAASUVORK5CYII=")!

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func importsUniqueValidatedImageAndEncodesMarkdownPath() throws {
    let folder = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let document = folder.appendingPathComponent("A [draft] note.md")
    let store = MarkdownAssetStore()

    let first = try store.importImage(data: validPNG, fileExtension: "png", documentURL: document)
    let second = try store.importImage(data: validPNG, fileExtension: "png", documentURL: document)

    #expect(first.relativePath == "A [draft] note.assets/A--draft--note-image.png")
    let parsedDestination = MarkdownAnalysis(source: first.markdown).images.first?.destination
    #expect(parsedDestination != nil)
    #expect(store.resolveImagePath(parsedDestination!, documentURL: document) == first.fileURL)
    #expect(first.fileURL != second.fileURL)
    #expect(try Data(contentsOf: first.fileURL) == validPNG)
    #expect(try Data(contentsOf: second.fileURL) == validPNG)
}

@Test func importedMarkdownRoundTripsSpecialFilenameCharacters() throws {
    let folder = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = MarkdownAssetStore()

    for name in ["draft).md", "draft#.md", "draft?.md", "spaces (and) [brackets] # ? % é 🙂.md"] {
        let document = folder.appendingPathComponent(name)
        let imported = try store.importImage(data: validPNG, fileExtension: "png", documentURL: document)
        let parsedDestination = MarkdownAnalysis(source: imported.markdown).images.first?.destination
        #expect(parsedDestination != nil)
        #expect(store.resolveImagePath(parsedDestination!, documentURL: document) == imported.fileURL)
    }
}

@Test func rejectsUnsavedDocumentAndInvalidImage() {
    let store = MarkdownAssetStore()
    #expect(throws: MarkdownAssetStore.AssetError.unsavedDocument) {
        try store.importImage(data: validPNG, fileExtension: "png", documentURL: nil)
    }
    #expect(throws: MarkdownAssetStore.AssetError.invalidImage) {
        try store.importImage(data: Data("not image".utf8), fileExtension: "png", documentURL: URL(fileURLWithPath: "/tmp/note.md"))
    }
}

@Test func rejectsSymlinkAssetDirectoryAndFailedDirectoryWrite() throws {
    let folder = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let outside = folder.appendingPathComponent("outside", isDirectory: true)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    let document = folder.appendingPathComponent("note.md")
    let assets = folder.appendingPathComponent("note.assets", isDirectory: true)
    try FileManager.default.createSymbolicLink(at: assets, withDestinationURL: outside)
    #expect(throws: MarkdownAssetStore.AssetError.unsafeAssetDirectory) {
        try MarkdownAssetStore().importImage(data: validPNG, fileExtension: "png", documentURL: document)
    }

    try FileManager.default.removeItem(at: assets)
    try Data().write(to: assets)
    #expect(throws: MarkdownAssetStore.AssetError.unsafeAssetDirectory) {
        try MarkdownAssetStore().importImage(data: validPNG, fileExtension: "png", documentURL: document)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
}

@Test func resolvesRelativeAndEscapingReadPathsButRejectsMalformedOrRemoteURLs() throws {
    let folder = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let document = folder.appendingPathComponent("docs/note.md")
    let store = MarkdownAssetStore()

    #expect(store.resolveImagePath("../shared/a%20b.png", documentURL: document)?.path == folder.appendingPathComponent("shared/a b.png").standardizedFileURL.path)
    #expect(store.resolveImagePath("https://example.test/a.png", documentURL: document) == nil)
    #expect(store.resolveImagePath("bad%2", documentURL: document) == nil)
    #expect(store.resolveImagePath("a%00b.png", documentURL: document) == nil)
    #expect(store.resolveImagePath("asset.png", documentURL: URL(string: "https://example.test/note.md")) == nil)
    #expect(store.resolveImagePath("asset.png", documentURL: nil) == nil)
}

@Test func rejectsUnsafeExtensionAndNonFileImportSource() throws {
    let folder = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = MarkdownAssetStore()
    #expect(throws: MarkdownAssetStore.AssetError.invalidFileExtension) {
        try store.importImage(data: validPNG, fileExtension: "../png", documentURL: folder.appendingPathComponent("note.md"))
    }
    #expect(throws: MarkdownAssetStore.AssetError.invalidDocumentURL) {
        try store.importImage(at: URL(string: "https://example.test/image.png")!, documentURL: folder.appendingPathComponent("note.md"))
    }
}

@Test func rejectsNonImageExtensionsAndAcceptsAllowlist() throws {
    let folder = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let document = folder.appendingPathComponent("note.md")
    let store = MarkdownAssetStore()
    for ext in ["html", "svg", ".HTML", "js"] {
        #expect(throws: MarkdownAssetStore.AssetError.invalidFileExtension) {
            try store.importImage(data: validPNG, fileExtension: ext, documentURL: document)
        }
    }
    let imported = try store.importImage(data: validPNG, fileExtension: "PNG", documentURL: document)
    #expect(imported.relativePath.hasSuffix(".png"))
    #expect(MarkdownAssetStore.defaultMaximumImageBytes == 25 * 1024 * 1024)
}
