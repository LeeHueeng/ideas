import Foundation
import PDFKit
import Vision
import AppKit

enum DocumentParserError: Error {
    case unsupportedFormat(String)
    case readFailure(String)
}

struct DocumentParser {
    /// File extensions handled directly as images. Vision's text recognition
    /// supports anything `NSImage` / `CGImageSource` can load.
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp"
    ]

    static func readText(from url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf":
            return try readPDF(url: url)
        case "txt", "md", "markdown", "text":
            return try readPlain(url: url)
        case "rtf":
            return try readRTF(url: url)
        case _ where imageExtensions.contains(ext):
            return try readImage(url: url)
        default:
            // Last-chance: try as plain text
            if let str = try? String(contentsOf: url, encoding: .utf8) {
                return str
            }
            throw DocumentParserError.unsupportedFormat(ext.isEmpty ? "(none)" : ext)
        }
    }

    /// OCR a single image file. Vision's `accurate` recognition handles
    /// Korean + English; for clear screenshots of competition postings this
    /// gives near-perfect output. Multi-page images are not a thing — a
    /// scanned PDF goes through `readPDF` instead.
    private static func readImage(url: URL) throws -> String {
        guard let image = NSImage(contentsOf: url),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw DocumentParserError.readFailure("이미지 로드 실패: \(url.lastPathComponent)")
        }
        return recognizeText(in: cgImage)
    }

    /// Synchronous OCR helper. Run on a background thread when called from a
    /// UI context — Vision can block for a few hundred ms on a busy poster.
    private static func recognizeText(in cgImage: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        // Korean first so 공고문 captions hit the right language model;
        // English second since competition posters often mix in headings.
        request.recognitionLanguages = ["ko-KR", "en-US"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        guard let observations = request.results else { return "" }
        // Each VNRecognizedTextObservation may contain several candidates;
        // we take the top one and join by newlines so paragraph structure
        // is at least roughly preserved for downstream extractors.
        let lines = observations.compactMap { obs in
            obs.topCandidates(1).first?.string
        }
        return lines.joined(separator: "\n")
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
