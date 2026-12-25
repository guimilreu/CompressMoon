import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Compresses a picture: every format that fits the reach is tried at the lowest quality that keeps
/// the look, and the smallest result wins.
public struct Picture: Sendable {
    public struct Result: Sendable {
        public let data: Data
        public let type: UTType
        public let score: Double
        /// The part that changed the most, in pixels from the top left.
        public let worst: CGRect
    }

    public let size: CGSize
    public let type: UTType
    public let hasAlpha: Bool
    private let image: CGImage
    // Only read after it is made, which is safe from any thread.
    private nonisolated(unsafe) let source: CGImageSource
    private let bytes: Int
    private let tiles: [CGRect]

    /// A flat picture gets white where it is see-through, for formats that have no transparency.
    public init(_ data: Data, isFlat: Bool = false) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let name = CGImageSourceGetType(source), let type = UTType(name as String),
              var image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { throw Trouble.unreadable }
        guard CGImageSourceGetCount(source) == 1 || type == .heic || type == .heif else { throw Trouble.unsupported("A picture that moves or has many pages") }
        if isFlat, Self.isSeeThrough(image) {
            let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
            guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Trouble.unreadable }
            let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(all)
            context.draw(image, in: all)
            image = context.makeImage() ?? image
        }
        (self.source, self.type, self.image, bytes) = (source, type, image, data.count)
        size = CGSize(width: image.width, height: image.height)
        hasAlpha = Self.isSeeThrough(image)
        tiles = Self.sample(Self.grid(image.width, image.height))
    }

    /// `nil` when nothing smaller keeps the look: the original is already as small as it gets.
    public func compress(_ look: Look, for reach: Reach, to format: PictureFormat? = nil, limit: Int? = nil, progress: (Double) -> Void = { _ in }) throws -> Result? {
        let originals = Parallel.map(tiles.count) { index in Score.Planes(image, part: tiles[index]).map(Score.Original.init) }.compactMap { $0 }
        guard originals.count == tiles.count else { throw Trouble.unreadable }
        var goal = look.pictureScore
        if let format {
            if let found = try convert(to: format.type, goal, originals, limit: limit, progress: progress) { return found }
            guard type == format.type, limit.map({ bytes <= $0 }) ?? true else { throw Trouble.failed(limit.map { "It's too big to fit in \($0 / 1_000_000) MB." } ?? "It can't be turned into this format.") }
            return nil
        }
        while true {
            let best = try smallest(goal, for: reach, originals, progress: progress)
            guard let limit, best?.data.count ?? bytes > limit else { return best }
            goal -= 15
            guard goal > 10 else { throw Trouble.failed("It's too big to fit in \(limit / 1_000_000) MB.") }
        }
    }

    /// The smallest file of one format that keeps the look, or the closest one that the format can do.
    private func convert(to format: UTType, _ goal: Double, _ originals: [Score.Original], limit: Int?, progress: (Double) -> Void) throws -> Result? {
        // Already in this format: it only changes to get smaller.
        let most = min(type == format ? Int(Double(bytes) * 0.85) : .max, limit ?? .max)
        if format == .png {
            let found = goal < 90 ? try png(goal, originals, under: most) : nil
            if let found { return found }
            let data = PNG.Pixels(image).flatMap(PNG.lossless) ?? encode(.png, 1)
            return data.flatMap { $0.count < most ? Result(data: $0, type: .png, score: 100, worst: tiles[0]) : nil }
        }
        if let found = try search(format, goal, originals, under: most, progress: progress) { return found }
        guard let data = encode(format, 0.97), data.count < most, let (score, worst) = compare(data, originals) else { return nil }
        return Result(data: data, type: format, score: score, worst: worst)
    }

    private func smallest(_ goal: Double, for reach: Reach, _ originals: [Score.Original], progress: (Double) -> Void) throws -> Result? {
        var best: Result?
        let formats = formats(reach), isPNG = reach == .everywhere && type != .jpeg
        for (index, type) in formats.enumerated() {
            try Task.checkCancellation()
            let share = 1 / Double(formats.count + (isPNG ? 1 : 0))
            if let found = try search(type, goal, originals, under: best?.data.count ?? bytes, progress: { progress((Double(index) + $0) * share) }) { best = found }
        }
        if isPNG, let found = try png(goal, originals, under: best?.data.count ?? bytes) { best = found }
        progress(1)
        // A small saving is not worth another copy, even less one that loses a second time.
        let isLossy = [.jpeg, .heic, .heif, .webP, UTType("public.avif")].contains(type)
        guard let best, Double(best.data.count) < Double(bytes) * (isLossy ? 0.85 : 0.95) else { return nil }
        return best
    }

    private func formats(_ reach: Reach) -> [UTType] {
        switch reach {
        case .everywhere: hasAlpha ? [] : [.jpeg]
        case .apple: [.heic, UTType("public.avif")!]
        case .modern: [UTType("public.avif")!]
        }
    }

    /// Screenshots and drawings have few colors, and a PNG with a palette often beats any photo format.
    private func png(_ goal: Double, _ originals: [Score.Original], under limit: Int) throws -> Result? {
        // This writer has no place for the way a photo was turned.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard (properties?[kCGImagePropertyOrientation] as? Int ?? 1) == 1, let pixels = PNG.Pixels(image) else { return nil }
        var best: Result?
        for colors in [256, 128, 64, 32] {
            try Task.checkCancellation()
            guard let data = PNG.reduced(pixels, colors: colors), let (score, worst) = compare(data, originals), score >= goal else { break }
            if data.count < best?.data.count ?? limit { best = Result(data: data, type: .png, score: score, worst: worst) }
        }
        // Without loss it gets a bit smaller, never a lot.
        if best == nil, limit > bytes / 3, let data = PNG.lossless(pixels), data.count < limit { best = Result(data: data, type: .png, score: 100, worst: tiles[0]) }
        return best
    }

    /// The lowest quality that reaches the score. The score is close to a line between two tries, so
    /// each guess comes from the two around it.
    private func search(_ type: UTType, _ goal: Double, _ originals: [Score.Original], under limit: Int, progress: (Double) -> Void) throws -> Result? {
        var low = (quality: 0.0, score: 0.0), high = (quality: 1.0, score: 100.0)
        var best: Result?, quality = 0.7
        for round in 0..<7 {
            try Task.checkCancellation()
            // Most searches end in four or five tries.
            progress(min(0.95, Double(round) / 5))
            guard let data = encode(type, quality), let (score, worst) = compare(data, originals) else { return best }
            if score >= goal {
                high = (quality, score)
                if data.count < (best?.data.count ?? limit) { best = Result(data: data, type: type, score: score, worst: worst) }
                if score - goal < 0.7 { break }
            } else {
                low = (quality, score)
                // Already too big and still not good enough: this format cannot win.
                if data.count >= limit { break }
            }
            if high.quality - low.quality < 0.012 { break }
            let part = (goal + 0.3 - low.score) / max(high.score - low.score, 0.1)
            quality = low.quality + (high.quality - low.quality) * min(0.85, max(0.15, part))
        }
        return best
    }

    // MARK: Encoding

    private func encode(_ type: UTType, _ quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        properties[kCGImageDestinationLossyCompressionQuality] = quality
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        // The brightness that HDR screens add to photos.
        for kind in [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap] {
            if let map = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kind) { CGImageDestinationAddAuxiliaryDataInfo(destination, kind, map) }
        }
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    // MARK: Comparing

    /// People judge a picture by its worst part, so one bad tile counts even when the rest is perfect.
    private func compare(_ data: Data, _ originals: [Score.Original]) -> (Double, CGRect)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let changed = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              changed.width == image.width, changed.height == image.height else { return nil }
        let scores = Parallel.map(tiles.count) { index in Score.Planes(changed, part: tiles[index]).map { Score.compare(originals[index], $0) } ?? 0 }
        let worst = scores.indices.min { scores[$0] < scores[$1] }!
        return (min(scores.reduce(0, +) / Double(scores.count), scores[worst] + 6), tiles[worst])
    }

    /// Parts of about 800 pixels, close to the size of the pictures that the score was tuned with.
    private static func grid(_ width: Int, _ height: Int) -> [CGRect] {
        let columns = max(1, Int((Double(width) / 800).rounded())), rows = max(1, Int((Double(height) / 800).rounded()))
        return (0..<rows).flatMap { row in
            (0..<columns).map { column in
                let x = width * column / columns, y = height * row / rows
                return CGRect(x: x, y: y, width: width * (column + 1) / columns - x, height: height * (row + 1) / rows - y)
            }
        }
    }

    /// Big photos are judged by some of their parts, spread over the whole picture.
    private static func sample(_ tiles: [CGRect]) -> [CGRect] {
        let limit = 16
        guard tiles.count > limit else { return tiles }
        return (0..<limit).map { tiles[($0 * 2 + 1) * tiles.count / (limit * 2)] }
    }

    private static func isSeeThrough(_ image: CGImage) -> Bool {
        guard ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) else { return false }
        // Many screenshots have a transparency channel that is never used.
        var alpha = [UInt8](repeating: 0, count: image.width * image.height)
        guard let context = CGContext(data: &alpha, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return alpha.contains { $0 < 255 }
    }
}

enum Parallel {
    static func map<T: Sendable>(_ count: Int, _ work: @Sendable (Int) -> T) -> [T] {
        [T](unsafeUninitializedCapacity: count) { out, filled in
            nonisolated(unsafe) let start = out.baseAddress!
            DispatchQueue.concurrentPerform(iterations: count) { (start + $0).initialize(to: work($0)) }
            filled = count
        }
    }
}
