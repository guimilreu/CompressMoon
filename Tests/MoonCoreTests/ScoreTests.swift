import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import MoonCore

@Suite struct ScoreTests {
    private func planes(_ name: String) throws -> Score.Planes {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Fixtures"))
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return try #require(Score.Planes(image))
    }

    /// The pair and the score that the Rust implementation is tested with.
    @Test func matchesTheReference() throws {
        let score = Score.compare(try planes("tank_source"), try planes("tank_distorted"))
        #expect(abs(score - 17.398505) < 0.25, "got \(score)")
    }

    @Test func theSamePictureIsPerfect() throws {
        let tank = try planes("tank_source")
        #expect(Score.compare(tank, tank) == 100)
    }
}
