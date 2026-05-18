import SwiftUI
import AppKit

/// Read-only NSTextView wrapped in an NSScrollView. Used in place of
/// `Text(largeString).textSelection(.enabled)` which becomes very slow once the
/// string passes ~10 KB — SwiftUI's `Text` lays out the entire string at once,
/// while NSTextView's TextKit virtualizes glyph layout per visible line.
///
/// When `autoScrollToBottom` is true, the view detects append-only updates and
/// splices just the new suffix into the existing text storage instead of
/// reassigning `string` (which forces a full relayout of all 200 KB).
///
/// **Performance note**: comparing two 200-KB Swift Strings with `==` or
/// `hasPrefix` walks them grapheme-by-grapheme, which is O(N) and stops the
/// world per pane per flush. With ≥4 expanded log panes streaming at 8 Hz this
/// alone burns the main thread. We compare a 32-byte UTF-8 sample plus a
/// stored byte count instead — both O(1) / O(32).
struct ScrollableTextView: NSViewRepresentable {
    let text: String
    var font: NSFont = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    var autoScrollToBottom: Bool = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let tv = NSTextView(frame: .zero)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = false
        tv.drawsBackground = false
        tv.font = font
        tv.textContainerInset = NSSize(width: 4, height: 6)
        tv.autoresizingMask = [.width]
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        tv.string = text

        context.coordinator.lastAppliedByteCount = text.utf8.count
        context.coordinator.lastAppliedSample = Self.sampleBytes(text)
        context.coordinator.scrollView = scroll

        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.font != font { tv.font = font }

        let coord = context.coordinator
        let newSample = Self.sampleBytes(text)
        let newByteCount = text.utf8.count
        let samePrefix = newSample == coord.lastAppliedSample

        if samePrefix && newByteCount == coord.lastAppliedByteCount {
            return
        }

        if autoScrollToBottom && samePrefix && newByteCount > coord.lastAppliedByteCount {
            // Append-only fast path. We trust the source (CLIOrchestrator's
            // flushChunks) to either append or replace wholesale — the 32-byte
            // sample check at the head distinguishes those cases.
            let suffixSlice = text.utf8.dropFirst(coord.lastAppliedByteCount)
            let suffix = String(decoding: Array(suffixSlice), as: UTF8.self)
            let storage = tv.textStorage
            let length = (tv.string as NSString).length
            storage?.beginEditing()
            storage?.replaceCharacters(in: NSRange(location: length, length: 0), with: suffix)
            if let f = tv.font {
                storage?.addAttribute(.font, value: f, range: NSRange(location: length, length: (suffix as NSString).length))
            }
            storage?.endEditing()
            tv.scrollToEndOfDocument(nil)
        } else {
            tv.string = text
            if autoScrollToBottom {
                tv.scrollToEndOfDocument(nil)
            }
        }

        coord.lastAppliedSample = newSample
        coord.lastAppliedByteCount = newByteCount
    }

    /// O(32) sample of the head — used to detect "wholesale text change" vs
    /// "append-only" without walking the whole 200-KB string.
    private static func sampleBytes(_ text: String) -> [UInt8] {
        Array(text.utf8.prefix(32))
    }

    final class Coordinator {
        var lastAppliedByteCount: Int = 0
        var lastAppliedSample: [UInt8] = []
        weak var scrollView: NSScrollView?
    }
}
