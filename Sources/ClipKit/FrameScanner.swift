import AVFoundation
import CoreVideo
import Foundation
import Vision

/// What a pass over one stretch of the picture found: where the faces are and
/// how much each mouth is moving, and where small on-screen text sits.
///
/// Rectangles are normalized to the frame (0...1) with the origin at the
/// bottom left, which is how both Vision and Core Image count.
struct FrameScan: Sendable {
    struct Face: Sendable, Equatable {
        var rect: CGRect
        /// Faces that stay in the same place share a track number.
        var track: Int
        /// How much the mouth changed since the last sample, beyond what the
        /// rest of the face did. High while the person talks.
        var motion: Double
    }

    struct FaceSample: Sendable, Equatable {
        var time: Double
        var faces: [Face]
    }

    struct Text: Sendable, Equatable {
        var time: Double
        var rect: CGRect
        var string: String
        /// Bright letters on a darker backing, the way call apps draw names.
        var lightOnDark: Bool
        /// The dark plate behind the letters, when its edges can be made out.
        var backing: CGRect?
    }

    /// Frame size in pixels, upright.
    var size: CGSize
    var faceSamples: [FaceSample] = []
    var texts: [Text] = []
    /// Seconds between text samples.
    var textInterval: Double = 1
    /// The horizontal strips of the frame that hold picture, bottom first, as
    /// fractions from the bottom. Between them are flat-coloured rows: the
    /// bars above and below the picture and the gaps between rows of tiles.
    var bands: [ClosedRange<Double>] = [0...1]

    /// From the bottom of the lowest strip to the top of the highest.
    var contentBand: ClosedRange<Double> {
        guard let first = bands.first, let last = bands.last else { return 0...1 }
        return first.lowerBound...last.upperBound
    }

    /// The strip holding a point at height `y`, or the nearest one.
    func band(at y: Double) -> ClosedRange<Double> {
        bands.first { $0.contains(y) }
            ?? bands.min { distance(y, $0) < distance(y, $1) }
            ?? 0...1
    }

    private func distance(_ y: Double, _ band: ClosedRange<Double>) -> Double {
        max(band.lowerBound - y, y - band.upperBound, 0)
    }
}

enum FrameScanner {
    /// Faces are sampled five times a second, which is enough to see a mouth
    /// move; text once a second, because name labels sit still.
    static let faceInterval = 0.2
    static let textInterval = 1.0

    static func scan(
        asset: AVAsset, range: ClosedRange<Double>, faces: Bool, text: Bool,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> FrameScan? {
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty, faces || text else { return nil }

        // A video composition hands back upright frames at a rate of our choosing.
        let composition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        let interval = faces ? faceInterval : textInterval
        composition.frameDuration = CMTime(seconds: interval, preferredTimescale: 600)
        // Otherwise the composition keeps the source's own frame times.
        composition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        let size = composition.renderSize

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
            end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: tracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.videoComposition = composition
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ExportError.cannotExport }

        var scan = FrameScan(size: size)
        scan.textInterval = textInterval
        var tracker = FaceTracker()
        var flatCounts: [Int] = []
        var flatLooks = 0
        let textEvery = max(1, Int((textInterval / interval).rounded()))
        let length = max(0.001, range.upperBound - range.lowerBound)
        var index = 0
        var due = range.lowerBound

        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            // Belt and braces: skip anything that arrives sooner than asked for.
            guard time >= due - 0.01 else { continue }
            due = time + interval
            let wantsText = text && index % textEvery == 0

            let faceRequest = VNDetectFaceRectanglesRequest()
            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.usesLanguageCorrection = false
            textRequest.minimumTextHeight = 0.012
            var requests: [VNRequest] = []
            if faces { requests.append(faceRequest) }
            if wantsText { requests.append(textRequest) }
            try VNImageRequestHandler(cvPixelBuffer: pixels, options: [:]).perform(requests)

            let grid = LumaGrid(pixels)
            if faces {
                let found = (faceRequest.results ?? [])
                    .filter { $0.confidence > 0.5 && $0.boundingBox.height > 0.04 }
                    .map(\.boundingBox)
                scan.faceSamples.append(.init(time: time, faces: tracker.update(found, at: time, grid: grid)))
            }
            if wantsText {
                for observation in textRequest.results ?? [] {
                    guard let best = observation.topCandidates(1).first else { continue }
                    let box = observation.boundingBox
                    scan.texts.append(
                        .init(
                            time: time, rect: box, string: best.string, lightOnDark: grid.isLightOnDark(box),
                            backing: grid.backing(of: box)))
                }
            }
            if index % 10 == 0 {
                let flat = grid.flatRows()
                if flatCounts.isEmpty { flatCounts = [Int](repeating: 0, count: flat.count) }
                if flat.count == flatCounts.count {
                    for (row, isFlat) in flat.enumerated() where isFlat { flatCounts[row] += 1 }
                    flatLooks += 1
                }
            }
            index += 1
            progress(min(1, (time - range.lowerBound) / length))
        }
        if reader.status == .failed { throw reader.error ?? ExportError.cannotExport }
        let bands = Self.bands(flatCounts: flatCounts, looks: flatLooks)
        if !bands.isEmpty { scan.bands = bands }
        progress(1)
        return scan
    }
}

extension FrameScanner {
    /// Turns "how often was each row one flat colour" into strips of picture.
    /// A row counts as a gap when it was flat nearly every time we looked;
    /// slivers under 4% of the height (a stray line) are not strips.
    static func bands(flatCounts: [Int], looks: Int) -> [ClosedRange<Double>] {
        let height = flatCounts.count
        guard height > 0, looks > 0 else { return [] }
        var bands: [ClosedRange<Double>] = []
        var start: Int?
        for row in 0...height {
            let isPicture = row < height && Double(flatCounts[row]) < Double(looks) * 0.8
            if isPicture {
                if start == nil { start = row }
            } else if let from = start {
                if Double(row - from) >= Double(height) * 0.04 {
                    bands.append((Double(from) / Double(height))...(Double(row) / Double(height)))
                }
                start = nil
            }
        }
        return bands
    }
}

/// Follows faces from sample to sample by position, and measures how much
/// each mouth is moving.
struct FaceTracker {
    private struct Track {
        var rect: CGRect
        var time: Double
        var mouth: [Float]
        var upper: [Float]
    }

    private var tracks: [Track] = []

    mutating func update(_ rects: [CGRect], at time: Double, grid: LumaGrid) -> [FrameScan.Face] {
        var taken = Set<Int>()
        var faces: [FrameScan.Face] = []
        // Biggest faces claim their track first.
        for rect in rects.sorted(by: { $0.width * $0.height > $1.width * $1.height }) {
            // Mouth: the lower part of the face box. Upper: brow and eyes,
            // which move with the head but not with speech.
            let mouth = grid.patch(
                CGRect(x: rect.minX + rect.width * 0.25, y: rect.minY + rect.height * 0.05, width: rect.width * 0.5, height: rect.height * 0.35))
            let upper = grid.patch(
                CGRect(x: rect.minX + rect.width * 0.25, y: rect.minY + rect.height * 0.6, width: rect.width * 0.5, height: rect.height * 0.35))

            var best: (index: Int, overlap: Double)?
            for (i, track) in tracks.enumerated() where !taken.contains(i) {
                let overlap = Self.overlap(rect, track.rect)
                if overlap > 0.25, overlap > (best?.overlap ?? 0) { best = (i, overlap) }
            }
            var motion = 0.0
            let id: Int
            if let best {
                id = best.index
                let track = tracks[id]
                if time - track.time < 0.6 {
                    motion = max(0, Self.difference(mouth, track.mouth) - Self.difference(upper, track.upper))
                }
                tracks[id] = Track(rect: rect, time: time, mouth: mouth, upper: upper)
            } else {
                id = tracks.count
                tracks.append(Track(rect: rect, time: time, mouth: mouth, upper: upper))
            }
            taken.insert(id)
            faces.append(.init(rect: rect, track: id, motion: motion))
        }
        return faces
    }

    /// Intersection over union.
    static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
        let shared = a.intersection(b)
        guard !shared.isNull else { return 0 }
        let area = shared.width * shared.height
        return area / (a.width * a.height + b.width * b.height - area)
    }

    static func difference(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var total: Float = 0
        for i in a.indices { total += abs(a[i] - b[i]) }
        return Double(total) / Double(a.count)
    }
}

/// Brightness lookups on one BGRA frame, addressed with normalized,
/// bottom-left rectangles.
struct LumaGrid {
    private let buffer: CVPixelBuffer
    private let width: Int
    private let height: Int

    init(_ buffer: CVPixelBuffer) {
        self.buffer = buffer
        width = CVPixelBufferGetWidth(buffer)
        height = CVPixelBufferGetHeight(buffer)
    }

    private func read<T>(_ body: (_ luma: (_ x: Int, _ y: Int) -> Float) -> T) -> T? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer), width > 0, height > 0 else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        return body { x, y in
            // y counts up from the bottom; rows are stored top first.
            let px = min(max(0, x), width - 1)
            let row = height - 1 - min(max(0, y), height - 1)
            let p = bytes + row * stride + px * 4
            return (0.114 * Float(p[0]) + 0.587 * Float(p[1]) + 0.299 * Float(p[2])) / 255
        }
    }

    /// A small grid of brightness values covering `rect`.
    func patch(_ rect: CGRect, columns: Int = 12, rows: Int = 6) -> [Float] {
        read { luma in
            var values: [Float] = []
            values.reserveCapacity(columns * rows)
            for r in 0..<rows {
                for c in 0..<columns {
                    let x = (rect.minX + rect.width * (Double(c) + 0.5) / Double(columns)) * Double(width)
                    let y = (rect.minY + rect.height * (Double(r) + 0.5) / Double(rows)) * Double(height)
                    values.append(luma(Int(x), Int(y)))
                }
            }
            return values
        } ?? []
    }

    /// True when the box is mostly dark with bright marks in it.
    func isLightOnDark(_ rect: CGRect) -> Bool {
        let values = patch(rect, columns: 32, rows: 8).sorted()
        guard values.count >= 16 else { return false }
        let low = values[values.count / 10]
        let middle = values[values.count / 2]
        let high = values[values.count * 9 / 10]
        return high - low > 0.3 && middle < 0.55
    }

    /// Finds the plate a label's letters sit on by walking outward from the
    /// text until the brightness stops matching the plate's. Returns nil when
    /// no edge turns up, which means the text is on a large dark area instead.
    func backing(of text: CGRect) -> CGRect? {
        read { luma -> CGRect? in
            let x0 = Int(text.minX * Double(width))
            let x1 = Int(text.maxX * Double(width))
            let y0 = Int(text.minY * Double(height))
            let y1 = Int(text.maxY * Double(height))
            let h = max(4, y1 - y0)
            guard x1 > x0 else { return nil }

            // The plate's brightness: the dark end of what is inside the text box.
            var inside: [Float] = []
            for y in stride(from: y0, through: y1, by: 2) {
                for x in stride(from: x0, through: x1, by: 2) { inside.append(luma(x, y)) }
            }
            inside.sort()
            guard !inside.isEmpty else { return nil }
            let plate = inside[inside.count / 10]
            let tolerance: Float = 0.07

            func middle(_ values: [Float]) -> Float { values.sorted()[values.count / 2] }
            func rowOff(_ y: Int) -> Float {
                middle(stride(from: x0, through: x1, by: 2).map { abs(luma($0, y) - plate) })
            }

            let reach = Int(Double(h) * 0.9)
            var bottom = y0
            while bottom > 0, y0 - bottom < reach, rowOff(bottom - 1) < tolerance { bottom -= 1 }
            var top = y1
            while top < height - 1, top - y1 < reach, rowOff(top + 1) < tolerance { top += 1 }
            // Both walks ran out without meeting an edge: not a plate.
            if y0 - bottom >= reach, top - y1 >= reach { return nil }

            func columnOff(_ x: Int) -> Float {
                middle(stride(from: bottom, through: top, by: 1).map { abs(luma(x, $0) - plate) })
            }
            // Leftward the plate may carry a mic icon, so a short run of
            // other colours is stepped over if the plate resumes after it.
            var left = x0
            var misses = 0
            var x = x0 - 1
            while x >= max(0, x0 - Int(Double(h) * 2.6)) {
                if columnOff(x) < tolerance {
                    left = x
                    misses = 0
                } else {
                    misses += 1
                    if misses > Int(Double(h) * 1.3) { break }
                }
                x -= 1
            }
            var right = x1
            while right < width - 1, right - x1 < h, columnOff(right + 1) < tolerance { right += 1 }

            let margin = 2.0
            return CGRect(
                x: (Double(left) - margin) / Double(width), y: (Double(bottom) - margin) / Double(height),
                width: (Double(right - left + 1) + margin * 2) / Double(width),
                height: (Double(top - bottom + 1) + margin * 2) / Double(height))
        } ?? nil
    }

    /// For every row, bottom first: is it one flat colour from edge to edge?
    func flatRows() -> [Bool] {
        read { luma in
            (0..<height).map { y in
                var low: Float = 1
                var high: Float = 0
                for x in stride(from: 0, to: width, by: 4) {
                    let v = luma(x, y)
                    low = min(low, v)
                    high = max(high, v)
                    if high - low > 0.06 { return false }
                }
                return true
            }
        } ?? []
    }
}
