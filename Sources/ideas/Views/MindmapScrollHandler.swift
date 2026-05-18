import SwiftUI
import AppKit

/// Bridges macOS scroll-wheel and pinch events into SwiftUI bindings without
/// blocking the canvas's existing drag/tap gestures.
///
/// Implementation note — earlier versions of this view overrode `hitTest` to
/// return `nil` so clicks would pass through to SwiftUI beneath, but AppKit
/// uses `hitTest` to route scroll/magnify too, so the view never received any
/// events. We now use `NSEvent.addLocalMonitorForEvents`, which delivers
/// events to a closure regardless of hit-testing, and we filter by cursor
/// location against our placeholder NSView's window bounds.
///
/// Behavior:
///   - Plain scroll → pan the canvas
///   - ⌘ or ⌥ + scroll → zoom in/out
///   - Pinch (magnification) on a trackpad → zoom
struct MindmapScrollHandler: NSViewRepresentable {
    @Binding var zoom: CGFloat
    @Binding var offset: CGSize
    var minZoom: CGFloat = 0.3
    var maxZoom: CGFloat = 3.0

    func makeCoordinator() -> Coordinator {
        Coordinator(zoom: $zoom, offset: $offset, minZoom: minZoom, maxZoom: maxZoom)
    }

    func makeNSView(context: Context) -> AnchorView {
        let v = AnchorView()
        v.coordinator = context.coordinator
        context.coordinator.installMonitor()
        return v
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        context.coordinator.zoom = $zoom
        context.coordinator.offset = $offset
        context.coordinator.minZoom = minZoom
        context.coordinator.maxZoom = maxZoom
        nsView.coordinator = context.coordinator
    }

    static func dismantleNSView(_ nsView: AnchorView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    final class Coordinator {
        var zoom: Binding<CGFloat>
        var offset: Binding<CGSize>
        var minZoom: CGFloat
        var maxZoom: CGFloat
        weak var view: AnchorView?
        private var monitor: Any?

        init(zoom: Binding<CGFloat>, offset: Binding<CGSize>, minZoom: CGFloat, maxZoom: CGFloat) {
            self.zoom = zoom
            self.offset = offset
            self.minZoom = minZoom
            self.maxZoom = maxZoom
        }

        func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event: event) ? nil : event
            }
        }

        func removeMonitor() {
            if let m = monitor {
                NSEvent.removeMonitor(m)
                monitor = nil
            }
        }

        /// Returns true if the event was consumed.
        private func handle(event: NSEvent) -> Bool {
            guard let view = view, let window = view.window else { return false }
            if event.window !== window { return false }
            let loc = view.convert(event.locationInWindow, from: nil)
            guard view.bounds.contains(loc) else { return false }

            switch event.type {
            case .scrollWheel:
                let dx = event.scrollingDeltaX
                let dy = event.scrollingDeltaY
                let mods = event.modifierFlags
                if mods.contains(.command) || mods.contains(.option) {
                    let factor = 1.0 + (dy / 200.0)
                    let next = max(minZoom, min(maxZoom, zoom.wrappedValue * factor))
                    if next != zoom.wrappedValue { zoom.wrappedValue = next }
                } else {
                    offset.wrappedValue = CGSize(
                        width: offset.wrappedValue.width + dx,
                        height: offset.wrappedValue.height + dy
                    )
                }
                return true
            case .magnify:
                let next = max(minZoom, min(maxZoom, zoom.wrappedValue * (1.0 + event.magnification)))
                if next != zoom.wrappedValue { zoom.wrappedValue = next }
                return true
            default:
                return false
            }
        }
    }

    /// Invisible NSView used purely as a coordinate-space anchor — the local
    /// event monitor reads `view.bounds` and converts the event location to
    /// see if the cursor is over the mindmap canvas.
    final class AnchorView: NSView {
        weak var coordinator: Coordinator?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = false
        }
        required init?(coder: NSCoder) { super.init(coder: coder) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            coordinator?.view = self
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            // Pass clicks/drags through to whatever SwiftUI view is beneath.
            // The scroll/magnify events are picked up via the global monitor
            // regardless of hit-testing.
            nil
        }
    }
}
