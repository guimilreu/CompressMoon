import AppKit
import SwiftUI
import Testing
@testable import CompressMoon

/// The whole app, with a real window and real files.
@Suite(.serialized) struct WindowTests {
    private static let settings = UserDefaults(suiteName: "CompressMoonTests-\(UUID().uuidString)")!
    private static let app: AppDelegate = {
        NSApplication.shared.setActivationPolicy(.regular)
        let app = AppDelegate(shelf: Shelf(settings: settings))
        app.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        app.window.setFrameAutosaveName("")
        app.window.setContentSize(CGSize(width: 1120, height: 800))
        app.window.orderFrontRegardless()
        return app
    }()
    private var shelf: Shelf { Self.app.shelf }

    /// A folder with a drawing of soft shapes, which every format can make smaller.
    private func folder(_ names: [String] = ["Harbor.png"]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "CompressMoonTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, name) in names.enumerated() {
            let context = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            for step in 0..<400 {
                context.setFillColor(CGColor(red: Double(step) / 400, green: 0.4, blue: 1 - Double(step) / 500, alpha: 1))
                context.fill(CGRect(x: 0, y: step, width: 640, height: 1))
            }
            for dot in 0..<60 {
                context.setFillColor(CGColor(red: Double(dot % 7) / 7, green: Double(dot % 5) / 5, blue: Double(dot % 3) / 3, alpha: 0.6))
                context.fillEllipse(in: CGRect(x: (dot * 97 + index * 40) % 600, y: (dot * 61) % 360, width: 20 + dot, height: 20 + dot))
            }
            try #require(NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])).write(to: folder.appending(path: name))
        }
        return folder
    }

    private func finish(_ shelf: Shelf) async throws {
        for _ in 0..<600 where shelf.isWorking { try await Task.sleep(for: .milliseconds(100)) }
        try #require(!shelf.isWorking)
    }

    @Test func aFolderGetsSmallerAndTheOriginalsStay() async throws {
        let folder = try folder(["Harbor.png", "Island.png"])
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("notes".utf8).write(to: folder.appending(path: "notes.txt"))
        let shelf = Shelf(settings: Self.settings)
        shelf.add([folder])
        #expect(shelf.items.count == 2)
        try await finish(shelf)
        for item in shelf.items {
            let done = try #require(item.done)
            #expect(done.bytes < item.bytes && done.file.deletingPathExtension().lastPathComponent.hasSuffix("-small"))
            #expect(FileManager.default.fileExists(atPath: item.url.path) && FileManager.default.fileExists(atPath: done.file.path))
        }
        #expect(shelf.share < 0.9 && shelf.progress == 1)
        // The new files are not made smaller again.
        shelf.clear()
        shelf.add([folder])
        #expect(shelf.items.count == 2)
        shelf.stopAll()
    }

    @Test func anotherLookTakesThePlaceOfTheFirst() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = Shelf(settings: Self.settings)
        shelf.add([folder])
        try await finish(shelf)
        let first = try #require(shelf.items[0].done)
        shelf.redo(shelf.items[0].id, as: .light)
        try await finish(shelf)
        let second = try #require(shelf.items[0].done)
        #expect(second.bytes < first.bytes && shelf.items[0].look == .light)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test func filesOfOthersAreNeverWrittenOver() async throws {
        let folder = try folder(), taken = ["Harbor-small.png", "Harbor-small.jpg"]
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in taken { try Data("mine".utf8).write(to: folder.appending(path: name)) }
        let shelf = Shelf(settings: Self.settings)
        shelf.add([folder.appending(path: "Harbor.png")])
        try await finish(shelf)
        #expect(shelf.items[0].done?.file.lastPathComponent.hasPrefix("Harbor-small 2.") == true)
        for name in taken { #expect(try Data(contentsOf: folder.appending(path: name)) == Data("mine".utf8)) }
    }

    @Test func removingStopsTheWork() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = Shelf(settings: Self.settings)
        shelf.add([folder])
        shelf.remove(shelf.items[0].id)
        try await Task.sleep(for: .seconds(2))
        #expect(shelf.items.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Harbor.png"])
    }

    /// Goes through every screen. With SHOTS=folder it also takes the pictures of the README,
    /// with the files in SHOTS_FILES.
    @Test func everyScreenOpens() async throws {
        let environment = ProcessInfo.processInfo.environment, window = Self.app.window!
        let files = try environment["SHOTS_FILES"].map { URL(filePath: $0) } ?? folder()
        defer { if environment["SHOTS_FILES"] == nil { try? FileManager.default.removeItem(at: files) } }
        func shot(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(1200))
            guard let place = environment["SHOTS"] else { return }
            let tool = Process()
            tool.executableURL = URL(filePath: "/usr/sbin/screencapture")
            tool.arguments = ["-x", "-o", "-l\(window.windowNumber)", "\(place)/\(name).png"]
            try tool.run()
            tool.waitUntilExit()
        }
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        try await shot("welcome")
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        try await shot("welcome-dark")
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        shelf.stage = .settings
        try await shot("settings")
        shelf.add([files])
        #expect(shelf.stage == .moon)
        try await Task.sleep(for: .seconds(2))
        try await shot("working")
        try await finish(shelf)
        try await shot("done")
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        try await shot("done-dark")
        let item = try #require(shelf.items.first { $0.done != nil && $0.kind != .sound })
        shelf.stage = .compare(item.id)
        try await shot("compare")
        shelf.stage = .settings
        try await shot("settings-files")
        shelf.stage = .compare(item.id)
        #expect(shelf.stage == .compare(item.id))
        shelf.clear()
        #expect(shelf.items.isEmpty && shelf.stage == .moon)
    }
}
