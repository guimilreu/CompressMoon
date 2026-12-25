import MoonCore
import SwiftUI

/// The original on the left, the new file on the right, and a line to drag. It opens where they differ the most.
struct CompareView: View {
    let shelf: Shelf
    let item: Shelf.Item
    let done: Shelf.Done
    @State private var sides: Sides?
    @State private var hasFailed = false
    @State private var split = 0.5
    @State private var isClose = true

    var body: some View {
        GeometryReader { space in
            ZStack {
                if let sides {
                    let frame = frame(of: sides, in: space.size)
                    picture(sides.before, frame)
                    picture(sides.after, frame).mask(alignment: .trailing) { Rectangle().frame(width: space.size.width * (1 - split)) }
                    line.position(x: space.size.width * split, y: space.size.height / 2)
                } else if hasFailed { Text("This file can't be shown here. Open it from the Finder.").font(.system(size: 15, weight: .medium)) } else { ProgressView().controlSize(.large).tint(.white) }
            }
            .frame(width: space.size.width, height: space.size.height)
            .background(Color(white: 0.05))
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { split = min(1, max(0, $0.location.x / space.size.width)) })
        }
        .overlay(alignment: .topLeading) { tag("Before", size(item.bytes)).opacity(split > 0.16 ? 1 : 0) }
        .overlay(alignment: .top) { tag("After", size(done.bytes)).opacity(split < 0.8 ? 1 : 0).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 48) }
        .overlay(alignment: .bottom) {
            HStack(spacing: 8) {
                Choice(all: Look.allCases, picked: Binding { item.look } set: { if $0 != item.look { shelf.redo(item.id, as: $0) } }, title: \.title, note: \.note, isOnPanel: true).background(Palette.onHot, in: .capsule)
                if sides != nil { Button(isClose ? "See it whole" : "See it close") { withAnimation(.liquid) { isClose.toggle() } }.buttonStyle(Pill(tone: .hot)) }
            }
            .padding(22)
        }
        .task {
            sides = await Sides(item.original, done.file, item.kind, done.spot)
            hasFailed = sides == nil
        }
    }

    private var line: some View {
        ZStack {
            Rectangle().fill(.white).frame(width: 3)
            Image(systemName: "chevron.left.chevron.right").font(.system(size: 13, weight: .heavy)).foregroundStyle(Palette.onHot).frame(width: 44, height: 44).background(Palette.hot, in: .circle)
        }
        .accessibilityHidden(true)
    }

    private func tag(_ name: String, _ bytes: String) -> some View {
        HStack(spacing: 6) { Text(name).font(.wide(13)); Text(bytes).font(.system(size: 13, weight: .medium)).opacity(0.65) }
            .padding(.horizontal, 15).frame(height: 36).background(Palette.onHot, in: .capsule).padding(22)
    }

    private func picture(_ image: CGImage, _ frame: CGRect) -> some View {
        Image(decorative: image, scale: 1).resizable().interpolation(frame.width > Double(image.width) * 1.5 ? .none : .high).frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
    }

    private func frame(of sides: Sides, in space: CGSize) -> CGRect {
        let width = Double(sides.before.width), height = Double(sides.before.height)
        let whole = min(space.width / width, space.height / height)
        guard isClose else { return CGRect(x: (space.width - width * whole) / 2, y: (space.height - height * whole) / 2, width: width * whole, height: height * whole) }
        // Each pixel of the picture takes a whole point, and the edges never come inside of the panel.
        let scale = max(1, space.width / width, space.height / height)
        func start(_ middle: Double, _ length: Double, _ room: Double) -> Double { min(0, max(room - length * scale, room / 2 - middle * scale)) }
        return CGRect(x: start(sides.spot.x, width, space.width), y: start(sides.spot.y, height, space.height), width: width * scale, height: height * scale)
    }
}
