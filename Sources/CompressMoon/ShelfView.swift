import MoonCore
import SwiftUI

struct ShelfView: View {
    @Bindable var shelf: Shelf
    @State private var isOver = false

    var body: some View {
        VStack(spacing: 0) {
            Bar(shelf: shelf).frame(height: 56)
            if shelf.items.isEmpty && shelf.stage != .settings {
                Welcome(shelf: shelf).transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                Panel(shelf: shelf, isOver: isOver)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(height: shelf.items.isEmpty || isComparing ? nil : shelf.stage == .settings ? 424 : 340)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
            if !shelf.items.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 8) { ForEach(shelf.items) { FileRow(shelf: shelf, item: $0) } }
                        .padding([.horizontal, .bottom], 14)
                }
                .frame(maxHeight: isComparing ? 168 : .infinity)
            }
        }
        .overlay(alignment: .bottom) {
            if let problem = shelf.problem {
                Button { withAnimation(.liquid) { shelf.problem = nil } } label: { Label(problem, systemImage: "xmark").truncationMode(.middle) }
                    .buttonStyle(Pill(tone: .bad))
                    .padding(40)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Palette.back)
        .foregroundStyle(Palette.ink)
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 640)
        .animation(.liquid, value: shelf.problem)
        .dropDestination(for: URL.self) { urls, _ in
            withAnimation(.liquid) { shelf.add(urls) }
            return true
        } isTargeted: { over in withAnimation(.liquid) { isOver = over } }
    }

    private var isComparing: Bool { if case .compare = shelf.stage { true } else { false } }
}

/// How close to the original in the middle, the rest on the right.
private struct Bar: View {
    @Bindable var shelf: Shelf
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 118, height: 1)
            // The moons of the first screen already ask this.
            ZStack {
                Color.clear
                if !shelf.items.isEmpty { Choice(all: Look.allCases, picked: $shelf.options.look, title: \.title, note: \.note) }
            }
            HStack(spacing: 6) {
                tool("slider.horizontal.3", "Settings") { shelf.stage = shelf.stage == .settings ? .moon : .settings }
                tool(scheme == .dark ? "sun.max.fill" : "moon.fill", "Switch light and dark") { NSApplication.shared.appearance = NSAppearance(named: scheme == .dark ? .aqua : .darkAqua) }
            }
            .frame(width: 118, alignment: .trailing)
        }
        .padding(.horizontal, 12)
    }

    private func tool(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.liquid, action) } label: { Image(systemName: symbol) }.buttonStyle(Pill(isRound: true)).help(name).accessibilityLabel(name)
    }
}

/// One of a few, in a capsule. On the dark panel the chosen one is white.
struct Choice<Value: Hashable>: View {
    let all: [Value]
    @Binding var picked: Value
    let title: (Value) -> String
    var note: (Value) -> String = { _ in "" }
    var isOnPanel = false
    @Namespace private var mark

    var body: some View {
        HStack(spacing: 0) {
            ForEach(all, id: \.self) { value in
                let isOn = value == picked
                Button { withAnimation(.liquid) { picked = value } } label: {
                    Text(title(value))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 17)
                        .frame(height: 36)
                        .foregroundStyle(isOnPanel ? (isOn ? Palette.onHot : .white) : (isOn ? Palette.onInk : Palette.ink))
                        .background { if isOn { Capsule().fill(isOnPanel ? .white : Palette.ink).matchedGeometryEffect(id: "mark", in: mark) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(note(value))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .background(isOnPanel ? .white.opacity(0.11) : Palette.mist, in: .capsule)
    }
}

/// The dark shape: the moon, the settings, or a file before and after.
private struct Panel: View {
    @Bindable var shelf: Shelf
    let isOver: Bool

    var body: some View {
        GeometryReader { space in
            let radius = 130.0
            ZStack(alignment: .bottomLeading) {
                Moon(share: shelf.share, phase: shelf.progress, place: CGPoint(x: radius + 60, y: space.size.height / 2), radius: isOver ? radius * 1.12 : radius, glow: shelf.stage == .moon ? 1 : 0)
                    .animation(.smooth(duration: 0.7), value: shelf.share)
                    .animation(.smooth(duration: 0.5), value: shelf.progress)
                switch shelf.stage {
                case .moon: Headline(shelf: shelf, isOver: isOver)
                case .settings: SettingsPanel(shelf: shelf).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .compare(let id): if let item = shelf.items.first(where: { $0.id == id }), let done = item.done { CompareView(shelf: shelf, item: item, done: done).id(done.file) }
                }
            }
        }
        .foregroundStyle(.white)
        .background(Palette.panel)
        .clipShape(.rect(cornerRadius: 44, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 44, style: .continuous).strokeBorder(Palette.hot, lineWidth: isOver ? 4 : 0) }
        .overlay(alignment: .topTrailing) {
            if shelf.stage != .moon {
                Button { withAnimation(.liquid) { shelf.stage = .moon } } label: { Image(systemName: "xmark") }
                    .buttonStyle(Pill(tone: shelf.stage == .settings ? .ghost : .dark, isRound: true))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close")
                    .padding(22)
            }
        }
    }
}

private struct Headline: View {
    let shelf: Shelf
    let isOver: Bool

    var body: some View {
        let words = words
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: -6) { ForEach(words.title, id: \.self) { Text($0) } }
                .font(.wide(42, .black)).tracking(-1.5).fixedSize().accessibilityElement(children: .combine)
            Text(words.note).font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 440, alignment: .leading)
            HStack(spacing: 8) {
                Button("Add files") { shelf.choose() }.buttonStyle(Pill(tone: .hot))
                if !shelf.isWorking { Button("Clear") { withAnimation(.liquid) { shelf.clear() } }.buttonStyle(Pill(tone: .ghost)) }
            }
        }
        .padding(40)
    }

    private var words: (title: [String], note: String) {
        if isOver { return (["Let go to", "compress"], "Folders work too.") }
        let saved = shelf.before - shelf.after, open = shelf.items.count(where: \.isOpen), done = shelf.items.count { $0.done != nil }, small = shelf.items.count { $0.state == .small }
        if open > 0 {
            return (["Making \(open == 1 ? "1 file" : "\(open) files")", "smaller"], saved > 0 ? "\(size(saved)) saved so far." : "Measuring how much can go before you would notice.")
        }
        let rest = small == 0 ? "" : small == 1 ? " 1 was already small." : " \(small) were already small."
        if done > 0, saved <= 0 { return ([done == 1 ? "1 file" : "\(done) files", "converted"], "They look the same, in the format you picked.\(rest)") }
        if done > 0 { return ([size(saved), "smaller"], "\(done == 1 ? "1 file" : "\(done) files") went from \(size(shelf.before)) to \(size(shelf.after)).\(rest)") }
        if small > 0 { return (["Already", "small"], "Nothing smaller would look the same, so your files stay as they are.") }
        return (["That didn't", "work"], "The reason is next to each file.")
    }
}

func size(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .file).locale(Locale(identifier: "en_US"))) }

private struct SettingsPanel: View {
    @Bindable var shelf: Shelf

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settings").font(.wide(26, .black)).tracking(-0.5).padding(.bottom, 6)
            line("Opens on") { Choice(all: Reach.allCases, picked: $shelf.options.reach, title: { ["Everything", "Apple devices", "Newest devices"][Reach.allCases.firstIndex(of: $0)!] }, isOnPanel: true) }
            line("Pictures to") { Choice(all: [nil] + PictureFormat.allCases, picked: $shelf.options.picture, title: { $0?.rawValue.uppercased() ?? "Automatic" }, isOnPanel: true) }
            line("Videos to") { Choice(all: [nil] + MovieFormat.allCases, picked: $shelf.options.movie, title: { $0.map { $0 == .h264 ? "H.264" : $0.rawValue.uppercased() } ?? "Automatic" }, isOnPanel: true) }
            line("Video speed") { Choice(all: [false, true], picked: $shelf.options.isFast, title: { $0 ? "Fast" : "Smaller" }, isOnPanel: true) }
            line("Fit in") { Choice(all: [nil, 10, 25, 100], picked: Binding { shelf.options.limit.map { $0 / 1_000_000 } } set: { shelf.options.limit = $0.map { $0 * 1_000_000 } }, title: { $0.map { "\($0) MB" } ?? "Any size" }, isOnPanel: true) }
            line("Original") { Choice(all: [false, true], picked: $shelf.isReplacing, title: { $0 ? "Move to Trash" : "Keep" }, isOnPanel: true) }
            Text(note).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.65)).frame(width: 520, height: 34, alignment: .topLeading).padding(.top, 4)
        }
    }

    private var note: String {
        if let limit = shelf.options.limit { return "Each file stays under \(limit / 1_000_000) MB, for a chat or an email. A long video gets a smaller picture to fit." }
        if shelf.options.picture != nil || shelf.options.movie != nil { return "Files always come out in the format you pick, even when they don't get smaller. A video that only needs a new container is copied, with nothing lost." }
        return switch shelf.options.reach {
        case .everywhere: "JPEG, PNG and H.264 open on any device, site or app."
        case .apple: "HEIC, AVIF and HEVC are smaller, and open on Macs, iPhones and iPads of the last years."
        case .modern: "AVIF and AV1 are the smallest. Older devices and some apps don't open them."
        }
    }

    private func line(_ name: String, @ViewBuilder _ choice: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.65)).frame(width: 110, alignment: .leading)
            choice()
        }
    }
}
