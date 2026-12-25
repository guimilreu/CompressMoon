import SwiftUI

/// A moon drawn in the dots of the panel. Its area is how much of the files is left, and its light is how
/// much of the work is done.
struct Moon: View, Animatable {
    var share: Double
    var phase: Double
    /// The middle, from the right and from the top.
    var place: CGPoint
    var radius: Double
    /// At 0 only the empty dots of the panel stay.
    var glow = 1.0

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { AnimatablePair(AnimatablePair(share, phase), AnimatablePair(radius, glow)) }
        set { (share, phase, radius, glow) = (newValue.first.first, newValue.first.second, newValue.second.first, newValue.second.second) }
    }

    static let step = 20.0
    /// Where, how big, on a moon of radius 1.
    private static let craters: [(x: Double, y: Double, size: Double)] = [(-0.3, -0.32, 0.25), (0.36, 0.16, 0.2), (-0.16, 0.4, 0.17), (0.3, -0.52, 0.12), (-0.6, 0.12, 0.12)]

    /// A round moon with the light at the top right and flat, darker craters.
    static func heat(_ x: Double, _ y: Double) -> Double {
        let front = max(0, 1 - x * x - y * y).squareRoot()
        let light = max(0, x * 0.5 - y * 0.5 + front * 0.72)
        let isCrater = craters.contains { hypot(x - $0.x, y - $0.y) < $0.size }
        return min(1, max(0.14, 0.1 + light * 0.96 - (isCrater ? 0.2 : 0)))
    }

    var body: some View {
        Canvas { context, size in
            let step = Self.step, columns = Int((size.width - 30) / step), rows = Int((size.height - 30) / step)
            let left = (size.width - Double(columns - 1) * step) / 2, top = (size.height - Double(rows - 1) * step) / 2
            // The middle sits on a dot, so that the moon is even.
            let middle = CGPoint(x: left + ((size.width - place.x - left) / step).rounded() * step, y: top + ((place.y - top) / step).rounded() * step)
            let now = max(step * 1.3, radius * share.squareRoot())
            for row in 0..<max(0, rows) {
                for column in 0..<max(0, columns) {
                    let x = left + Double(column) * step, y = top + Double(row) * step
                    let away = hypot(x - middle.x, y - middle.y)
                    var dot = 1.3, color = Color.white.opacity(0.2)
                    if away <= now {
                        let nx = (x - middle.x) / now, ny = (y - middle.y) / now
                        let edge = max(0, 1 - ny * ny).squareRoot() * cos(.pi * phase)
                        let lit = min(1, max(0, (nx - edge) * 4 + (phase >= 1 ? 1 : 0)))
                        let heat = Self.heat(nx, ny), amount = 0.1 + lit * (heat - 0.1), rim = min(1, (now - away) / step + 0.6)
                        dot = 1.3 + ((3 + lit * (1 + heat * 4.6)) * rim - 1.3) * glow
                        color = Palette.light(min(0.999, amount)).opacity(max(0.12, glow))
                    } else if away <= radius {
                        // What was here before.
                        (dot, color) = (1.3 + 0.9 * glow, .white.opacity(0.2 + 0.14 * glow))
                    }
                    context.fill(Path(ellipseIn: CGRect(x: x - dot, y: y - dot, width: dot * 2, height: dot * 2)), with: .color(color))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
