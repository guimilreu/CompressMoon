import AppKit
import MoonCore

typealias Look = MoonCore.Look
typealias Reach = MoonCore.Reach

extension Look {
    var title: String {
        switch self {
        case .identical: "Identical"
        case .same: "Looks the same"
        case .light: "Smallest"
        }
    }
    var note: String {
        switch self {
        case .identical: "You can't tell them apart, even when flipping between the two."
        case .same: "No difference side by side."
        case .light: "Small differences if you look for them."
        }
    }
}

/// The files, what happens to each one, and the choices for the next ones.
@Observable final class Shelf {
    enum State: Equatable {
        case waiting, working(Double), done(Done), small, failed(String)
    }

    struct Done: Equatable {
        let file: URL
        let bytes: Int
        let score: Double?
        let spot: Compressor.Spot?
    }

    struct Item: Identifiable {
        let id = UUID()
        /// Where the file was when it came in.
        let url: URL
        let kind: Compressor.Kind
        let bytes: Int
        /// Where the original is now, which changes when it goes to the Trash.
        var original: URL
        var look: Look
        var state = State.waiting
        /// The result of another look, kept until the new one is ready.
        var previous: (done: Done, look: Look)?

        var done: Done? { if case .done(let done) = state { done } else { nil } }
        var isOpen: Bool { switch state { case .waiting, .working: true; default: false } }
    }

    /// What the dark panel shows.
    enum Stage: Equatable { case moon, settings, compare(UUID) }

    private(set) var items: [Item] = []
    var stage = Stage.moon
    var problem: String?
    var options: Compressor.Options { didSet { save() } }
    /// The original goes to the Trash and the new file takes its place.
    var isReplacing: Bool { didSet { save() } }
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let settings: UserDefaults

    init(settings: UserDefaults = .standard) {
        self.settings = settings
        options = Compressor.Options(
            look: settings.string(forKey: "look").flatMap(Look.init) ?? .same,
            reach: settings.string(forKey: "reach").flatMap(Reach.init) ?? .everywhere,
            isFast: settings.bool(forKey: "isFast"),
            limit: settings.object(forKey: "limit") as? Int,
            picture: settings.string(forKey: "picture").flatMap(PictureFormat.init),
            movie: settings.string(forKey: "movie").flatMap(MovieFormat.init)
        )
        isReplacing = settings.bool(forKey: "isReplacing")
    }

    private func save() {
        settings.set(options.look.rawValue, forKey: "look")
        settings.set(options.reach.rawValue, forKey: "reach")
        settings.set(options.isFast, forKey: "isFast")
        settings.set(options.limit, forKey: "limit")
        settings.set(options.picture?.rawValue, forKey: "picture")
        settings.set(options.movie?.rawValue, forKey: "movie")
        settings.set(isReplacing, forKey: "isReplacing")
    }

    // MARK: Totals

    var isWorking: Bool { items.contains(where: \.isOpen) }
    private var finished: [Item] { items.filter { $0.done != nil } }
    var before: Int { finished.reduce(0) { $0 + $1.bytes } }
    var after: Int { finished.reduce(0) { $0 + ($1.done?.bytes ?? 0) } }
    /// How much of the files is left, from 0 to 1.
    var share: Double {
        let all = items.reduce(0) { $0 + $1.bytes }
        return all == 0 ? 1 : min(1, Double(all - before + after) / Double(all))
    }
    /// How much of the work is done, from 0 to 1.
    var progress: Double {
        guard !items.isEmpty else { return 1 }
        return items.reduce(0.0) { sum, item in
            switch item.state {
            case .waiting: sum
            case .working(let part): sum + part
            default: sum + 1
            }
        } / Double(items.count)
    }

    // MARK: Files in

    func choose(as look: Look? = nil) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "Compress"
        if panel.runModal() == .OK { add(panel.urls, as: look) }
    }

    func paste() {
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty { add(urls) } else { problem = "Copy some files first, then paste them here" }
    }

    func add(_ urls: [URL], as look: Look? = nil) {
        if let look { options.look = look }
        let files = urls.flatMap(Self.files), known = Set(items.filter(\.isOpen).map(\.url))
        var added = 0
        for url in files where !known.contains(url) {
            guard let kind = Compressor.kind(of: url), let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 else { continue }
            var item = Item(url: url, kind: kind, bytes: bytes, original: url, look: options.look)
            // Compressing what came from here would lose a bit more each time.
            let isConverting = kind == .picture ? options.picture != nil : kind == .movie && options.movie != nil
            if Self.isMarked(url), !isConverting { item.state = .small }
            items.append(item)
            added += 1
        }
        problem = added == 0 && files.allSatisfy({ !known.contains($0) }) ? "There are no pictures, videos or sound to compress there" : nil
        if added > 0 { stage = .moon }
        start()
    }

    /// The file, or everything inside of the folder.
    private static func files(_ url: URL) -> [URL] {
        guard url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return [url] }
        let all = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
        return (all?.allObjects as? [URL] ?? []).filter { Compressor.kind(of: $0) != nil && !isMarked($0) }.sorted { $0.path < $1.path }
    }

    private static let mark = "io.github.guimilreu.CompressMoon"
    private static func isMarked(_ url: URL) -> Bool { getxattr(url.path, mark, nil, 0, 0, 0) >= 0 }

    // MARK: Work

    /// A video takes the whole computer. Pictures and sound go two at a time.
    private func start() {
        while let next = items.first(where: { $0.state == .waiting }) {
            let running = items.filter { tasks[$0.id] != nil }
            guard running.isEmpty || (running.count < 2 && next.kind != .movie && !running.contains { $0.kind == .movie }) else { return }
            run(next)
        }
    }

    private func run(_ item: Item) {
        let id = item.id
        var options = options
        options.look = item.look
        change(id) { $0.state = .working(0) }
        tasks[id] = Task {
            do {
                let result = try await Compressor.compress(item.original, options) { part in
                    Task { @MainActor in self.change(id) { if case .working(let old) = $0.state, part > old { $0.state = .working(part) } } }
                }
                guard !Task.isCancelled, items.contains(where: { $0.id == id }) else {
                    if let result { try? FileManager.default.removeItem(at: result.file) }
                    return
                }
                try finish(id, result)
            } catch {
                if !Task.isCancelled { change(id) { $0.state = .failed(error.localizedDescription) } }
            }
            tasks[id] = nil
            start()
        }
    }

    private func finish(_ id: UUID, _ result: Compressor.Outcome?) throws {
        guard let item = items.first(where: { $0.id == id }) else { return }
        guard let result else {
            // Another look that brings nothing leaves the file as it was.
            if let previous = item.previous {
                problem = "Nothing smaller looks that close, so the file stays as it was"
                change(id) { ($0.state, $0.look, $0.previous) = (.done(previous.done), previous.look, nil) }
            } else { change(id) { $0.state = .small } }
            return
        }
        if let old = item.previous?.done.file { try? FileManager.default.removeItem(at: old) }
        var original = item.original
        let place: URL
        if isReplacing && item.previous == nil {
            // The new file is already safe when the original leaves.
            var trashed: NSURL?
            try FileManager.default.trashItem(at: original, resultingItemURL: &trashed)
            original = trashed as URL? ?? original
            place = Self.free(item.url.deletingPathExtension(), result.file.pathExtension)
        } else {
            let base = item.url.deletingPathExtension()
            place = Self.free(original == item.url ? base.deletingLastPathComponent().appending(path: base.lastPathComponent + "-small") : base, result.file.pathExtension)
        }
        let dates = try? FileManager.default.attributesOfItem(atPath: original.path)
        try FileManager.default.moveItem(at: result.file, to: place)
        // The new file sorts where the original did.
        try? FileManager.default.setAttributes((dates ?? [:]).filter { [.creationDate, .modificationDate].contains($0.key) }, ofItemAtPath: place.path)
        setxattr(place.path, Self.mark, "1", 1, 0, 0)
        change(id) {
            $0.original = original
            $0.previous = nil
            $0.state = .done(Done(file: place, bytes: result.bytes, score: result.score, spot: result.spot))
        }
    }

    /// Never over another file.
    private static func free(_ base: URL, _ type: String) -> URL {
        var place = base.appendingPathExtension(type), number = 2
        while FileManager.default.fileExists(atPath: place.path) {
            place = base.deletingLastPathComponent().appending(path: "\(base.lastPathComponent) \(number)").appendingPathExtension(type)
            number += 1
        }
        return place
    }

    private func change(_ id: UUID, _ body: (inout Item) -> Void) { if let index = items.firstIndex(where: { $0.id == id }) { body(&items[index]) } }

    // MARK: Actions

    /// The same file again, with another look.
    func redo(_ id: UUID, as look: Look) {
        guard let item = items.first(where: { $0.id == id }), !item.isOpen else { return }
        change(id) {
            if let done = $0.done { $0.previous = (done, $0.look) }
            ($0.look, $0.state) = (look, .waiting)
        }
        stage = .moon
        start()
    }

    /// Stops the work on it if needed. The files stay where they are.
    func remove(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        items.removeAll { $0.id == id }
        if stage == .compare(id) { stage = .moon }
        start()
    }

    func clear() {
        items.removeAll { !$0.isOpen }
        stage = .moon
    }

    func stopAll() { tasks.values.forEach { $0.cancel() } }

    func reveal(_ item: Item) { NSWorkspace.shared.activateFileViewerSelecting([item.done?.file ?? item.original]) }

    func copy(_ item: Item) {
        guard let file = item.done?.file else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([file as NSURL])
    }
}
