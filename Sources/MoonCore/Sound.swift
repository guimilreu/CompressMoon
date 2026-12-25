import Foundation

/// Compresses an audio file. There is no good free measure of how sound is heard, so this one goes by
/// rates that listening tests find transparent, and never touches a file that is already near them.
public struct Sound: Sendable {
    private let url: URL
    private let bytes: Int
    public let duration: Double
    private let channels: Int
    private let codec: String

    private struct Info: Decodable {
        struct Stream: Decodable { let codec_type: String; let codec_name: String?; let channels: Int? }
        struct Format: Decodable { let duration: String? }
        let streams: [Stream]
        let format: Format
    }

    public init(_ url: URL) async throws {
        let data = try await Tool.ffprobe.run(["-v", "error", "-show_streams", "-show_format", "-of", "json", url.path])
        guard let info = try? JSONDecoder().decode(Info.self, from: data), let stream = info.streams.first(where: { $0.codec_type == "audio" }),
              let duration = info.format.duration.flatMap(Double.init), duration > 0 else { throw Trouble.unreadable }
        (self.url, self.duration, channels, codec) = (url, duration, min(stream.channels ?? 2, 6), stream.codec_name ?? "")
        bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    }

    /// `nil` when the file is already as small as it gets.
    public func compress(_ look: Look, limit: Int? = nil, step: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        let perChannel = switch look {
        case .identical: 128
        case .same: 80
        case .light: 48
        }
        var rate = perChannel * channels
        if let limit {
            rate = min(rate, Int(Double(limit) * 0.96 * 8 / duration / 1000))
            guard rate >= 24 * channels else { throw tooLong(limit) }
        }
        guard Double(rate) * 125 * duration < Double(bytes) * 0.85 else { return nil }
        let output = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        let duration = duration
        do {
            // The cover stays, when there is one.
            try await Tool.ffmpeg.run(["-v", "error", "-y", "-progress", "pipe:1", "-nostats", "-i", url.path, "-map", "0:a:0", "-map", "0:v?", "-c:v", "copy", "-disposition:v", "attached_pic", "-c:a", "aac_at", "-b:a", "\(rate)k", "-map_metadata", "0", "-movflags", "+faststart", output.path]) { line in
                if line.hasPrefix("out_time_us="), let time = Double(line.dropFirst(12)) { step(min(1, time / 1e6 / duration)) }
            }
            guard abs(try await Sound(output).duration - duration) < max(1, duration * 0.01) else { throw Trouble.failed("The new audio came out cut short.") }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        guard let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize, Double(size) < Double(bytes) * 0.95 else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        return output
    }
}
