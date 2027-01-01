import SwiftUI
import TulisCore
import UniformTypeIdentifiers

extension UTType {
    static let markdown = UTType(importedAs: "net.daringfireball.markdown")
}

struct MarkdownDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.markdown, .plainText]
    static let writableContentTypes: [UTType] = [.markdown, .plainText]

    private final class EncodingInfo: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: TextFileEncoding

        init(_ value: TextFileEncoding) {
            self.storage = value
        }

        var value: TextFileEncoding {
            get {
                lock.lock()
                defer { lock.unlock() }
                return storage
            }
            set {
                lock.lock()
                defer { lock.unlock() }
                storage = newValue
            }
        }
    }

    var text: String
    private let encodingInfo: EncodingInfo

    var encoding: TextFileEncoding {
        encodingInfo.value
    }

    init(text: String = "") {
        self.text = text
        self.encodingInfo = EncodingInfo(.utf8)
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.init(data: data)
    }

    init(data: Data) {
        let decoded = TextFileEncoding.decode(data)
        self.text = decoded.text
        self.encodingInfo = EncodingInfo(decoded.encoding)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data())
    }

    func data() -> Data {
        let encoding = TextFileEncoding.writableEncoding(for: text, preferred: encodingInfo.value)
        encodingInfo.value = encoding
        return TextFileEncoding.encode(text, using: encoding)
    }
}
