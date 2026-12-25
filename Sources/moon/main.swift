import Foundation
import MoonCore

// moon [--look identical|same|light] [--reach everywhere|apple|modern] [--to jpeg|png|heic|avif|h264|hevc|av1] [--fast] [--fit megabytes] [--out folder] file...
var options = Compressor.Options(), folder: URL?, files: [URL] = []
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    switch argument {
    case "--look": options.look = arguments.popFirst().flatMap(Look.init) ?? options.look
    case "--reach": options.reach = arguments.popFirst().flatMap(Reach.init) ?? options.reach
    case "--fast": options.isFast = true
    case "--to":
        let format = arguments.popFirst() ?? ""
        if let picture = PictureFormat(rawValue: format) { options.picture = picture } else if let movie = MovieFormat(rawValue: format) { options.movie = movie }
    case "--fit": options.limit = arguments.popFirst().flatMap(Double.init).map { Int($0 * 1e6) }
    case "--out": folder = arguments.popFirst().map { URL(filePath: $0) }
    default: files.append(URL(filePath: argument))
    }
}
for file in files {
    let start = Date(), name = file.lastPathComponent
    do {
        let before = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard let result = try await Compressor.compress(file, options, progress: { _ in }) else { print("\(name)\t\(before)\talready small\t\(String(format: "%.1fs", -start.timeIntervalSinceNow))"); continue }
        print("\(name)\t\(before)\t\(result.bytes)\t\(result.file.pathExtension)\t\(result.score.map { String(format: "%.1f", $0) } ?? "-")\t\(String(format: "%.1fs", -start.timeIntervalSinceNow))")
        if let folder {
            let place = folder.appending(path: file.deletingPathExtension().lastPathComponent).appendingPathExtension(result.file.pathExtension)
            try? FileManager.default.removeItem(at: place)
            try FileManager.default.moveItem(at: result.file, to: place)
        } else { try FileManager.default.removeItem(at: result.file) }
    } catch { print("\(name)\t\(error.localizedDescription)") }
}
