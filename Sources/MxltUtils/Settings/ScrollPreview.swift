import MxltCore
import SwiftUI

/// A local primary-button drag drives the same gesture policy as middle scrolling.
/// The preview only moves the pattern in this view. It never starts a monitor.
struct ScrollPreview: View {
    let settings: ScrollSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @GestureState private var drag: DragGesture.Value?
    @State private var gesture = ScrollGesture()
    @State private var offset = CGSize.zero
    @State private var demo = false

    private var speed: Double { hypot(gesture.velocity.x, gesture.velocity.y) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Try scrolling").font(.title3.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).tint(Color.copperFill)
            }
            Text("Drag with the left button to try your settings. The circle shows your \(Int(settings.deadZone)) pt dead zone. Move outside it to scroll, then return to pause.")
                .fixedSize(horizontal: false, vertical: true)
            pad.frame(height: 188)
            HStack {
                Button(demo ? "Stop example" : "Play example") {
                    if demo { stop() } else {
                        demo = true
                        start()
                        gesture.move(to: ScrollPoint(x: 48, y: -32))
                    }
                }
                .accessibilityHint("Simulates a diagonal drag.")
                Spacer()
                if speed > 0 {
                    Image(systemName: "arrow.right")
                        .rotationEffect(.radians(atan2(gesture.velocity.y, gesture.velocity.x)))
                        .foregroundStyle(Color.copperText).accessibilityHidden(true)
                }
                Text("\(Int(speed.rounded())) pt/s").monospacedDigit().foregroundStyle(Color.detail)
                    .accessibilityLabel("Target speed, \(Int(speed.rounded())) points per second")
            }
        }
        .frame(width: 340).padding(18).tint(Color.copperText)
        .onExitCommand { dismiss() }
        .onChange(of: drag) { _, value in
            guard let value else { stop(); return }
            if demo || !gesture.isActive { stop(); start() }
            gesture.move(to: ScrollPoint(x: value.translation.width, y: value.translation.height))
        }
        .task(id: demo) {
            guard demo else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            stop()
        }
        .task(id: !reduceMotion && speed > 0) {
            guard !reduceMotion, speed > 0 else { return }
            var last = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                let now = ProcessInfo.processInfo.systemUptime
                let delta = gesture.scrollDelta(elapsed: now - last)
                last = now
                offset.width -= CGFloat(delta.x)
                offset.height -= CGFloat(delta.y)
            }
        }
    }

    private var pad: some View {
        Canvas { context, size in
            let center = drag?.startLocation ?? CGPoint(x: size.width / 2, y: size.height / 2)
            let spacing = 24.0
            var dots = Path()
            for x in stride(from: offset.width.truncatingRemainder(dividingBy: spacing), through: size.width, by: spacing) {
                for y in stride(from: offset.height.truncatingRemainder(dividingBy: spacing), through: size.height, by: spacing) {
                    dots.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                }
            }
            context.fill(dots, with: .color(.detail.opacity(0.48)))
            let radius = settings.deadZone
            let circle = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                width: radius * 2, height: radius * 2))
            context.fill(circle, with: .color(.copper.opacity(0.16)))
            context.stroke(circle, with: .color(.copperText), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            if let tip = drag?.location ?? (demo ? CGPoint(x: center.x + 48, y: center.y - 32) : nil) {
                var line = Path()
                line.move(to: center)
                line.addLine(to: tip)
                context.stroke(line, with: .color(.copper), lineWidth: 2)
                context.fill(Path(ellipseIn: CGRect(x: tip.x - 5, y: tip.y - 5, width: 10, height: 10)),
                             with: .color(.copperText))
            }
            context.fill(Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)),
                         with: .color(.copperText))
        }
        .background(Color.paper)
        .clipShape(.rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.fineLine))
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).updating($drag) { value, state, _ in state = value })
        .accessibilityHidden(true)
    }

    private func start() {
        gesture.begin(at: ScrollPoint(x: 0, y: 0), timestamp: 0, settings: settings)
    }

    private func stop() {
        demo = false
        gesture.reset()
        offset = .zero
    }
}
