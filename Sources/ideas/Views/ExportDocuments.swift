import SwiftUI
import UniformTypeIdentifiers

/// FileDocument wrapper for plain-text payloads (Markdown / CSV) that the
/// system save panel can hand off to disk.
struct TextDocument: FileDocument {
    static var readableContentTypes: [UTType] = [.plainText, .commaSeparatedText]
    static var writableContentTypes: [UTType] = [.plainText, .commaSeparatedText]
    var text: String
    var contentType: UTType
    init(text: String, contentType: UTType) {
        self.text = text
        self.contentType = contentType
    }
    init(configuration: ReadConfiguration) throws {
        self.text = ""
        self.contentType = .plainText
        if let data = configuration.file.regularFileContents {
            self.text = String(data: data, encoding: .utf8) ?? ""
        }
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = text.data(using: .utf8) ?? Data()
        return FileWrapper(regularFileWithContents: data)
    }
}

/// Binary FileDocument used to hand the WKWebView-rendered PDF bytes off to
/// the system save panel. Renamed from "PDFDocument" to avoid collision with
/// `PDFKit.PDFDocument` which is imported transitively via `DocumentParser`.
struct ExportPDFDocument: FileDocument {
    static var readableContentTypes: [UTType] = [.pdf]
    static var writableContentTypes: [UTType] = [.pdf]
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
