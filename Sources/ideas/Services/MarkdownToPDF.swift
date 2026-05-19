import Foundation
import WebKit
import AppKit
import PDFKit

/// Renders a markdown string to a PDF `Data` blob via an off-screen WKWebView.
///
/// WKWebView gives us multi-page pagination, embedded fonts, image rendering
/// and proper Korean glyph handling for free — far less code than building
/// a CoreText `CTFramesetter` pipeline from scratch.
enum MarkdownToPDF {

    /// Render N sections into one paginated PDF. Each section is laid out +
    /// printed individually, then their pages are stitched together with
    /// PDFKit. This is dramatically faster than throwing all N into one
    /// giant WKWebView (which causes the main thread to beachball on
    /// large jobs) AND lets the UI breathe between sections via
    /// `Task.yield()`.
    ///
    /// `jobTitle` ends up in the merged PDF's metadata (Title field).
    /// `onProgress` is called on the main actor with (done, total) after
    /// each section finishes.
    @MainActor
    static func renderSections(
        _ sections: [(title: String, markdown: String)],
        jobTitle: String,
        onProgress: (@MainActor (Int, Int) -> Void)? = nil
    ) async -> Data? {
        guard !sections.isEmpty else { return nil }

        let merged = PDFKit.PDFDocument()
        for (i, section) in sections.enumerated() {
            let isLast = i == sections.count - 1
            // Only the last section gets the attribution footer so it
            // appears once at the very end of the merged file.
            let body = isLast
                ? section.markdown + ExportFooter.markdownTrailer
                : section.markdown
            if let data = await renderOne(markdown: body, title: section.title),
               let doc = PDFKit.PDFDocument(data: data) {
                for p in 0..<doc.pageCount {
                    if let page = doc.page(at: p) {
                        merged.insert(page, at: merged.pageCount)
                    }
                }
            }
            onProgress?(i + 1, sections.count)
            // Yield back to the runloop so the spinner / banner can repaint.
            await Task.yield()
        }

        merged.documentAttributes = [
            PDFDocumentAttribute.titleAttribute: jobTitle,
            PDFDocumentAttribute.authorAttribute: ExportFooter.appAttribution,
            PDFDocumentAttribute.creatorAttribute: ExportFooter.appAttribution,
            PDFDocumentAttribute.producerAttribute: ExportFooter.appAttribution,
            PDFDocumentAttribute.subjectAttribute: "기획서",
            PDFDocumentAttribute.keywordsAttribute: ["hueeng ideas", "기획서"]
        ]
        return merged.dataRepresentation()
    }

    /// Single-section convenience that mirrors the old `render(markdown:title:)`
    /// signature so callers exporting one document don't pay the overhead of
    /// the merge path.
    @MainActor
    static func render(markdown: String, title: String = "기획서") async -> Data? {
        await renderSections(
            [(title: title, markdown: markdown)],
            jobTitle: title
        )
    }

    /// Layout one markdown chunk and return paginated A4 PDF data. Built on
    /// `WKWebView.pdf(configuration:)` (truly async, never blocks main) +
    /// PDFKit/CG slicing. This replaces `NSPrintOperation.run()` which was
    /// synchronous main-thread blocking — for 10-draft jobs that caused the
    /// beachball even with `Task.yield()` between sections.
    @MainActor
    private static func renderOne(markdown: String, title: String) async -> Data? {
        let html = htmlPage(title: title, markdown: markdown)

        // Content area = A4 minus L/R margins. We size the webview to the
        // content width, then we'll grow its height to match what
        // `document.body.scrollHeight` reports.
        let pageSize = NSSize(width: 595, height: 842)
        let margins = (top: CGFloat(50), left: CGFloat(40),
                       bottom: CGFloat(50), right: CGFloat(40))
        let contentWidth = pageSize.width - margins.left - margins.right
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: 2000))

        // Off-screen window so layout actually runs; never ordered in.
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000),
                                size: NSSize(width: contentWidth, height: 2000)),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = webView

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let delegate = LoadDelegate { cont.resume() }
            webView.navigationDelegate = delegate
            objc_setAssociatedObject(webView, &kDelegateKey, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            webView.loadHTMLString(html, baseURL: nil)
        }

        // Layout settle + image / font loading.
        try? await Task.sleep(nanoseconds: 250_000_000)

        // Ask the page how tall it actually is, then size the webview to
        // match so the PDF capture rect contains everything.
        let contentHeight: CGFloat = await {
            do {
                let raw = try await webView.evaluateJavaScript(
                    "Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)"
                )
                if let n = raw as? NSNumber { return CGFloat(n.doubleValue) }
                if let d = raw as? Double   { return CGFloat(d) }
                return 2000
            } catch {
                return 2000
            }
        }()
        let totalHeight = max(contentHeight, 200)
        webView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: totalHeight)
        try? await Task.sleep(nanoseconds: 80_000_000)

        // Capture the entire content as ONE tall PDF page.
        // WKWebView.pdf(configuration:) is genuinely async — the heavy work
        // happens off the calling actor's tick, so the spinner / banner
        // keep ticking while it runs.
        let config = WKPDFConfiguration()
        config.rect = NSRect(x: 0, y: 0, width: contentWidth, height: totalHeight)
        let giantPDF: Data
        do {
            giantPDF = try await webView.pdf(configuration: config)
        } catch {
            window.contentView = nil
            return nil
        }
        window.contentView = nil

        // Slice the one tall page into A4-sized pages using CGContext +
        // PDFKit. Pure CG drawing — no WebKit involvement, runs fast.
        return sliceTallPDFIntoPages(
            giantPDF,
            pageSize: pageSize,
            margins: margins
        )
    }

    /// Render a single tall PDF page into a multi-page A4 PDF, avoiding
    /// cuts through text lines.
    ///
    /// We ask PDFKit for the y-bounds of every text line on the source
    /// page (via `selectionsByLine()`). When the naive cut would land in
    /// the middle of a line, we bump the cut UP to just above that line so
    /// the whole line moves to the next page. If the offending line is so
    /// tall it would shrink the current page below half its usable height
    /// (e.g. a giant code block taller than one A4 page), we give up and
    /// accept the cut — better a small visual glitch than an empty page.
    private static func sliceTallPDFIntoPages(
        _ data: Data,
        pageSize: NSSize,
        margins: (top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat)
    ) -> Data? {
        guard let provider = CGDataProvider(data: data as CFData),
              let sourceDoc = CGPDFDocument(provider),
              let cgPage = sourceDoc.page(at: 1),
              let pdfKitDoc = PDFKit.PDFDocument(data: data),
              let pdfKitPage = pdfKitDoc.page(at: 0) else {
            return nil
        }
        let sourceBox = cgPage.getBoxRect(.mediaBox)
        let usableHeight = pageSize.height - margins.top - margins.bottom

        // Extract per-line y-extents from PDFKit. Sorted by top desc so the
        // crossing-check loop hits high lines first.
        let pageBounds = pdfKitPage.bounds(for: .mediaBox)
        let allSelection = pdfKitPage.selection(for: pageBounds)
        let lineBounds: [(top: CGFloat, bottom: CGFloat)] = (allSelection?.selectionsByLine() ?? [])
            .map { sel -> (top: CGFloat, bottom: CGFloat) in
                let b = sel.bounds(for: pdfKitPage)
                // Inflate by 1pt on each side — PDFKit's line bounds are
                // sometimes a hair tight and we'd rather over-protect.
                return (top: b.maxY + 1, bottom: b.minY - 1)
            }
            .sorted { $0.top > $1.top }

        let outData = NSMutableData()
        guard let consumer = CGDataConsumer(data: outData as CFMutableData) else {
            return nil
        }
        var mediaBox = NSRect(origin: .zero, size: pageSize)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return nil
        }

        // Walk top-to-bottom in source coordinates. PDF coord system is
        // bottom-left origin, so "top of source" = high y, "bottom" = 0.
        let sourceHeight = sourceBox.height
        var cursorTop = sourceHeight  // y-coord of the next slice's top edge
        // Safety floor: don't shrink a page below half its usable height
        // just to dodge one stubborn line.
        let minSliceHeight = usableHeight * 0.5

        while cursorTop > 0.5 {
            // Naive cut.
            var sliceBottom = max(0, cursorTop - usableHeight)
            // Only adjust if there's content below (i.e. we're not on the
            // last page anyway).
            if sliceBottom > 0 {
                // Find a line whose y-range straddles `sliceBottom`. That's
                // the line we'd cut through — push the bottom up to its top.
                for line in lineBounds {
                    // Lines are sorted top-desc; stop once we drop below the
                    // current slice entirely.
                    if line.top < sliceBottom { break }
                    if line.bottom < sliceBottom && line.top > sliceBottom && line.top <= cursorTop {
                        let proposed = line.top
                        if (cursorTop - proposed) >= minSliceHeight {
                            sliceBottom = proposed
                        }
                        // Otherwise the line is too tall; accept the original
                        // cut and break to avoid endlessly searching.
                        break
                    }
                }
            }

            let sliceTop = cursorTop
            let sliceHeight = sliceTop - sliceBottom
            if sliceHeight < 1 { break }

            ctx.beginPDFPage(nil)
            ctx.saveGState()

            // Clip in output-page coords so source content outside the
            // slice doesn't bleed into this page's margins.
            let destRect = NSRect(
                x: margins.left,
                y: pageSize.height - margins.top - sliceHeight,
                width: sourceBox.width,
                height: sliceHeight
            )
            ctx.clip(to: destRect)

            let outputSliceTopY = pageSize.height - margins.top
            ctx.translateBy(x: margins.left, y: outputSliceTopY - sliceTop)
            ctx.drawPDFPage(cgPage)

            ctx.restoreGState()
            ctx.endPDFPage()

            cursorTop = sliceBottom
        }
        ctx.closePDF()
        return outData as Data
    }

    /// Write PDF metadata (title, author, creator, producer, subject) so
    /// readers like Preview show "hueeng ideas" as the source app and the
    /// project title in the Info inspector.
    private static func applyMetadata(to pdfData: Data, title: String) -> Data {
        guard let doc = PDFKit.PDFDocument(data: pdfData) else { return pdfData }
        doc.documentAttributes = [
            PDFDocumentAttribute.titleAttribute: title,
            PDFDocumentAttribute.authorAttribute: ExportFooter.appAttribution,
            PDFDocumentAttribute.creatorAttribute: ExportFooter.appAttribution,
            PDFDocumentAttribute.producerAttribute: ExportFooter.appAttribution,
            PDFDocumentAttribute.subjectAttribute: "기획서",
            PDFDocumentAttribute.keywordsAttribute: ["hueeng ideas", "기획서"]
        ]
        return doc.dataRepresentation() ?? pdfData
    }

    /// Wrap the markdown body in a fully styled HTML document. The CSS is
    /// inlined so the PDF renders identically without any file dependencies.
    private static func htmlPage(title: String, markdown: String) -> String {
        let body = markdownToHTML(markdown)
        let escapedTitle = htmlEscape(title)
        return """
        <!doctype html>
        <html lang="ko">
        <head>
        <meta charset="utf-8">
        <meta name="generator" content="\(ExportFooter.appAttribution)">
        <meta name="author" content="\(ExportFooter.appAttribution)">
        <meta name="creator" content="\(ExportFooter.appAttribution)">
        <title>\(escapedTitle)</title>
        <style>
        /* Page margins are handled by NSPrintOperation/NSPrintInfo; we keep
           body padding minimal so the print system's margins aren't doubled. */
        body {
            font-family: -apple-system, "Helvetica Neue", "Apple SD Gothic Neo", sans-serif;
            font-size: 11pt;
            line-height: 1.55;
            color: #1a1a1a;
            margin: 0;
            padding: 0;
        }
        /* Reasonable page-break hints so headings and code blocks don't get
           awkwardly split when the print system paginates. */
        h1, h2, h3, h4 { page-break-after: avoid; break-after: avoid; }
        pre, table, blockquote {
            page-break-inside: avoid;
            break-inside: avoid;
        }
        li { page-break-inside: avoid; break-inside: avoid; }
        h1 { font-size: 22pt; margin: 0 0 12pt; }
        h2 { font-size: 16pt; margin: 18pt 0 8pt; border-bottom: 1px solid #ddd; padding-bottom: 4pt; }
        h3 { font-size: 13pt; margin: 14pt 0 6pt; }
        h4 { font-size: 11.5pt; margin: 12pt 0 4pt; }
        p  { margin: 6pt 0; }
        ul, ol { margin: 6pt 0; padding-left: 22pt; }
        li { margin: 2pt 0; }
        blockquote {
            border-left: 3px solid #888;
            margin: 8pt 0;
            padding: 2pt 12pt;
            color: #555;
            font-style: italic;
        }
        code {
            font-family: ui-monospace, "SF Mono", Menlo, Consolas, monospace;
            background: #f4f4f4;
            padding: 1pt 4pt;
            border-radius: 3pt;
            font-size: 10pt;
        }
        pre {
            background: #f4f4f4;
            padding: 8pt 10pt;
            border-radius: 4pt;
            font-family: ui-monospace, "SF Mono", Menlo, Consolas, monospace;
            font-size: 9.5pt;
            line-height: 1.4;
            white-space: pre-wrap;
            word-wrap: break-word;
        }
        table { border-collapse: collapse; margin: 8pt 0; width: 100%; }
        th, td { border: 1px solid #ccc; padding: 5pt 8pt; text-align: left; }
        th { background: #f2f2f2; font-weight: 600; }
        hr { border: none; border-top: 1px solid #ccc; margin: 12pt 0; }
        </style>
        </head>
        <body>
        \(body)
        </body>
        </html>
        """
    }

    /// Minimal markdown → HTML converter that handles the subset our drafts
    /// actually use: headings, bullet + numbered lists, blockquotes, fenced
    /// code, horizontal rules, paragraphs, plus inline `**bold**`,
    /// `*italic*`, `` `code` ``, `[text](url)`. Tables (GFM) are also
    /// supported because the competition draft prompt asks for a 심사 기준
    /// 대응표.
    private static func markdownToHTML(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: "\n")
        var out: [String] = []
        var paragraph: [String] = []
        var i = 0

        func flushParagraph() {
            if !paragraph.isEmpty {
                let joined = paragraph.joined(separator: " ")
                out.append("<p>\(inlineMarkdown(joined))</p>")
                paragraph.removeAll()
            }
        }

        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)

            if line.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            // Fenced code
            if line.hasPrefix("```") {
                flushParagraph()
                let lang = String(line.dropFirst(3))
                var code: [String] = []
                i += 1
                while i < lines.count {
                    let cl = lines[i]
                    if cl.trimmingCharacters(in: .whitespaces).hasPrefix("```") { i += 1; break }
                    code.append(cl)
                    i += 1
                }
                let cls = lang.isEmpty ? "" : " class=\"lang-\(htmlEscape(lang))\""
                out.append("<pre><code\(cls)>\(htmlEscape(code.joined(separator: "\n")))</code></pre>")
                continue
            }

            // Heading
            if let (level, text) = headingMatch(line) {
                flushParagraph()
                let tag = "h\(level)"
                out.append("<\(tag)>\(inlineMarkdown(text))</\(tag)>")
                i += 1
                continue
            }

            // Horizontal rule
            if line == "---" || line == "***" || line == "___" {
                flushParagraph()
                out.append("<hr/>")
                i += 1
                continue
            }

            // Blockquote
            if line.hasPrefix("> ") || line == ">" {
                flushParagraph()
                var quote: [String] = []
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if l.hasPrefix("> ") {
                        quote.append(String(l.dropFirst(2)))
                    } else if l == ">" {
                        quote.append("")
                    } else { break }
                    i += 1
                }
                out.append("<blockquote>\(inlineMarkdown(quote.joined(separator: " ")))</blockquote>")
                continue
            }

            // Bullet list
            if let _ = bulletItem(line) {
                flushParagraph()
                var items: [String] = []
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if let item = bulletItem(l) {
                        items.append("<li>\(inlineMarkdown(item))</li>")
                        i += 1
                    } else { break }
                }
                out.append("<ul>\(items.joined())</ul>")
                continue
            }

            // Numbered list
            if let _ = numberedItem(line) {
                flushParagraph()
                var items: [String] = []
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if let item = numberedItem(l) {
                        items.append("<li>\(inlineMarkdown(item))</li>")
                        i += 1
                    } else { break }
                }
                out.append("<ol>\(items.joined())</ol>")
                continue
            }

            // Table (GFM: header row | --- | body…)
            if line.contains("|"), i + 1 < lines.count,
               lines[i + 1].contains("|"), lines[i + 1].contains("-") {
                flushParagraph()
                let header = splitTableRow(line)
                _ = lines[i + 1]  // separator row; we already detected it
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if l.isEmpty || !l.contains("|") { break }
                    rows.append(splitTableRow(l))
                    i += 1
                }
                var html = "<table><thead><tr>"
                for h in header { html += "<th>\(inlineMarkdown(h))</th>" }
                html += "</tr></thead><tbody>"
                for row in rows {
                    html += "<tr>"
                    for cell in row { html += "<td>\(inlineMarkdown(cell))</td>" }
                    html += "</tr>"
                }
                html += "</tbody></table>"
                out.append(html)
                continue
            }

            // Paragraph
            paragraph.append(line)
            i += 1
        }
        flushParagraph()
        return out.joined(separator: "\n")
    }

    private static func headingMatch(_ s: String) -> (Int, String)? {
        guard s.hasPrefix("#") else { return nil }
        var level = 0
        var idx = s.startIndex
        while idx < s.endIndex, s[idx] == "#", level < 6 {
            level += 1
            idx = s.index(after: idx)
        }
        guard level > 0, idx < s.endIndex, s[idx] == " " else { return nil }
        return (level, String(s[s.index(after: idx)...]).trimmingCharacters(in: .whitespaces))
    }

    private static func bulletItem(_ s: String) -> String? {
        for prefix in ["- ", "* ", "+ "] {
            if s.hasPrefix(prefix) { return String(s.dropFirst(prefix.count)) }
        }
        return nil
    }

    private static func numberedItem(_ s: String) -> String? {
        var idx = s.startIndex
        var digits = 0
        while idx < s.endIndex, let _ = s[idx].wholeNumberValue {
            digits += 1
            idx = s.index(after: idx)
        }
        guard digits > 0, idx < s.endIndex, s[idx] == "." else { return nil }
        let afterDot = s.index(after: idx)
        guard afterDot < s.endIndex, s[afterDot] == " " else { return nil }
        return String(s[s.index(after: afterDot)...])
    }

    private static func splitTableRow(_ s: String) -> [String] {
        var trimmed = s
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed
            .split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Lightweight inline conversion: **bold**, *italic*, `code`, [text](url),
    /// plus HTML escaping for everything else. Regex order matters — code
    /// spans run first so backticks don't get re-interpreted as italic.
    private static func inlineMarkdown(_ s: String) -> String {
        var out = htmlEscape(s)
        out = regexReplace(out, pattern: "`([^`]+)`") { "<code>\($0[1])</code>" }
        out = regexReplace(out, pattern: #"\*\*([^*]+)\*\*"#) { "<strong>\($0[1])</strong>" }
        out = regexReplace(out, pattern: #"\*([^*]+)\*"#) { "<em>\($0[1])</em>" }
        out = regexReplace(out, pattern: #"\[([^\]]+)\]\(([^)]+)\)"#) {
            "<a href=\"\($0[2])\">\($0[1])</a>"
        }
        return out
    }

    private static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func regexReplace(_ input: String, pattern: String, transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return input }
        let ns = input as NSString
        var result = ""
        var lastEnd = 0
        let range = NSRange(location: 0, length: ns.length)
        regex.enumerateMatches(in: input, options: [], range: range) { match, _, _ in
            guard let m = match else { return }
            if m.range.location > lastEnd {
                result += ns.substring(with: NSRange(location: lastEnd, length: m.range.location - lastEnd))
            }
            var groups: [String] = []
            for g in 0..<m.numberOfRanges {
                if g == 0 { groups.append(ns.substring(with: m.range)) }
                else {
                    let r = m.range(at: g)
                    groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
                }
            }
            result += transform(groups)
            lastEnd = m.range.location + m.range.length
        }
        if lastEnd < ns.length {
            result += ns.substring(with: NSRange(location: lastEnd, length: ns.length - lastEnd))
        }
        return result
    }
}

private var kDelegateKey: UInt8 = 0

private final class LoadDelegate: NSObject, WKNavigationDelegate {
    private var onFinish: (() -> Void)?
    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Allow one runloop tick for layout to settle before we ask for the
        // PDF — otherwise empty pages can sneak in on first render.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.onFinish?()
            self?.onFinish = nil
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        onFinish?()
        onFinish = nil
    }
}
