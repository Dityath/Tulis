import AppKit
import Testing
import TulisCore
@testable import Tulis

@MainActor
private func hardeningDecodedNames(_ presentation: EditorPresentation) -> Set<String> {
    Set(presentation.decodeCounts.keys.map { URL(fileURLWithPath: $0).lastPathComponent })
}

@MainActor
private func hardeningRender(_ source: String, in folder: HardeningFolder) -> EditorPresentation {
    let presentation = EditorPresentation()
    _ = presentation.render(analysis: MarkdownAnalysis(source: source),
                            selection: NSRange(location: (source as NSString).length, length: 0),
                            documentURL: folder.document, revealAll: false, onReplaceSource: { _, _ in })
    return presentation
}

@MainActor
@Suite("Hardening H14: which image files are decoded", .serialized)
struct HardeningImageDecodeTests {
    @Test("H14: a PDF referenced as an image is not decoded")
    func pdfReferenceIsNotDecoded() async throws {
        let folder = try HardeningFolder()
        defer { folder.remove() }
        try HardeningImages.writePDF(to: folder.url.appendingPathComponent("embed.pdf"))
        try HardeningImages.png.write(to: folder.url.appendingPathComponent("photo.png"))
        let presentation = hardeningRender("![pdf](embed.pdf)\n\n![photo](photo.png)\n\ntail", in: folder)

        // The PNG proves the decoder ran. Its load starts after the PDF's, so a PDF decode, if any, has had time to land.
        let pngDecoded = try await hardeningWait { hardeningDecodedNames(presentation).contains("photo.png") }
        try #require(pngDecoded, "the PNG was never decoded; decoded=\(presentation.decodeCounts)")
        _ = try await hardeningWait(timeout: .seconds(2)) { hardeningDecodedNames(presentation).contains("embed.pdf") }
        withKnownIssue("H14") {
            #expect(hardeningDecodedNames(presentation) == ["photo.png"], "decoded=\(presentation.decodeCounts)")
        }
    }

    @Test("H14: a PDF saved under an image name is not decoded")
    func pdfWithImageExtensionIsNotDecoded() async throws {
        let folder = try HardeningFolder()
        defer { folder.remove() }
        try HardeningImages.writePDF(to: folder.url.appendingPathComponent("scan.png"))
        try HardeningImages.png.write(to: folder.url.appendingPathComponent("photo.png"))
        let presentation = hardeningRender("![scan](scan.png)\n\n![photo](photo.png)\n\ntail", in: folder)

        let pngDecoded = try await hardeningWait { hardeningDecodedNames(presentation).contains("photo.png") }
        try #require(pngDecoded, "the PNG was never decoded; decoded=\(presentation.decodeCounts)")
        _ = try await hardeningWait(timeout: .seconds(2)) { hardeningDecodedNames(presentation).contains("scan.png") }
        withKnownIssue("H14") {
            #expect(hardeningDecodedNames(presentation) == ["photo.png"], "decoded=\(presentation.decodeCounts)")
        }
    }

    @Test("H14: a JPEG photo with an uppercase extension is still decoded")
    func jpegWithUppercaseExtensionIsDecoded() async throws {
        let folder = try HardeningFolder()
        defer { folder.remove() }
        try HardeningImages.jpeg().write(to: folder.url.appendingPathComponent("IMG_0001.JPG"))
        let presentation = hardeningRender("![photo](IMG_0001.JPG)\n\ntail", in: folder)

        let decoded = try await hardeningWait { hardeningDecodedNames(presentation).contains("IMG_0001.JPG") }
        #expect(decoded, "decoded=\(presentation.decodeCounts)")
    }
}
