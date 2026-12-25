import AVFoundation
import Foundation
import Testing
@testable import MoonCore

/// Real files through the real tools, one at a time because each one takes the whole computer.
@Suite(.serialized) struct MediaTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "MoonCoreTests-" + UUID().uuidString)

    /// Three seconds of soft waves that move, with a tone.
    private func clip() async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let width = 640, height = 360, frames = folder.appending(path: "frames"), tone = folder.appending(path: "tone"), clip = folder.appending(path: "clip.mov")
        var bytes = [UInt8]()
        bytes.reserveCapacity(width * height * 72)
        for frame in 0..<72 {
            for y in 0..<height { for x in 0..<width {
                let wave = sin(Double(x + frame * 3) / 23) * cos(Double(y - frame) / 17) * 90
                bytes.append(UInt8(128 + wave))
            } }
        }
        try Data(bytes).write(to: frames)
        let sound = (0..<48000 * 3).map { Int16(sin(Double($0) / 20) * 9000) }
        try sound.withUnsafeBytes { Data($0) }.write(to: tone)
        try await Tool.ffmpeg.run(["-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "gray", "-s", "\(width)x\(height)", "-r", "24", "-i", frames.path, "-f", "s16le", "-ar", "48000", "-ac", "1", "-i", tone.path, "-c:v", "libx264", "-preset", "ultrafast", "-crf", "4", "-pix_fmt", "yuv420p", "-c:a", "pcm_s16le", clip.path])
        return clip
    }

    @Test(arguments: [Reach.everywhere, .apple, .modern]) func aVideoGetsSmallerAndKeepsItsLook(_ reach: Reach) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = try await clip(), before = try Data(contentsOf: movie).count
        let result = try #require(try await Compressor.compress(movie, .init(reach: reach)) { _ in })
        defer { try? FileManager.default.removeItem(at: result.file) }
        #expect(result.bytes < before / 2)
        #expect(try #require(result.score) >= 93)
        let duration = try await Movie(result.file).duration
        #expect(abs(duration - 3) < 0.2)
        #expect(try await AVURLAsset(url: result.file).loadTracks(withMediaType: .audio).count == 1)
        #expect(await Sides(movie, result.file, .movie, result.spot)?.after.width == 640)
    }

    @Test func aVideoFitsInASize() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try #require(try await Compressor.compress(clip(), .init(limit: 70_000)) { _ in })
        defer { try? FileManager.default.removeItem(at: result.file) }
        #expect(result.bytes <= 70_000 && result.bytes > 30_000)
    }

    @Test func onlyTheContainerChanges() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let small = folder.appending(path: "small.mkv")
        try await Tool.ffmpeg.run(["-v", "error", "-i", clip().path, "-c:v", "libx264", "-crf", "40", "-c:a", "aac_at", "-b:a", "32k", small.path])
        let result = try #require(try await Compressor.compress(small, .init(movie: .h264)) { _ in })
        defer { try? FileManager.default.removeItem(at: result.file) }
        func packets(_ file: URL) async throws -> Data { try await Tool.ffprobe.run(["-v", "error", "-select_streams", "v", "-show_entries", "packet=size", "-of", "csv=p=0", file.path]) }
        #expect(result.file.pathExtension == "mp4" && result.score == 100)
        let before = try await packets(small), after = try await packets(result.file)
        #expect(!before.isEmpty && before == after)
        // Nothing was asked for, and nothing smaller looks the same.
        #expect(try await Compressor.compress(small, .init()) { _ in } == nil)
    }

    @Test(arguments: PictureFormat.allCases) func aPictureTurnsIntoAnyFormat(_ format: PictureFormat) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for step in 0..<30 {
            context.setFillColor(CGColor(red: Double(step) / 30, green: 0.4, blue: 0.7, alpha: 1))
            context.fillEllipse(in: CGRect(x: step * 11, y: step * 7, width: 60, height: 60))
        }
        let file = folder.appending(path: "drawing.tiff"), target = try #require(CGImageDestinationCreateWithURL(file as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(target))
        let result = try #require(try await Compressor.compress(file, .init(picture: format)) { _ in })
        defer { try? FileManager.default.removeItem(at: result.file) }
        let source = try #require(CGImageSourceCreateWithURL(result.file as CFURL, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(CGImageSourceGetType(source) as String? == format.type.identifier && image.width == 400)
        #expect(try #require(result.score) >= 80)
        // Empty corners turn white in JPEG, not black.
        if format == .jpeg { #expect(try #require(PNG.Pixels(image)).bytes[0] > 250) }
    }

    @Test func soundGetsSmaller() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try await clip()
        let wave = folder.appending(path: "tone.wav")
        try await Tool.ffmpeg.run(["-v", "error", "-f", "s16le", "-ar", "48000", "-ac", "1", "-i", folder.appending(path: "tone").path, "-c:a", "pcm_s16le", "-f", "mov", folder.appending(path: "tone.mov").path])
        try FileManager.default.moveItem(at: folder.appending(path: "tone.mov"), to: wave)
        let result = try #require(try await Compressor.compress(wave, .init()) { _ in })
        defer { try? FileManager.default.removeItem(at: result.file) }
        #expect(result.bytes < 60_000 && result.file.pathExtension == "m4a")
    }

    @Test func aPictureWithTransparencyKeepsIt() throws {
        let context = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for step in 0..<150 {
            context.setFillColor(CGColor(red: Double(step) / 150, green: 0.5, blue: 0.2, alpha: Double(step) / 150))
            context.fill(CGRect(x: step, y: 20, width: 1, height: 160))
        }
        let picture = try #require(PNG.Pixels(context.makeImage()!)), data = try #require(PNG.lossless(picture))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let again = try #require(PNG.Pixels(image))
        #expect(again.bytes == picture.bytes)
        #expect(image.colorSpace?.copyICCData() == CGColorSpace(name: CGColorSpace.displayP3)!.copyICCData())
        #expect(!again.isOpaque)
    }
}
