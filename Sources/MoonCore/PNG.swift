import Accelerate
import CoreGraphics
import Foundation
import zlib

/// Writes PNG files smaller than macOS does: without loss, or with up to 256 colors chosen for the picture.
enum PNG {
    /// The pixels in the color space of the picture, with the colors not multiplied by the transparency.
    struct Pixels: Sendable {
        let width, height: Int
        var bytes: [UInt8]
        let profile: Data?
        let isOpaque: Bool

        init?(_ image: CGImage) {
            guard image.bitsPerComponent <= 8 else { return nil }
            let space = image.colorSpace?.model == .rgb ? image.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
            (width, height) = (image.width, image.height)
            guard let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)),
                  let buffer = try? vImage_Buffer(cgImage: image, format: format) else { return nil }
            defer { buffer.free() }
            var bytes = [UInt8](repeating: 0, count: width * height * 4), opaque = true
            for y in 0..<height {
                let row = buffer.data.advanced(by: y * buffer.rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width {
                    let alpha = row[x * 4 + 3], to = (y * width + x) * 4
                    if alpha < 255 { opaque = false }
                    // What cannot be seen is all the same, which packs better.
                    if alpha > 0 { for c in 0..<4 { bytes[to + c] = row[x * 4 + c] } }
                }
            }
            (self.bytes, isOpaque) = (bytes, opaque)
            profile = space.name == CGColorSpace.sRGB ? nil : space.copyICCData() as Data?
        }
    }

    static func lossless(_ pixels: Pixels) -> Data? {
        if let palette = exactPalette(pixels) { return write(pixels, palette: palette.colors, indices: palette.indices) }
        let channels = pixels.isOpaque ? 3 : 4
        var raw = [UInt8](repeating: 0, count: pixels.width * pixels.height * channels)
        for i in 0..<pixels.width * pixels.height { for c in 0..<channels { raw[i * channels + c] = pixels.bytes[i * 4 + c] } }
        return assemble(pixels, colorType: channels == 3 ? 2 : 6, extra: [], rows: filtered(raw, stride: pixels.width * channels, step: channels, height: pixels.height))
    }

    static func reduced(_ pixels: Pixels, colors: Int) -> Data? {
        let palette = choose(pixels, colors)
        return write(pixels, palette: palette, indices: dither(pixels, palette))
    }

    // MARK: Colors

    private static func exactPalette(_ pixels: Pixels) -> (colors: [SIMD4<Float>], indices: [UInt8])? {
        var seen: [UInt32: UInt8] = [:], colors: [SIMD4<Float>] = [], indices = [UInt8](repeating: 0, count: pixels.width * pixels.height)
        for i in 0..<indices.count {
            let b = pixels.bytes, r = b[i * 4], g = b[i * 4 + 1], bl = b[i * 4 + 2], a = b[i * 4 + 3]
            let key = UInt32(r) << 24 | UInt32(g) << 16 | UInt32(bl) << 8 | UInt32(a)
            if let index = seen[key] { indices[i] = index; continue }
            guard colors.count < 256 else { return nil }
            seen[key] = UInt8(colors.count)
            indices[i] = UInt8(colors.count)
            colors.append(SIMD4(Float(r), Float(g), Float(bl), Float(a)))
        }
        return (colors, indices)
    }

    /// Median cut over the colors that are there, then a few rounds that move each one to the middle of its group.
    private static func choose(_ pixels: Pixels, _ limit: Int) -> [SIMD4<Float>] {
        var counts: [UInt32: (sum: SIMD4<Float>, count: Float)] = [:]
        for i in stride(from: 0, to: pixels.width * pixels.height, by: max(1, pixels.width * pixels.height / 1_500_000)) {
            let c = SIMD4<Float>(Float(pixels.bytes[i * 4]), Float(pixels.bytes[i * 4 + 1]), Float(pixels.bytes[i * 4 + 2]), Float(pixels.bytes[i * 4 + 3]))
            let key = (UInt32(c.x) >> 2) << 18 | (UInt32(c.y) >> 2) << 12 | (UInt32(c.z) >> 2) << 6 | UInt32(c.w) >> 2
            let old = counts[key] ?? (.zero, 0)
            counts[key] = (old.sum + c, old.count + 1)
        }
        // Common colors matter more, but not in proportion: a small red button still has to be red.
        let points = counts.values.map { (color: $0.sum / $0.count, weight: $0.count.squareRoot()) }
        struct Box { var items: [(color: SIMD4<Float>, weight: Float)]; var spread: Float; var axis: Int }
        func box(_ items: [(color: SIMD4<Float>, weight: Float)]) -> Box {
            let total = items.reduce(Float(0)) { $0 + $1.weight }
            let mean = items.reduce(SIMD4<Float>.zero) { $0 + $1.color * $1.weight } / total
            var variance = SIMD4<Float>.zero
            for item in items { let d = item.color - mean; variance += d * d * item.weight }
            variance *= sight
            let axis = (0..<4).max { variance[$0] < variance[$1] }!
            return Box(items: items, spread: variance[axis], axis: axis)
        }
        var boxes = [box(points)]
        while boxes.count < limit, let index = boxes.indices.max(by: { boxes[$0].spread < boxes[$1].spread }), boxes[index].spread > 0, boxes[index].items.count > 1 {
            let axis = boxes[index].axis, items = boxes[index].items.sorted { $0.color[axis] < $1.color[axis] }
            let half = items.reduce(Float(0)) { $0 + $1.weight } / 2
            var sum: Float = 0, cut = 1
            for (i, item) in items.enumerated() { sum += item.weight; if sum >= half { cut = min(items.count - 1, max(1, i)); break } }
            boxes[index] = box(Array(items[..<cut]))
            boxes.append(box(Array(items[cut...])))
        }
        var palette = boxes.map { b in b.items.reduce(SIMD4<Float>.zero) { $0 + $1.color * $1.weight } / b.items.reduce(Float(0)) { $0 + $1.weight } }
        for _ in 0..<4 {
            var sums = [SIMD4<Float>](repeating: .zero, count: palette.count), weights = [Float](repeating: 0, count: palette.count)
            for point in points { let n = nearest(point.color, palette); sums[n] += point.color * point.weight; weights[n] += point.weight }
            for i in palette.indices where weights[i] > 0 { palette[i] = sums[i] / weights[i] }
        }
        return palette.map { $0.rounded(.toNearestOrEven) }
    }

    /// Eyes see green the most and blue the least.
    private static let sight = SIMD4<Float>(0.9, 1.4, 0.6, 1.6)

    private static func nearest(_ color: SIMD4<Float>, _ palette: [SIMD4<Float>]) -> Int {
        var best = 0, distance = Float.infinity
        for i in palette.indices {
            let d = palette[i] - color, now = (d * d * sight).sum()
            if now < distance { (best, distance) = (i, now) }
        }
        return best
    }

    /// Spreads what each pixel misses over its neighbors, only where the picture is not flat.
    private static func dither(_ pixels: Pixels, _ palette: [SIMD4<Float>]) -> [UInt8] {
        let width = pixels.width
        var out = [UInt8](repeating: 0, count: width * pixels.height), cache: [UInt32: UInt8] = [:]
        var now = [SIMD4<Float>](repeating: .zero, count: width + 2), next = now
        for y in 0..<pixels.height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let color = SIMD4<Float>(Float(pixels.bytes[i]), Float(pixels.bytes[i + 1]), Float(pixels.bytes[i + 2]), Float(pixels.bytes[i + 3]))
                let wanted = (color + now[x + 1]).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255))
                let key = UInt32(wanted.x) << 24 | UInt32(wanted.y) << 16 | UInt32(wanted.z) << 8 | UInt32(wanted.w)
                let index: UInt8
                if let known = cache[key] { index = known } else { index = UInt8(nearest(wanted, palette)); cache[key] = index }
                out[y * width + x] = index
                var miss = (wanted - palette[Int(index)]) * 0.8
                if (miss * miss).max() < 2 { miss = .zero }
                now[x + 2] += miss * (7 / 16); next[x] += miss * (3 / 16); next[x + 1] += miss * (5 / 16); next[x + 2] += miss * (1 / 16)
            }
            swap(&now, &next)
            for x in next.indices { next[x] = .zero }
        }
        return out
    }

    // MARK: File

    private static func write(_ pixels: Pixels, palette: [SIMD4<Float>], indices: [UInt8]) -> Data? {
        // See-through colors first, so that their list can stop early.
        let order = palette.indices.sorted { palette[$0].w < palette[$1].w }
        var place = [UInt8](repeating: 0, count: 256)
        for (new, old) in order.enumerated() { place[old] = UInt8(new) }
        let colors = order.flatMap { [UInt8(palette[$0].x), UInt8(palette[$0].y), UInt8(palette[$0].z)] }
        let alphas = order.map { UInt8(palette[$0].w) }.prefix { $0 < 255 }
        var rows = [UInt8]()
        rows.reserveCapacity((pixels.width + 1) * pixels.height)
        for y in 0..<pixels.height {
            rows.append(0)
            for x in 0..<pixels.width { rows.append(place[Int(indices[y * pixels.width + x])]) }
        }
        return assemble(pixels, colorType: 3, extra: [("PLTE", Data(colors))] + (alphas.isEmpty ? [] : [("tRNS", Data(alphas))]), rows: rows)
    }

    /// The filter with the smallest sum, chosen for each row.
    private static func filtered(_ raw: [UInt8], stride: Int, step: Int, height: Int) -> [UInt8] {
        let rows = Parallel.map(height) { y in
            var best: [UInt8] = [], least = Int.max
            for kind in 0..<5 {
                var row = [UInt8](repeating: UInt8(kind), count: stride + 1), sum = 0
                for x in 0..<stride {
                    let at = y * stride + x, a = x >= step ? Int(raw[at - step]) : 0, b = y > 0 ? Int(raw[at - stride]) : 0, c = x >= step && y > 0 ? Int(raw[at - stride - step]) : 0
                    let guess: Int
                    switch kind {
                    case 0: guess = 0
                    case 1: guess = a
                    case 2: guess = b
                    case 3: guess = (a + b) / 2
                    default: let p = a + b - c, pa = abs(p - a), pb = abs(p - b), pc = abs(p - c); guess = pa <= pb && pa <= pc ? a : pb <= pc ? b : c
                    }
                    let value = UInt8(truncatingIfNeeded: Int(raw[at]) - guess)
                    row[x + 1] = value
                    sum += abs(Int(Int8(bitPattern: value)))
                }
                if sum < least { (best, least) = (row, sum) }
            }
            return best
        }
        return rows.flatMap { $0 }
    }

    private static func assemble(_ pixels: Pixels, colorType: UInt8, extra: [(String, Data)], rows: [UInt8]) -> Data? {
        guard let packed = deflated(rows) else { return nil }
        func number(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
        var file = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        func chunk(_ name: String, _ data: Data) {
            let body = Data(name.utf8) + data
            file += number(data.count) + body + number(Int(body.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt(body.count)) }))
        }
        chunk("IHDR", number(pixels.width) + number(pixels.height) + Data([8, colorType, 0, 0, 0]))
        if let profile = pixels.profile, let small = deflated([UInt8](profile)) { chunk("iCCP", Data("Color".utf8) + Data([0, 0]) + small) } else { chunk("sRGB", Data([0])) }
        extra.forEach(chunk)
        chunk("IDAT", packed)
        chunk("IEND", Data())
        return file
    }

    private static func deflated(_ bytes: [UInt8]) -> Data? {
        var size = compressBound(uLong(bytes.count)), out = Data(count: Int(size))
        let status = out.withUnsafeMutableBytes { compress2($0.bindMemory(to: UInt8.self).baseAddress, &size, bytes, uLong(bytes.count), 9) }
        return status == Z_OK ? out.prefix(Int(size)) : nil
    }
}
