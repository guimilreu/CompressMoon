import Accelerate
import Foundation

/// How close a picture is to its original, as people see it: 100 is the same, 90 cannot be told apart
/// even when flipping between the two, 70 is high quality, 50 is medium.
///
/// A port of SSIMULACRA 2 (Jon Sneyers, Cloudinary, BSD license). It compares structure, new edges
/// and lost detail at six sizes in the XYB color space, with weights tuned on human ratings.
public enum Score {
    /// Three planes of linear sRGB, 0 to 1.
    public struct Planes: Sendable {
        public var width: Int
        public var height: Int
        public var red: [Float]
        public var green: [Float]
        public var blue: [Float]

        public init(width: Int, height: Int, red: [Float], green: [Float], blue: [Float]) {
            (self.width, self.height, self.red, self.green, self.blue) = (width, height, red, green, blue)
        }
    }

    /// An original, ready to be compared with many versions of it.
    public struct Original: Sendable {
        fileprivate struct Channel: Sendable { let plane, mean, square: [Float] }
        fileprivate let scales: [(width: Int, height: Int, channels: [Channel])]

        public init(_ planes: Planes) {
            scales = Score.scales(of: planes).map { scale in
                let channels = Score.perceptual(scale).map { plane in
                    Channel(plane: plane, mean: Blur.apply(plane, width: scale.width, height: scale.height), square: Blur.apply(vDSP.square(plane), width: scale.width, height: scale.height))
                }
                return (scale.width, scale.height, channels)
            }
        }
    }

    public static func compare(_ original: Planes, _ changed: Planes) -> Double { compare(Original(original), changed) }

    public static func compare(_ original: Original, _ changed: Planes) -> Double {
        // [channel][scale] -> the six norms, in the order of the weights.
        var norms = [[[Double]]](repeating: [], count: 3)
        for (one, two) in zip(original.scales, scales(of: changed)) {
            precondition(one.width == two.width && one.height == two.height)
            let planes = perceptual(two)
            for channel in 0..<3 { norms[channel].append(errors(one.channels[channel], planes[channel], width: one.width, height: one.height)) }
        }
        var sum = 0.0, index = 0
        for channel in norms {
            // A small picture has fewer sizes. The weights of the missing ones are skipped, like in the original.
            for scale in channel {
                for norm in scale { sum += weights[index] * abs(norm); index += 1 }
            }
        }
        sum *= 0.9562382616834844
        sum = 2.326765642916932 * sum - 0.020884521182843837 * sum * sum + 6.248496625763138e-05 * sum * sum * sum
        return sum > 0 ? 100 - 10 * pow(sum, 0.6276336467831387) : 100
    }

    // MARK: Steps

    private static func scales(of planes: Planes) -> [Planes] {
        var all = [planes]
        while all.count < 6, let last = all.last, last.width >= 8, last.height >= 8 { all.append(halved(last)) }
        return all.filter { $0.width >= 8 && $0.height >= 8 }
    }

    private static func halved(_ planes: Planes) -> Planes {
        let width = (planes.width + 1) / 2, height = (planes.height + 1) / 2
        func half(_ plane: [Float]) -> [Float] {
            [Float](unsafeUninitializedCapacity: width * height) { out, count in
                for y in 0..<height {
                    let top = 2 * y * planes.width, bottom = min(2 * y + 1, planes.height - 1) * planes.width
                    for x in 0..<width {
                        let left = 2 * x, right = min(2 * x + 1, planes.width - 1)
                        out[y * width + x] = (plane[top + left] + plane[top + right] + plane[bottom + left] + plane[bottom + right]) * 0.25
                    }
                }
                count = width * height
            }
        }
        return Planes(width: width, height: height, red: half(planes.red), green: half(planes.green), blue: half(planes.blue))
    }

    /// Linear sRGB to XYB, moved so that every channel is roughly 0 to 1.
    private static func perceptual(_ planes: Planes) -> [[Float]] {
        let count = planes.width * planes.height
        let bias: Float = 0.0037930732552754493
        func cone(_ r: Float, _ g: Float, _ b: Float) -> [Float] {
            var mixed = [Float](repeating: bias, count: count)
            vDSP.add(multiplication: (planes.red, r), mixed, result: &mixed)
            vDSP.add(multiplication: (planes.green, g), mixed, result: &mixed)
            vDSP.add(multiplication: (planes.blue, b), mixed, result: &mixed)
            vDSP.threshold(mixed, to: 0, with: .zeroFill, result: &mixed)
            var roots = [Float](repeating: 0, count: count), total = Int32(count)
            vvcbrtf(&roots, mixed, &total)
            return vDSP.add(-cbrtf(bias), roots)
        }
        let long = cone(0.30, 0.622, 0.078), medium = cone(0.23, 0.692, 0.078)
        let short = cone(0.24342268924547819, 0.20476744424496821, 0.5518098665095536)
        let luma = vDSP.multiply(0.5, vDSP.add(long, medium))
        let x = vDSP.add(0.42, vDSP.multiply(7, vDSP.subtract(long, medium)))
        return [x, vDSP.add(0.01, luma), vDSP.add(0.55, vDSP.subtract(short, luma))]
    }

    private static func errors(_ original: Original.Channel, _ b: [Float], width: Int, height: Int) -> [Double] {
        func blur(_ plane: [Float]) -> [Float] { Blur.apply(plane, width: width, height: height) }
        let a = original.plane, meanA = original.mean, squareA = original.square
        let meanB = blur(b), squareB = blur(vDSP.square(b)), product = blur(vDSP.multiply(a, b))
        var structure = (0.0, 0.0), ringing = (0.0, 0.0), blurring = (0.0, 0.0)
        // Summed a row at a time in single precision, which is exact enough and much faster.
        for y in 0..<height {
            var s1: Float = 0, s4: Float = 0, r1: Float = 0, r4: Float = 0, l1: Float = 0, l4: Float = 0
            for i in y * width..<(y + 1) * width {
                let ma = meanA[i], mb = meanB[i]
                let top = (1 - (ma - mb) * (ma - mb)) * (2 * (product[i] - ma * mb) + 0.0009)
                let bottom = (squareA[i] - ma * ma) + (squareB[i] - mb * mb) + 0.0009
                let d = max(1 - top / bottom, 0), d2 = d * d
                s1 += d; s4 += d2 * d2
                let edge = (1 + abs(b[i] - mb)) / (1 + abs(a[i] - ma)) - 1
                let ring = max(edge, 0), lost = max(-edge, 0), ring2 = ring * ring, lost2 = lost * lost
                r1 += ring; r4 += ring2 * ring2; l1 += lost; l4 += lost2 * lost2
            }
            structure.0 += Double(s1); structure.1 += Double(s4)
            ringing.0 += Double(r1); ringing.1 += Double(r4)
            blurring.0 += Double(l1); blurring.1 += Double(l4)
        }
        let share = 1 / Double(width * height)
        func fourth(_ value: Double) -> Double { (share * value).squareRoot().squareRoot() }
        return [share * structure.0, share * ringing.0, share * blurring.0, fourth(structure.1), fourth(ringing.1), fourth(blurring.1)]
    }

    private static let weights: [Double] = [
        0.0, 0.0007376606707406586, 0.0, 0.0, 0.0007793481682867309, 0.0,
        0.0, 0.0004371155730107379, 0.0, 1.1041726426657346, 0.00066284834129271, 0.00015231632783718752,
        0.0, 0.0016406437456599754, 0.0, 1.8422455520539298, 11.441172603757666, 0.0,
        0.0007989109436015163, 0.000176816438078653, 0.0, 1.8787594979546387, 10.94906990605142, 0.0,
        0.0007289346991508072, 0.9677937080626833, 0.0, 0.00014003424285435884, 0.9981766977854967, 0.00031949755934435053,
        0.0004550992113792063, 0.0, 0.0, 0.0013648766163243398, 0.0, 0.0,
        0.0, 0.0, 0.0, 7.466890328078848, 0.0, 17.445833984131262,
        0.0006235601634041466, 0.0, 0.0, 6.683678146179332, 0.00037724407979611296, 1.027889937768264,
        225.20515300849274, 0.0, 0.0, 19.213238186143016, 0.0011401524586618361, 0.001237755635509985,
        176.39317598450694, 0.0, 0.0, 24.43300999870476, 0.28520802612117757, 0.0004485436923833408,
        0.0, 0.0, 0.0, 34.77906344483772, 44.835625328877896, 0.0,
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
        0.0, 0.0008680556573291698, 0.0, 0.0, 0.0, 0.0,
        0.0, 0.0005313191874358747, 0.0, 0.00016533814161379112, 0.0, 0.0,
        0.0, 0.0, 0.0, 0.0004179171803251336, 0.0017290828234722833, 0.0,
        0.0020827005846636437, 0.0, 0.0, 8.826982764996862, 23.19243343998926, 0.0,
        95.1080498811086, 0.9863978034400682, 0.9834382792465353, 0.0012286405048278493, 171.2667255897307, 0.9807858872435379,
        0.0, 0.0, 0.0, 0.0005130064588990679, 0.0, 0.00010854057858411537
    ]
}

/// "Recursive Implementation of the Gaussian Filter Using Truncated Cosine Functions"
/// (Charalampidis, 2016) with a sigma of 1.5, the one the weights above were tuned with.
private enum Blur {
    static let radius = 5
    static let (input, previous): (SIMD3<Float>, SIMD3<Float>) = {
        let sigma = 1.5, r = Double(radius)
        let omega = [1.0, 3, 5].map { $0 * Double.pi / (2 * r) }
        let p = [1 / tan(0.5 * omega[0]), -1 / tan(0.5 * omega[1]), 1 / tan(0.5 * omega[2])]
        let q = [p[0] * p[0] / sin(omega[0]), -p[1] * p[1] / sin(omega[1]), p[2] * p[2] / sin(omega[2])]
        let rho = omega.map { exp(-0.5 * sigma * sigma * $0 * $0) / r }
        let d13 = p[0] * q[1] - q[0] * p[1], d35 = p[1] * q[2] - q[1] * p[2], d51 = p[2] * q[0] - q[2] * p[0]
        let z15 = d35 / d13, z35 = d51 / d13
        // Three equations, solved with Cramer's rule.
        let m = [[p[0], p[1], p[2]], [q[0], q[1], q[2]], [z15, z35, 1]]
        let g = [1, r * r - sigma * sigma, z15 * rho[0] + z35 * rho[1] + rho[2]]
        func det(_ m: [[Double]]) -> Double {
            m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0]) + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
        }
        let beta = (0..<3).map { column in
            var changed = m
            for row in 0..<3 { changed[row][column] = g[row] }
            return det(changed) / det(m)
        }
        let n = (0..<3).map { Float(-beta[$0] * cos(omega[$0] * (r + 1))) }, d = omega.map { Float(2 * cos($0)) }
        return (SIMD3(n[0], n[1], n[2]), SIMD3(d[0], d[1], d[2]))
    }()

    static func apply(_ plane: [Float], width: Int, height: Int) -> [Float] {
        let temp = [Float](unsafeUninitializedCapacity: width * height) { out, count in
            plane.withUnsafeBufferPointer { source in
                for y in 0..<height { row(source.baseAddress! + y * width, out.baseAddress! + y * width, width) }
            }
            count = width * height
        }
        return [Float](unsafeUninitializedCapacity: width * height) { out, count in
            temp.withUnsafeBufferPointer { columns($0.baseAddress!, out.baseAddress!, width, height) }
            count = width * height
        }
    }

    private static func row(_ source: UnsafePointer<Float>, _ out: UnsafeMutablePointer<Float>, _ width: Int) {
        var last = SIMD3<Float>.zero, older = SIMD3<Float>.zero
        for n in (1 - radius)..<width {
            let left = n - radius - 1, right = n + radius - 1
            let sum = (left >= 0 ? source[left] : 0) + (right < width ? source[right] : 0)
            let now = input * sum + previous * last - older
            (older, last) = (last, now)
            if n >= 0 { out[n] = now.x + now.y + now.z }
        }
    }

    /// All columns at once, a row at a time, so that it runs along the memory.
    private static func columns(_ source: UnsafePointer<Float>, _ out: UnsafeMutablePointer<Float>, _ width: Int, _ height: Int) {
        let state = UnsafeMutablePointer<Float>.allocate(capacity: width * 7)
        state.initialize(repeating: 0, count: width * 7)
        defer { state.deallocate() }
        let zeros = UnsafePointer(state + width * 6)
        var last = state, older = state + width * 3
        for n in (1 - radius)..<height {
            let top = n - radius - 1, bottom = n + radius - 1
            let above = top >= 0 ? source + top * width : zeros, below = bottom < height ? source + bottom * width : zeros
            for k in 0..<3 {
                let gain = input[k], keep = previous[k], l = last + k * width, o = older + k * width
                for x in 0..<width { o[x] = gain * (above[x] + below[x]) + keep * l[x] - o[x] }
            }
            swap(&last, &older)
            if n >= 0 {
                let target = out + n * width
                for x in 0..<width { target[x] = last[x] + last[width + x] + last[2 * width + x] }
            }
        }
    }
}
