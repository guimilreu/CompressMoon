import Foundation
import UniformTypeIdentifiers

/// How close the result has to stay to the original.
public enum Look: String, CaseIterable, Sendable {
    /// Cannot be told apart, even when flipping between the two.
    case identical
    /// No difference side by side. What most files want.
    case same
    /// Small differences if you look for them, for the smallest files.
    case light

    /// On the scale of `Score`.
    var pictureScore: Double {
        switch self {
        case .identical: 90
        case .same: 80
        case .light: 65
        }
    }

    /// On the scale of VMAF.
    var movieScore: Double {
        switch self {
        case .identical: 97
        case .same: 93
        case .light: 86
        }
    }
}

/// Where the result has to open.
public enum Reach: String, CaseIterable, Sendable {
    /// Any device, site or app: JPEG, PNG and H.264.
    case everywhere
    /// Macs, iPhones and iPads of the last years: HEIC, AVIF and HEVC.
    case apple
    /// The newest devices and browsers, for the smallest files: AVIF and AV1.
    case modern
}

/// A format picked by hand. The result always comes in it, also when it is not smaller.
public enum PictureFormat: String, CaseIterable, Sendable {
    case jpeg, png, heic, avif

    var type: UTType {
        switch self {
        case .jpeg: .jpeg
        case .png: .png
        case .heic: .heic
        case .avif: UTType("public.avif")!
        }
    }
}

public enum MovieFormat: String, CaseIterable, Sendable {
    case h264, hevc, av1

    /// The reach that uses the same encoder.
    var reach: Reach {
        switch self {
        case .h264: .everywhere
        case .hevc: .apple
        case .av1: .modern
        }
    }
}

/// What a file must fit in, when there is a limit, such as the one of an email.
func tooLong(_ limit: Int) -> Trouble { .failed("It's too long to fit in \(limit / 1_000_000) MB.") }

public enum Trouble: LocalizedError, Equatable {
    case unreadable
    case unsupported(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable: "This file can't be read."
        case .unsupported(let what): "\(what) can't be compressed yet."
        case .failed(let why): why
        }
    }
}
