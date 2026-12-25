import Foundation
import UniformTypeIdentifiers

/// One door for every kind of file.
public enum Compressor {
    public enum Kind: Sendable { case picture, movie, sound }

    public struct Options: Sendable {
        public var look: Look
        public var reach: Reach
        public var isFast: Bool
        /// In bytes. Fitting comes before the look.
        public var limit: Int?
        /// `nil` goes by the reach.
        public var picture: PictureFormat?
        public var movie: MovieFormat?

        public init(look: Look = .same, reach: Reach = .everywhere, isFast: Bool = false, limit: Int? = nil, picture: PictureFormat? = nil, movie: MovieFormat? = nil) {
            (self.look, self.reach, self.isFast, self.limit, self.picture, self.movie) = (look, reach, isFast, limit, picture, movie)
        }
    }

    /// Where the difference is the biggest, to show it first.
    public enum Spot: Sendable, Equatable { case part(CGRect), second(Double) }

    public struct Outcome: Sendable {
        /// A temporary file, to be moved to its place.
        public let file: URL
        public let bytes: Int
        /// How close it is, from 0 to 100. Sound is not measured, nor a video that had to fit in a size.
        public let score: Double?
        public let spot: Spot?
    }

    public static func kind(of url: URL) -> Kind? {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        if type.conforms(to: .image), !type.conforms(to: .svg), !type.conforms(to: .gif) { return .picture }
        if type.conforms(to: .movie) { return .movie }
        if type.conforms(to: .audio) { return .sound }
        // Kinds that macOS does not know well.
        return ["mkv", "webm", "flv", "wmv"].contains(url.pathExtension.lowercased()) ? .movie : ["ogg", "opus"].contains(url.pathExtension.lowercased()) ? .sound : nil
    }

    /// `nil` when the original is already as small as it can be with this look, and in the format that was asked for.
    @concurrent
    public static func compress(_ url: URL, _ options: Options, progress: @escaping @Sendable (Double) -> Void) async throws -> Outcome? {
        func size(_ file: URL) throws -> Int { try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 }
        switch kind(of: url) {
        case .picture:
            guard let result = try Picture(Data(contentsOf: url), isFlat: options.picture == .jpeg).compress(options.look, for: options.reach, to: options.picture, limit: options.limit, progress: progress) else { return nil }
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension(result.type == .jpeg ? "jpg" : result.type.preferredFilenameExtension ?? "")
            try result.data.write(to: file)
            return Outcome(file: file, bytes: result.data.count, score: result.score, spot: .part(result.worst))
        case .movie:
            // Measuring takes a good part of the time.
            let result = try await Movie(url).compress(options.look, for: options.reach, to: options.movie, isFast: options.isFast, limit: options.limit) { step in
                switch step {
                case .measuring(let part): progress(part * 0.4)
                case .writing(let part): progress(0.4 + part * 0.6)
                }
            }
            guard let result else { return nil }
            return Outcome(file: result.file, bytes: try size(result.file), score: result.score, spot: .second(result.worst))
        case .sound:
            guard let file = try await Sound(url).compress(options.look, limit: options.limit, step: progress) else { return nil }
            return Outcome(file: file, bytes: try size(file), score: nil, spot: nil)
        case nil: throw Trouble.unsupported("This kind of file")
        }
    }
}
