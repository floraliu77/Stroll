import SwiftUI

/// Stroll from anywhere only, between places: a small card with a little person walking and "Taking a
/// stroll", so waiting for the next place doesn't feel like nothing is happening (testers found
/// the plain wait awkward). It shows only while the demo walk counts down to the next place:
/// not before Start Exploring, not while a place is open, not while paused, never with real
/// location.
struct DemoStrollCard: View {
    @EnvironmentObject private var session: ExploreSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The session's countdown isn't published every tick, so look again twice a second.
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            if let seconds = waitingSeconds {
                card(seconds: seconds)
                    .transition(.opacity)   // fades in and out; no size change
            }
        }
        .animation(.easeInOut(duration: 0.25), value: waitingSeconds == nil)
    }

    /// Seconds until the next demo place, while the demo is counting down; otherwise nil.
    private var waitingSeconds: Int? {
        guard session.isDemo, session.phase == .exploring, !session.paused,
              let left = session.secondsUntilNext, left > 0 else { return nil }
        return max(1, Int(left.rounded(.up)))
    }

    private func card(seconds: Int) -> some View {
        VStack(spacing: 10) {
            WalkingFigure(moving: !reduceMotion)
                .frame(width: 120, height: 56)
                .accessibilityHidden(true)
            Text("Taking a stroll…")
                .font(.headline)
                .foregroundStyle(Color.strollInk)
            // Two short lines that never wrap: "…next place in 10 s" on one line wrapped onto a
            // second line, then fit on one at 9 s, so the card changed height at the start.
            VStack(spacing: 2) {
                Text("Next place in \(seconds) s")
                    .monospacedDigit()
                Text("Stroll from anywhere")
            }
            .font(.footnote)
            .foregroundStyle(Color.strollMuted)
            .lineLimit(1)
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .frame(width: 260)   // a fixed size, so the card doesn't change width as the countdown ticks
        .background(Color.strollPaper, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        .accessibilityElement(children: .combine)
        .allowsHitTesting(false)   // the map underneath stays usable
    }
}

/// A little person walking in place: legs and arms swing smoothly in turn, the body bobs a
/// touch on each step, and short dashes slide past underneath as if the ground were moving.
/// Drawn, not an icon, so the legs move continuously. Still when Reduce Motion is on.
private struct WalkingFigure: View {
    let moving: Bool

    var body: some View {
        TimelineView(.animation(paused: !moving)) { timeline in
            let t = moving ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, size in
                let ink = GraphicsContext.Shading.color(.strollGreen)
                let stride = 1.4                                   // steps per second, a brisk stroll
                let swing = sin(t * 2 * .pi * stride / 2)          // -1…1, one full stride every two steps
                let bob = moving ? abs(cos(t * 2 * .pi * stride / 2)) * 1.5 : 0
                let cx = size.width / 2
                let ground = size.height - 6
                let hip = CGPoint(x: cx, y: ground - 20 - bob)
                let shoulder = CGPoint(x: cx, y: hip.y - 15)
                let line = StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)

                // A limb from `from`, `length` long, swung `angle` radians from straight down.
                func limb(_ from: CGPoint, _ length: CGFloat, _ angle: Double) -> Path {
                    var p = Path()
                    p.move(to: from)
                    p.addLine(to: CGPoint(x: from.x + length * sin(angle), y: from.y + length * cos(angle)))
                    return p
                }

                // Ground dashes, sliding left.
                let dashGap: CGFloat = 18
                let shift = CGFloat((t * 34).truncatingRemainder(dividingBy: Double(dashGap)))   // keeps pace with the steps
                var x = -shift
                while x < size.width {
                    var dash = Path()
                    dash.move(to: CGPoint(x: x, y: ground + 3))
                    dash.addLine(to: CGPoint(x: x + 8, y: ground + 3))
                    context.stroke(dash, with: .color(.strollGreen.opacity(0.25)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    x += dashGap
                }

                let legAngle = 0.45 * swing, armAngle = 0.4 * swing
                // Far limbs a little lighter, so the two legs read as one in front of the other.
                let far = GraphicsContext.Shading.color(.strollGreen.opacity(0.55))
                context.stroke(limb(hip, 20, -legAngle), with: far, style: line)
                context.stroke(limb(shoulder, 13, armAngle), with: far, style: line)
                // Body and head.
                var body = Path()
                body.move(to: hip)
                body.addLine(to: shoulder)
                context.stroke(body, with: ink, style: line)
                context.fill(Path(ellipseIn: CGRect(x: cx - 4, y: shoulder.y - 10, width: 8, height: 8)), with: ink)
                // Near limbs.
                context.stroke(limb(hip, 20, legAngle), with: ink, style: line)
                context.stroke(limb(shoulder, 13, -armAngle), with: ink, style: line)
            }
        }
    }
}
