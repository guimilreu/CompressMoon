import CoreImage
import Foundation
import ImageIO

/// The original and the result as pictures, to compare them. A video gives the frame that changed the most.
public struct Sides: Sendable {
    public let before, after: CGImage
    /// The place that changed the most, from the top left.
    public let spot: CGPoint

    @concurrent
    public init?(_ before: URL, _ after: URL, _ kind: Compressor.Kind, _ spot: Compressor.Spot?) async {
        switch kind {
        case .sound: return nil
        case .movie:
            var second = 0.0
            if case .second(let time) = spot { second = time }
            async let first = Self.frame(of: before, at: second), other = Self.frame(of: after, at: second)
            guard let first = await first, let other = await other else { return nil }
            (self.before, self.after) = (first, other)
            self.spot = CGPoint(x: first.width / 2, y: first.height / 2)
        case .picture:
            guard let first = Self.picture(before), let other = Self.picture(after) else { return nil }
            (self.before, self.after) = (first.image, other.image)
            var place = CGPoint(x: first.image.width / 2, y: first.image.height / 2)
            if case .part(let part) = spot {
                // The part was measured before turning the photo the way it was taken.
                let turned = first.orientation.rawValue > 4
                let raw = CGRect(x: 0, y: 0, width: turned ? first.image.height : first.image.width, height: turned ? first.image.width : first.image.height)
                let middle = CGPoint(x: part.midX, y: raw.height - part.midY).applying(CIImage(color: .black).cropped(to: raw).orientationTransform(for: first.orientation))
                place = CGPoint(x: middle.x, y: Double(first.image.height) - middle.y)
            }
            self.spot = place
        }
    }

    private static func picture(_ url: URL) -> (image: CGImage, orientation: CGImagePropertyOrientation)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let raw = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init) ?? .up
        guard orientation != .up else { return (raw, .up) }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(raw.width, raw.height)]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { ($0, orientation) }
    }

    private static func frame(of url: URL, at second: Double) async -> CGImage? {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try? await Tool.ffmpeg.run(["-v", "error", "-y", "-ss", String(second), "-i", url.path, "-map", "0:v:0", "-frames:v", "1", "-pix_fmt", "rgb24", file.path])
        return picture(file)?.image
    }
}
