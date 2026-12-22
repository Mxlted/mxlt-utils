import SwiftUI

/// Flat drawings of what each feature works with: fine outlines over one solid copper shape.
struct FeatureArtwork: View {
    let section: SettingsSection

    var body: some View {
        Drawing { pen in
            if section == .quit { windows(pen) } else { mouse(pen) }
        }
    }

    private func windows(_ pen: Pen) {
        pen.block(pen.box(32, 4, 56, 42, radius: 9))
        pen.outline(pen.box(11, 16, 60, 44, radius: 9))
        pen.line([(11, 31), (71, 31)])
        pen.block(Path(ellipseIn: CGRect(x: 17.25, y: 19.75, width: 7.5, height: 7.5)))
        // The pointer from the app icon.
        let pointer = pen.shape([(25, 27), (44, 34.2), (35.6, 37.6), (32.2, 46)])
        pen.context.fill(pointer, with: .color(.ink))
        pen.context.stroke(pointer, with: .color(.ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
    }

    private func mouse(_ pen: Pen) {
        pen.block(pen.box(40, 8, 36, 52, radius: 18))
        pen.outline(pen.box(30, 4, 36, 56, radius: 18))
        pen.block(pen.box(44, 13, 8, 19, radius: 4))
        for x: CGFloat in [15, 87] {
            pen.line([(x - 4.5, 27.5), (x, 23), (x + 4.5, 27.5)])
            pen.line([(x - 4.5, 36.5), (x, 41), (x + 4.5, 36.5)])
        }
    }
}

struct InstallerArtwork: View {
    var body: some View {
        Drawing { pen in
            pen.block(pen.box(24, 43, 62, 19, radius: 7))
            pen.outline(pen.box(16, 36, 62, 20, radius: 7))
            pen.line([(61, 46), (68, 46)])
            pen.outline(pen.shape([(47, 7), (60.5, 24), (33.5, 24)]), fill: .copper)
        }
    }
}

/// Fits a 96 by 64 drawing to the space it's given.
private struct Drawing: View {
    let draw: (Pen) -> Void

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 96, size.height / 64)
            context.translateBy(x: (size.width - 96 * scale) / 2, y: (size.height - 64 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            draw(Pen(context: context))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct Pen {
    let context: GraphicsContext
    private let stroke = StrokeStyle(lineWidth: 2.25, lineCap: .round, lineJoin: .round)

    init(context: GraphicsContext) { self.context = context }

    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius, style: .circular)
    }

    func shape(_ points: [(CGFloat, CGFloat)]) -> Path {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        return path
    }

    func block(_ path: Path) { context.fill(path, with: .color(.copper)) }

    func outline(_ path: Path, fill: Color = .surface) {
        context.fill(path, with: .color(fill))
        context.stroke(path, with: .color(.ink), style: stroke)
    }

    func line(_ points: [(CGFloat, CGFloat)]) {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        context.stroke(path, with: .color(.ink), style: stroke)
    }
}
