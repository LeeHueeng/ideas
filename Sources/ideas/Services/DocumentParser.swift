import Foundation
import PDFKit

enum DocumentParserError: Error {
    case unsupportedFormat(String)
    case readFailure(String)
}

struct DocumentParser {
    static func readText(from url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf":
            return try readPDF(url: url)
        case "txt", "md", "markdown", "text":
            return try readPlain(url: url)
        case "rtf":
            return try readRTF(url: url)
        default:
            // Last-chance: try as plain text
            if let str = try? String(contentsOf: url, encoding: .utf8) {
                return str
            }
            throw DocumentParserError.unsupportedFormat(ext.isEmpty ? "(none)" : ext)
        }
    }

    private static func readPlain(url: URL) throws -> String {
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            if let data = try? Data(contentsOf: url),
               let str = String(data: data, encoding: .utf16) {
                return str
            }
            throw DocumentParserError.readFailure(error.localizedDescription)
        }
    }

    private static func readRTF(url: URL) throws -> String {
        guard let data = try? Data(contentsOf: url),
              let attr = try? NSAttributedString(data: data,
                                                 options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                 documentAttributes: nil) else {
            throw DocumentParserError.readFailure("RTF read failed")
        }
        return attr.string
    }

    private static func readPDF(url: URL) throws -> String {
        guard let doc = PDFDocument(url: url) else {
            throw DocumentParserError.readFailure("PDF open failed")
        }
        var collected = ""
        for i in 0..<doc.pageCount {
            if let page = doc.page(at: i), let text = page.string {
                collected.append(text)
                collected.append("\n")
            }
        }
        return collected
    }
}
