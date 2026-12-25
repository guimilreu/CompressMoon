import Foundation

/// Compresses a video. A few seconds from different places are encoded and measured until the look is
/// just right, and only then the whole video is encoded, once.
public struct Movie: Sendable {
    public struct Result: Sendable {
        public let file: URL
        /// VMAF, from 0 to 100. Six points are about the smallest change that people notice.
        public let score: Double?
        /// The second that changed the most, among the ones measured.
        public let worst: Double
    }

    public enum Step: Sendable { case measuring(Double), writing(Double) }

    public let duration: Double
    public let width: Int
    public let height: Int
    public let isHDR: Bool
    private let url: URL
    private let bytes: Int
    private let video: Info.Stream
    private let audio: Info.Stream?

    fileprivate struct Info: Decodable, Sendable {
        struct Stream: Decodable, Sendable {
            let index: Int
            let codec_type: String
            let codec_name: String?
            let width, height, channels: Int?
            let bit_rate, color_transfer, pix_fmt, duration, avg_frame_rate: String?
            let disposition: [String: Int]?
        }
        struct Format: Decodable, Sendable { let duration, bit_rate: String? }
        let streams: [Stream]
        let format: Format
    }

    public init(_ url: URL) async throws {
        let data = try await Tool.ffprobe.run(["-v", "error", "-show_streams", "-show_format", "-of", "json", url.path])
        guard let info = try? JSONDecoder().decode(Info.self, from: data),
              let video = info.streams.first(where: { $0.codec_type == "video" && $0.disposition?["attached_pic"] != 1 }),
              let width = video.width, let height = video.height,
              let duration = (info.format.duration ?? video.duration).flatMap(Double.init), duration > 0 else { throw Trouble.unreadable }
        (self.url, self.video, self.width, self.height, self.duration) = (url, video, width, height, duration)
        audio = info.streams.first { $0.codec_type == "audio" }
        isHDR = ["smpte2084", "arib-std-b67"].contains(video.color_transfer ?? "")
        bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    }

    // MARK: Encoders

    struct Encoder: Sendable {
        let name: String
        /// From the best quality to the worst.
        let range: (best: Double, worst: Double)
        let first: Double
        let arguments: @Sendable (Double) -> [String]
    }

    static func encoder(for reach: Reach, isHDR: Bool, isFast: Bool) -> Encoder {
        let tag = ["-tag:v", "hvc1"]
        switch (reach, isFast) {
        case (.everywhere, false) where !isHDR:
            return Encoder(name: "H.264", range: (12, 38), first: 23) { ["-c:v", "libx264", "-preset", "slow", "-crf", String($0), "-pix_fmt", "yuv420p"] }
        case (.everywhere, true) where !isHDR:
            return Encoder(name: "H.264", range: (90, 30), first: 65) { ["-c:v", "h264_videotoolbox", "-q:v", String(Int($0)), "-pix_fmt", "yuv420p"] }
        case (.modern, false):
            return Encoder(name: "AV1", range: (14, 58), first: 32) { ["-c:v", "libsvtav1", "-preset", "6", "-crf", String(Int($0)), "-pix_fmt", "yuv420p10le"] }
        // H.264 has no HDR that players agree on, so those videos stay in HEVC.
        case (_, true):
            return Encoder(name: "HEVC", range: (90, 30), first: 62) { ["-c:v", "hevc_videotoolbox", "-q:v", String(Int($0)), "-profile:v", "main10", "-pix_fmt", "p010le"] + tag }
        case (_, false):
            return Encoder(name: "HEVC", range: (12, 38), first: 24) { ["-c:v", "libx265", "-preset", "medium", "-crf", String($0), "-pix_fmt", "yuv420p10le", "-x265-params", "log-level=error"] + tag }
        }
    }

    // MARK: Compressing

    /// `nil` when nothing smaller keeps the look.
    public func compress(_ look: Look, for reach: Reach, to format: MovieFormat? = nil, isFast: Bool = false, limit: Int? = nil, step: @escaping @Sendable (Step) -> Void) async throws -> Result? {
        let reach = format?.reach ?? reach
        // Already in the format that was asked for: it only changes to get smaller, or is copied to the new file as it is.
        let isThere = format.map { video.codec_name == $0.rawValue } ?? true, mustConvert = !isThere
        if format == .h264, isHDR { throw Trouble.unsupported("An HDR video to H.264") }
        if isThere, format != nil, url.pathExtension.lowercased() != "mp4" {
            if let smaller = try await smaller(look, for: reach, isFast: isFast, limit: limit, mustConvert: false, step: step) { return smaller }
            return try await copy(step: step)
        }
        return try await smaller(look, for: reach, isFast: isFast, limit: limit, mustConvert: mustConvert, step: step)
    }

    /// The same video and sound in an MP4 file, with nothing lost.
    private func copy(step: @escaping @Sendable (Step) -> Void) async throws -> Result {
        let output = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mp4")
        do {
            try await write(["-c:v", "copy"] + (video.codec_name == "hevc" ? ["-tag:v", "hvc1"] : []), to: output, step: step)
            guard abs(try await Movie(output).duration - duration) < max(1, duration * 0.01) else { throw Trouble.failed("The new video came out cut short.") }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        return Result(file: output, score: 100, worst: duration / 2)
    }

    private func smaller(_ look: Look, for reach: Reach, isFast: Bool, limit: Int?, mustConvert: Bool, step: @escaping @Sendable (Step) -> Void) async throws -> Result? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "CompressMoon-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let encoder = Self.encoder(for: reach, isHDR: isHDR, isFast: isFast)
        step(.measuring(0))
        let samples = try await cut(in: folder)
        guard let found = try await search(encoder, look.movieScore, samples, mustConvert, in: folder, step: step) else {
            guard let limit, bytes > limit else { return nil }
            return try await fit(limit, reach, isFast, in: folder, step: step)
        }
        // Clearly over the limit, so writing it would be wasted time.
        if let limit, (found.bytesPerSecond + soundBytesPerSecond) * duration > Double(limit) * 1.1 { return try await fit(limit, reach, isFast, in: folder, step: step) }

        let output = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mp4")
        do {
            try await write(encoder.arguments(found.setting), to: output, step: step)
            // An encoder can stop early and still say that all went well.
            guard abs(try await Movie(output).duration - duration) < max(1, duration * 0.01) else { throw Trouble.failed("The new video came out cut short.") }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        guard let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize, mustConvert || Double(size) < Double(bytes) * 0.95 else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        if let limit, size > limit {
            try? FileManager.default.removeItem(at: output)
            return try await fit(limit, reach, isFast, in: folder, step: step)
        }
        return Result(file: output, score: found.score, worst: found.worst)
    }

    // MARK: Fitting in a size

    /// Spends the whole limit on the video, and makes the picture smaller when there is too little for its size.
    private func fit(_ limit: Int, _ reach: Reach, _ isFast: Bool, in folder: URL, step: @escaping @Sendable (Step) -> Void) async throws -> Result {
        let encoder = Self.encoder(for: reach, isHDR: isHDR, isFast: isFast), base = encoder.arguments(encoder.first)
        // The same encoder, without its quality setting.
        let setting = base.firstIndex(of: "-crf") ?? base.firstIndex(of: "-q:v")!
        let plain = Array(base[..<setting] + base[(setting + 2)...])
        let rates = video.avg_frame_rate?.split(separator: "/").compactMap { Double($0) } ?? [], frames = rates.count == 2 && rates[1] > 0 && rates[0] > 0 ? rates[0] / rates[1] : 30
        let sound = audio == nil ? 0 : min(soundRate, max(48, limit * 8 / Int(duration.rounded(.up)) / 1000 / 8))
        var share = 0.96
        for _ in 0..<4 {
            let rate = Double(limit) * share * 8 / duration - Double(sound) * 1000
            guard rate > 40_000 else { throw tooLong(limit) }
            // How many bits each pixel needs before blocks show up.
            let need = encoder.name == "H.264" ? 0.035 : encoder.name == "HEVC" ? 0.022 : 0.016
            let shrink = min(1, (rate / (Double(width * height) * frames * need)).squareRoot())
            let size = shrink > 0.95 ? [] : ["-vf", "scale=\(Int(Double(width) * shrink / 2) * 2):-2:flags=lanczos"]
            let output = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mp4"), log = folder.appending(path: "passes").path
            func arguments(_ pass: Int) -> [String] {
                let all = plain + size + ["-b:v", String(Int(rate))]
                guard plain.contains("libx265") else { return all + (pass == 0 ? [] : ["-pass", String(pass), "-passlogfile", log]) }
                return pass == 0 ? all : all.map { $0 == "log-level=error" ? "log-level=error:pass=\(pass):stats=\(log)" : $0 }
            }
            do {
                // Knowing the whole video first spends the bits where they are needed.
                let isTwice = plain.contains("libx264") || plain.contains("libx265")
                if isTwice {
                    try await write(arguments(1), to: nil, sound: 0) { if case .writing(let part) = $0 { step(.writing(part * 0.4)) } }
                    try await write(arguments(2), to: output, sound: sound) { if case .writing(let part) = $0 { step(.writing(0.4 + part * 0.6)) } }
                } else { try await write(arguments(0), to: output, sound: sound, step: step) }
                guard abs(try await Movie(output).duration - duration) < max(1, duration * 0.01) else { throw Trouble.failed("The new video came out cut short.") }
            } catch {
                try? FileManager.default.removeItem(at: output)
                throw error
            }
            let written = try URL(filePath: output.path).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? .max
            if written <= limit { return Result(file: output, score: nil, worst: duration / 2) }
            try? FileManager.default.removeItem(at: output)
            share *= Double(limit) / Double(written) * 0.97
        }
        throw tooLong(limit)
    }

    private struct Sample: Sendable { let file: URL, start, length: Double }
    private struct Try: Sendable { let setting, score, worst, bytesPerSecond: Double }

    /// Exact copies of a few moments. A short video is measured whole.
    private func cut(in folder: URL) async throws -> [Sample] {
        let length = width * height > 4_000_000 ? 1.5 : 2.0, count = duration <= length * 4 ? 1 : duration < 60 ? 4 : 6
        var samples: [Sample] = []
        for index in 0..<count {
            let taken = count == 1 ? duration : length
            let start = count == 1 ? 0 : duration * (Double(index) + 0.5) / Double(count) - length / 2
            let file = folder.appending(path: "original\(index).mkv")
            let format = isHDR || video.pix_fmt?.contains("10") == true ? "yuv420p10le" : "yuv420p"
            try await Tool.ffmpeg.run(["-v", "error", "-y", "-ss", String(start), "-t", String(taken), "-i", url.path, "-map", "0:\(video.index)", "-c:v", "ffv1", "-level", "3", "-slices", "16", "-pix_fmt", format, "-fps_mode", "passthrough", file.path])
            samples.append(Sample(file: file, start: start, length: taken))
        }
        return samples
    }

    private func search(_ encoder: Encoder, _ goal: Double, _ samples: [Sample], _ mustConvert: Bool, in folder: URL, step: @escaping @Sendable (Step) -> Void) async throws -> Try? {
        var good: Try?, bad: Try?, setting = encoder.first
        let rounds = 5, limit = mustConvert ? .infinity : Double(bytes) * 0.95 / duration - soundBytesPerSecond
        for round in 0..<rounds {
            let result = try await attempt(encoder, setting, samples, in: folder)
            step(.measuring(Double(round + 1) / Double(rounds)))
            if result.score >= goal {
                good = result
                if result.score - goal < 0.6 { break }
            } else {
                bad = result
                // Too big already, and it would have to grow even more.
                if result.bytesPerSecond > limit { return nil }
            }
            let next: Double
            switch (good, bad) {
            case (let good?, let bad?):
                next = bad.setting + (good.setting - bad.setting) * min(0.9, max(0.1, (goal + 0.2 - bad.score) / max(0.1, good.score - bad.score)))
            case (let good?, nil): next = good.setting + (encoder.range.worst - good.setting) * min(0.6, max(0.15, (good.score - goal) / 25))
            case (nil, let bad?): next = bad.setting + (encoder.range.best - bad.setting) * min(0.7, max(0.25, (goal - bad.score) / 12))
            case (nil, nil): return nil
            }
            let rounded = encoder.name == "AV1" || encoder.range.best > encoder.range.worst ? next.rounded() : (next * 2).rounded() / 2
            if rounded == good?.setting || rounded == bad?.setting { break }
            setting = rounded
        }
        // Some videos cannot reach the goal in this format, and then the closest one is what there is.
        if good == nil, mustConvert { good = try await attempt(encoder, encoder.range.best, samples, in: folder) }
        step(.measuring(1))
        guard let good, good.bytesPerSecond < limit else { return nil }
        return good
    }

    private func attempt(_ encoder: Encoder, _ setting: Double, _ samples: [Sample], in folder: URL) async throws -> Try {
        var total = 0, seconds = 0.0, scores: [Double] = [], worst = (score: Double.infinity, time: 0.0)
        for (index, sample) in samples.enumerated() {
            let file = folder.appending(path: "try\(index).mp4"), log = folder.appending(path: "score\(index).json")
            try await Tool.ffmpeg.run(["-v", "error", "-y", "-i", sample.file.path, "-an"] + encoder.arguments(setting) + ["-fps_mode", "passthrough", file.path])
            total += try URL(filePath: file.path).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            seconds += sample.length
            let model = min(width, height) >= 1440 ? "version=vmaf_4k_v0.6.1" : "version=vmaf_v0.6.1"
            let format = isHDR ? "yuv420p10le" : "yuv420p"
            // Small videos are seen enlarged, so they are measured enlarged.
            let scale = min(width, height) < 1080 ? ",scale=-2:1080:flags=bicubic" : ""
            // Frames are paired by their number. Their times are rounded differently in each file.
            let frame = "settb=1/30,setpts=N,format=\(format)\(scale)"
            try await Tool.ffmpeg.run(["-v", "error", "-i", file.path, "-i", sample.file.path, "-lavfi", "[0:v]\(frame)[a];[1:v]\(frame)[b];[a][b]libvmaf=model=\(model):n_threads=\(ProcessInfo.processInfo.activeProcessorCount):n_subsample=3:log_fmt=json:log_path=\(log.path)", "-f", "null", "-"])
            let report = try JSONDecoder().decode(Report.self, from: Data(contentsOf: log)), frames = max(1, (report.frames.last?.frameNum ?? 0) + 1)
            for frame in report.frames {
                scores.append(frame.metrics.vmaf)
                if frame.metrics.vmaf < worst.score { worst = (frame.metrics.vmaf, sample.start + sample.length * Double(frame.frameNum) / Double(frames)) }
            }
        }
        guard !scores.isEmpty else { throw Trouble.failed("The video could not be measured.") }
        scores.sort()
        // A video is as good as its bad moments: the lowest frames count, not only the average.
        let average = scores.reduce(0, +) / Double(scores.count), low = scores[scores.count / 20]
        return Try(setting: setting, score: min(average, low + 5), worst: worst.time, bytesPerSecond: Double(total) / seconds)
    }

    private struct Report: Decodable {
        struct Frame: Decodable { struct Metrics: Decodable { let vmaf: Double }; let frameNum: Int; let metrics: Metrics }
        let frames: [Frame]
    }

    // MARK: Writing

    private var soundRate: Int { min(audio?.channels ?? 2, 6) * 64 }
    /// Sound that is already small goes over untouched.
    private var keepsSound: Bool { audio?.codec_name == "aac" && (audio?.bit_rate.flatMap(Int.init) ?? .max) <= soundRate * 1250 }
    private var soundBytesPerSecond: Double {
        guard let audio else { return 0 }
        return Double(keepsSound ? audio.bit_rate.flatMap(Int.init) ?? 0 : soundRate * 1000) / 8
    }

    /// With no place to write to, it only looks at the video. `sound` is its rate, when it cannot be the usual one.
    private func write(_ arguments: [String], to output: URL?, sound: Int? = nil, step: @escaping @Sendable (Step) -> Void) async throws {
        var all = ["-v", "error", "-y", "-progress", "pipe:1", "-nostats", "-i", url.path, "-map", "0:\(video.index)"]
        if output != nil, let audio { all += ["-map", "0:\(audio.index)"] + (sound.map { $0 < soundRate } ?? false ? ["-c:a", "aac_at", "-b:a", "\(sound!)k"] : keepsSound ? ["-c:a", "copy"] : ["-c:a", "aac_at", "-b:a", "\(soundRate)k"]) }
        all += arguments + ["-fps_mode", "passthrough"]
        all += output.map { ["-map_metadata", "0", "-movflags", "+faststart+use_metadata_tags", $0.path] } ?? ["-an", "-f", "null", "-"]
        let duration = duration
        try await Tool.ffmpeg.run(all) { line in
            if line.hasPrefix("out_time_us="), let time = Double(line.dropFirst(12)) { step(.writing(min(1, time / 1e6 / duration))) }
        }
    }
}
