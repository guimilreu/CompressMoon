import SwiftUI

/// Three moons, one for each look: the smaller the moon, the smaller the files. A file dropped on one is compressed that way.
struct Welcome: View {
    let shelf: Shelf
    /// The moon under the pointer or under the files.
    @State private var near: Look?
    @State private var isDropping = false

    var body: some View {
        GeometryReader { space in
            let unit = min(space.size.width / 1120, space.size.height / 744)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(isDropping ? "Let go" : "Pick a moon, drop your files")
                    .font(.wide(38 * unit, .black)).tracking(-1.2)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: 44 * unit) {
                    ForEach(Look.allCases, id: \.self) { look in
                        let isLit = look == near ?? shelf.options.look
                        VStack(spacing: 20 * unit) {
                            Button { shelf.choose(as: look) } label: {
                                Disc(light: isLit ? 1 : 0.2)
                                    .frame(width: look.width * unit, height: look.width * unit)
                                    // It squeezes when files come over it.
                                    .scaleEffect(isDropping && near == look ? 0.88 : 1)
                                    .contentShape(.circle)
                            }
                            .buttonStyle(.plain)
                            .onHover { over in if !isDropping { near = over ? look : near == look ? nil : near } }
                            .dropDestination(for: URL.self) { urls, _ in
                                withAnimation(.liquid) { shelf.add(urls, as: look) }
                                return true
                            } isTargeted: { over in
                                if over { (near, isDropping) = (look, true) } else if near == look { (near, isDropping) = (nil, false) }
                            }
                            .accessibilityLabel("\(look.title). \(look.note) Choose files")
                            VStack(spacing: 5) {
                                Text(look.title).font(.wide(17, .black)).foregroundStyle(isLit ? Palette.ink : Palette.soft)
                                Text(look.note).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.soft).multilineTextAlignment(.center).frame(width: max(170, look.width * unit * 0.62), height: 34, alignment: .top)
                            }
                            .accessibilityHidden(true)
                        }
                    }
                }
                // The names hang under the moons, on one line.
                .fixedSize()
                Spacer(minLength: 0)
                Text("Videos, pictures, sound and folders. The originals \(shelf.isReplacing ? "go to the Trash" : "stay where they are").").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.soft).padding(.bottom, 26)
            }
            .frame(width: space.size.width, height: space.size.height)
        }
        .animation(.liquid, value: near)
        .animation(.liquid, value: isDropping)
    }
}

private extension Look {
    var width: Double {
        switch self {
        case .identical: 420
        case .same: 300
        case .light: 180
        }
    }
}

/// A dark disc with a moon of dots, from new to full.
private struct Disc: View, Animatable {
    var light: Double
    var animatableData: Double { get { light } set { light = newValue } }

    var body: some View {
        Canvas { context, size in
            context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(Palette.panel))
            let step = Moon.step * 0.9, radius = size.width / 2 - 20, count = Int(radius / step)
            for row in -count...count {
                for column in -count...count {
                    let x = Double(column) * step, y = Double(row) * step, away = hypot(x, y)
                    guard away <= radius else { continue }
                    let nx = x / radius, ny = y / radius, amount = light.clamped(to: 0...1)
                    // The light sweeps in from the right.
                    let lit = min(1, max(0, (nx - (1 - 2.3 * amount)) * 4)), heat = Moon.heat(nx, ny)
                    let dot = 2 + lit * (heat * 5.4 + 0.6)
                    let color = lit > 0 ? Palette.light(min(0.999, 0.1 + lit * (heat - 0.1))) : .white.opacity(0.3)
                    context.fill(Path(ellipseIn: CGRect(x: size.width / 2 + x - dot, y: size.height / 2 + y - dot, width: dot * 2, height: dot * 2)), with: .color(color))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(range.upperBound, max(range.lowerBound, self)) }
}
