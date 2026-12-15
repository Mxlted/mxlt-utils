import AppKit
import MxltCore
import QuartzCore

/// CADisplayLink retains its receiver; the callback captures the service weakly.
@MainActor
final class ScrollDisplayReceiver: NSObject {
    private let callback: (CADisplayLink) -> Void

    init(callback: @escaping (CADisplayLink) -> Void) { self.callback = callback }

    @objc func frame(_ link: CADisplayLink) { callback(link) }
}

@MainActor
final class MiddleScrollIndicator {
    private let panel: NSPanel
    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 28, height: 28),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        panel.setAccessibilityElement(false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = IndicatorView(frame: panel.contentRect(forFrameRect: panel.frame))
    }
    func show(at point: ScrollPoint) {
        guard let main = NSScreen.screens.first else { return }
        panel.setFrameOrigin(NSPoint(x: point.x - 14, y: main.frame.maxY - point.y - 14))
        panel.orderFrontRegardless()
    }
    var evidence: IndicatorEvidence? {
        guard panel.isVisible, let main = NSScreen.screens.first,
              let id = CGWindowID(exactly: panel.windowNumber), id > 0 else { return nil }
        let frame = panel.frame
        return IndicatorEvidence(id: id, bounds: CGRect(x: frame.minX, y: main.frame.maxY - frame.maxY,
                                                        width: frame.width, height: frame.height))
    }
    func hide() { panel.orderOut(nil) }

    private final class IndicatorView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor.windowBackgroundColor.withAlphaComponent(0.88).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
            NSColor.labelColor.withAlphaComponent(0.7).setStroke()
            let cross = NSBezierPath()
            cross.lineWidth = 1.5
            cross.move(to: NSPoint(x: 14, y: 7)); cross.line(to: NSPoint(x: 14, y: 21))
            cross.move(to: NSPoint(x: 7, y: 14)); cross.line(to: NSPoint(x: 21, y: 14))
            cross.stroke()
        }
    }
}
