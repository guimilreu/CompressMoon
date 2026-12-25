import Foundation

/// The two command line tools that read and write video: inside the app, or installed.
enum Tool: String {
    case ffmpeg, ffprobe

    private var url: URL? {
        let path = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map { URL(filePath: String($0)) } ?? []
        let places = [Bundle.main.resourceURL?.appending(path: "bin")] + path + [URL(filePath: "/opt/homebrew/bin")]
        return places.compactMap { $0?.appending(path: rawValue) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Runs to the end and gives back what was written to the output. Stops at once when the task is cancelled.
    @discardableResult
    func run(_ arguments: [String], line: (@Sendable (String) -> Void)? = nil) async throws -> Data {
        guard let url else { throw Trouble.failed("The video tools are missing. Install the app again.") }
        try Task.checkCancellation()
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = url
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        (process.standardOutput, process.standardError) = (output, errors)
        // Waiting with `waitUntilExit` here can miss the end and never come back.
        let (ended, end) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in end.finish() }
        return try await withTaskCancellationHandler {
            async let said = Self.read(output.fileHandleForReading, line: line)
            async let complaints = Self.read(errors.fileHandleForReading, line: nil)
            do { try process.run() } catch {
                try? output.fileHandleForWriting.close()
                try? errors.fileHandleForWriting.close()
                _ = await (said, complaints)
                throw error
            }
            if Task.isCancelled { process.terminate() }
            let (data, trouble) = await (said, complaints)
            for await _ in ended {}
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else {
                let last = String(decoding: trouble, as: UTF8.self).split(separator: "\n").last.map(String.init)
                throw Trouble.failed(last ?? "The video tools stopped.")
            }
            return data
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private static func read(_ handle: FileHandle, line: (@Sendable (String) -> Void)?) async -> Data {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                var all = Data(), rest = Data()
                while true {
                    let piece = handle.availableData
                    if piece.isEmpty { break }
                    all.append(piece)
                    guard let line else { continue }
                    rest.append(piece)
                    while let end = rest.firstIndex(of: 10) {
                        line(String(decoding: rest[rest.startIndex..<end], as: UTF8.self))
                        rest = Data(rest[(end + 1)...])
                    }
                }
                done.resume(returning: all)
            }
        }
    }
}
