import Accelerate
import CoreGraphics

extension Score.Planes {
    /// A part of a picture (all of it by default) in linear light. What is transparent shows a middle gray.
    public init?(_ image: CGImage, part: CGRect? = nil) {
        let part = part ?? CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let piece = part.size == CGSize(width: image.width, height: image.height) ? image : image.cropping(to: part) else { return nil }
        let width = piece.width, height = piece.height, count = width * height
        var pixels = [Float](repeating: 0, count: count * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes in
            let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 32, bytesPerRow: width * 16, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: info) else { return false }
            context.interpolationQuality = .none
            context.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!, components: [0.5, 0.5, 0.5, 1])!)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(piece, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        func plane(_ offset: Int) -> [Float] {
            [Float](unsafeUninitializedCapacity: count) { out, filled in
                pixels.withUnsafeBufferPointer { source in for i in 0..<count { out[i] = source[i * 4 + offset] } }
                filled = count
            }
        }
        self.init(width: width, height: height, red: plane(0), green: plane(1), blue: plane(2))
    }
}
