import MoonCore
import QuickLookThumbnailing
import SwiftUI

struct FileRow: View {
    let shelf: Shelf
    let item: Shelf.Item
    @State private var picture: NSImage?

    private var isPicked: Bool { shelf.stage == .compare(item.id) }
    private var canCompare: Bool { item.done != nil && item.kind != .sound }

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let picture { Image(nsImage: picture).resizable().scaledToFill() } else {
                    Image(systemName: item.kind == .picture ? "photo.fill" : item.kind == .movie ? "film.fill" : "waveform").font(.system(size: 15, weight: .heavy)).foregroundStyle(Palette.soft)
                }
            }
            .frame(width: 44, height: 44)
            .background(Palette.mistHover)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.url.lastPathComponent).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(note).font(.system(size: 12, weight: .medium)).foregroundStyle(noteColor).lineLimit(1).help(note)
            }
            Spacer(minLength: 12)
            switch item.state {
            case .done(let done):
                // A file that was only converted can grow.
                let change = Int((Double(done.bytes) / Double(item.bytes) * 100 - 100).rounded(.up))
                Text(change == 0 ? "Same size" : "\(change < 0 ? "−" : "+")\(abs(change))%").font(.wide(17, .black)).foregroundStyle(isPicked ? Palette.onInkMark : Palette.mark)
                HStack(spacing: 6) {
                    // Sound has nothing to see, but its place stays so that the numbers line up.
                    tool("rectangle.lefthalf.inset.filled", "Before and after") { shelf.stage = isPicked ? .moon : .compare(item.id) }.opacity(canCompare ? 1 : 0).disabled(!canCompare).accessibilityHidden(!canCompare)
                    tool("doc.on.doc", "Copy the new file") { shelf.copy(item) }
                    tool("folder", "Show in Finder") { shelf.reveal(item) }
                }
            case .working(let part): Text("\(Int(part * 100))%").font(.wide(15)).monospacedDigit().contentTransition(.numericText())
            case .failed: tool("arrow.clockwise", "Try again") { shelf.redo(item.id, as: item.look) }
            default: EmptyView()
            }
            tool("xmark", item.isOpen ? "Stop" : "Remove from the list") { shelf.remove(item.id) }
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .frame(height: 68)
        .foregroundStyle(isPicked ? Palette.onInk : Palette.ink)
        .background {
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    isPicked ? Palette.ink : Palette.mist
                    if case .working(let part) = item.state { Palette.mistHover.frame(width: space.size.width * part).animation(.smooth, value: part) }
                }
            }
        }
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
        .contentShape(.rect)
        .onTapGesture { if canCompare { withAnimation(.liquid) { shelf.stage = isPicked ? .moon : .compare(item.id) } } }
        .task {
            let request = QLThumbnailGenerator.Request(fileAt: item.original, size: CGSize(width: 44, height: 44), scale: 2, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
        .accessibilityElement(children: .contain)
    }

    private var note: String {
        switch item.state {
        case .waiting: "\(size(item.bytes)), waiting"
        case .working: "\(size(item.bytes)), \(item.look.title.lowercased())"
        case .done(let done): "\(size(item.bytes)) to \(size(done.bytes)), \(done.file.pathExtension.uppercased())"
        case .small: "\(size(item.bytes)), already as small as it gets"
        case .failed(let why): why
        }
    }
    private var noteColor: Color {
        if case .failed = item.state { return Palette.bad }
        return isPicked ? Palette.onInk.opacity(0.65) : Palette.soft
    }

    private func tool(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.liquid, action) } label: { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }.buttonStyle(Pill(tone: .back, isRound: true)).foregroundStyle(Palette.ink).help(name).accessibilityLabel(name)
    }
}
