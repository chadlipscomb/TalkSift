import AVFoundation
import CoreImage
import Foundation

public enum ExportQuality: String, CaseIterable, Sendable, Identifiable {
    /// Re-encodes the video at the source resolution with the highest-quality
    /// H.264 preset, so the file really starts on the first chosen frame and
    /// plays the same everywhere.
    case high
    /// Copies the original streams untouched. Instant and lossless, but the
    /// file carries the video back to the previous keyframe (Zoom spaces them
    /// seconds apart) and hides it with an edit list. QuickTime, Final Cut and
    /// YouTube honor that; players that do not show a few seconds of earlier
    /// video.
    case original

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .high: return "High quality (exact cuts)"
        case .original: return "Original streams (fastest)"
        }
    }

    var preset: String {
        switch self {
        case .high: return AVAssetExportPresetHighestQuality
        case .original: return AVAssetExportPresetPassthrough
        }
    }
}

/// How a clip is written out.
public struct ExportOptions: Sendable, Equatable {
    public var quality: ExportQuality
    /// Crop to a 9:16 window that follows the face of whoever is talking.
    public var vertical: Bool
    /// Paint out the participant names the call app draws on each tile.
    public var hideNames: Bool

    public init(quality: ExportQuality = .high, vertical: Bool = false, hideNames: Bool = false) {
        self.quality = quality
        self.vertical = vertical
        self.hideNames = hideNames
    }

    var changesPicture: Bool { vertical || hideNames }
}

/// What the picture pass did, for reporting.
public struct ExportSummary: Sendable, Equatable {
    /// Frames in which at least one face was found, out of those looked at.
    public var framesWithFaces = 0
    public var framesScanned = 0
    /// Times the 9:16 window jumps to another face.
    public var cuts = 0
    public var nameLabels = 0
    public var outputSize: CGSize = .zero
}

public enum ExportError: LocalizedError {
    case cannotExport

    public var errorDescription: String? { "This recording cannot be exported in that format." }
}

public enum Exporter {
    /// Writes `range` (seconds) of `asset` to `url` as an .mp4.
    ///
    /// `turns` says who speaks when, which the 9:16 crop uses to decide whose
    /// face to follow. `names` are the speakers' names, which help spot the
    /// labels to hide.
    @discardableResult
    public static func export(
        asset: AVAsset, range: ClosedRange<Double>, to url: URL, options: ExportOptions = ExportOptions(),
        turns: [SpeakerTurn] = [], names: [String] = [], progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> ExportSummary {
        var summary = ExportSummary()
        var effects: FrameEffects?
        // Looking at the picture comes first and takes a share of the bar.
        var scanShare = 0.0
        if options.changesPicture, !(try await asset.loadTracks(withMediaType: .video)).isEmpty {
            scanShare = options.hideNames ? 0.45 : 0.3
            let share = scanShare
            if let scan = try await FrameScanner.scan(
                asset: asset, range: range, faces: options.vertical, text: options.hideNames,
                progress: { progress($0 * share) })
            {
                var built = FrameEffects(size: scan.size)
                if options.hideNames {
                    built.labels = NameLabelFinder.labels(in: scan, knownNames: names)
                    summary.nameLabels = built.labels.count
                }
                if options.vertical {
                    let plan = Reframer.plan(scan: scan, turns: turns, range: range)
                    built.crop = plan
                    summary.cuts = plan.cuts
                    summary.framesScanned = scan.faceSamples.count
                    summary.framesWithFaces = scan.faceSamples.filter { !$0.faces.isEmpty }.count
                }
                summary.outputSize = built.outputSize
                effects = built
            }
        }

        // Changing the picture means encoding it, whatever the quality setting.
        let preset = effects == nil ? options.quality.preset : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ExportError.cannotExport
        }
        let scale: CMTimeScale = 600
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: range.lowerBound, preferredTimescale: scale),
            end: CMTime(seconds: range.upperBound, preferredTimescale: scale))
        session.shouldOptimizeForNetworkUse = true
        if let effects {
            let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
                let frame = effects.apply(to: request.sourceImage, at: request.compositionTime.seconds)
                request.finish(with: frame, context: nil)
            }
            composition.renderSize = effects.outputSize
            session.videoComposition = composition
        } else if options.quality == .high {
            // Without a video composition the "highest quality" preset passes
            // H.264 sources through untouched, which is the edit-list cut that
            // `.original` describes. Rendering through a composition forces a
            // real re-encode.
            session.videoComposition = try await AVVideoComposition.videoComposition(withPropertiesOf: asset)
        }

        let share = scanShare
        let monitor = Task {
            for await state in session.states(updateInterval: 0.25) {
                if case .exporting(let p) = state { progress(share + p.fractionCompleted * (1 - share)) }
            }
        }
        defer { monitor.cancel() }

        try? FileManager.default.removeItem(at: url)
        try await session.export(to: url, as: .mp4)
        progress(1)
        return summary
    }

    /// "03 Pricing for the annual plan.mp4"
    public static func fileName(number: Int, title: String) -> String {
        let illegal = CharacterSet(charactersIn: "/:\\?%*|\"<>\n\r\t")
        var clean = title.components(separatedBy: illegal).joined(separator: " ")
        clean = clean.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if clean.count > 80 { clean = String(clean.prefix(80)).trimmingCharacters(in: .whitespaces) }
        if clean.isEmpty { clean = "Clip" }
        return String(format: "%02d %@.mp4", number, clean)
    }

    /// Avoids overwriting an earlier export by adding " 2", " 3", ...
    public static func uniqueURL(in folder: URL, name: String) -> URL {
        var url = folder.appendingPathComponent(name)
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(stem) \(n).\(ext)")
            n += 1
        }
        return url
    }
}
