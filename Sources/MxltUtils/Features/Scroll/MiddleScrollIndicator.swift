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
            let disk = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            NSColor(white: 0.12, alpha: 0.94).setFill()
            disk.fill()
            NSColor.white.setStroke()
            disk.lineWidth = 1.25
            disk.stroke()

            let arrows = NSBezierPath()
            arrows.lineWidth = 1.5
            arrows.lineCapStyle = .round
            arrows.lineJoinStyle = .round
            for i in 0..<4 {
                let angle = CGFloat(i) * .pi / 2
                let x = cos(angle), y = sin(angle)
                arrows.move(to: NSPoint(x: 14 + 6 * x - 2.5 * y, y: 14 + 6 * y + 2.5 * x))
                arrows.line(to: NSPoint(x: 14 + 8.5 * x, y: 14 + 8.5 * y))
                arrows.line(to: NSPoint(x: 14 + 6 * x + 2.5 * y, y: 14 + 6 * y - 2.5 * x))
            }
            arrows.stroke()
            NSColor(srgbRed: 1, green: 0.57, blue: 0.28, alpha: 1).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 11.5, dy: 11.5)).fill()
        }
    }
}
