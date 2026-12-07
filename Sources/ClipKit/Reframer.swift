import CoreGraphics
import Foundation

/// Where the 9:16 window sits over time. Rectangles are in pixels, origin at
/// the bottom left.
struct CropPlan: Sendable, Equatable {
    struct Key: Sendable, Equatable {
        var time: Double
        var rect: CGRect
        /// The window jumps here instead of gliding from the previous key.
        var cut: Bool
    }

    var keys: [Key]

    var cuts: Int { keys.dropFirst().filter(\.cut).count }

    func rect(at time: Double) -> CGRect {
        guard let first = keys.first else { return .zero }
        // Last key at or before `time`.
        var lo = 0
        var hi = keys.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if keys[mid].time <= time { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return first.rect }
        let a = keys[lo - 1]
        guard lo < keys.count, !keys[lo].cut, keys[lo].time > a.time else { return a.rect }
        let b = keys[lo]
        let t = (time - a.time) / (b.time - a.time)
        return CGRect(
            x: a.rect.minX + (b.rect.minX - a.rect.minX) * t, y: a.rect.minY + (b.rect.minY - a.rect.minY) * t,
            width: a.rect.width + (b.rect.width - a.rect.width) * t,
            height: a.rect.height + (b.rect.height - a.rect.height) * t)
    }
}

/// Plans a pan-and-scan crop that keeps the person talking in the window.
///
/// The transcript says who is speaking when; the frame scan says where the
/// faces are and whose mouth is moving. Over the clip each speaker is matched
/// to the face that moves while they talk. The window then holds on one face
/// per speaker turn, drifts with it if the person moves, and cuts when the
/// speaker changes.
enum Reframer {
    /// Width over height of the window.
    static let aspect = 9.0 / 16.0

    static func plan(scan: FrameScan, turns: [SpeakerTurn], range: ClosedRange<Double>) -> CropPlan {
        let samples = scan.faceSamples
        let frame = scan.size
        guard frame.width > 0, frame.height > 0 else { return CropPlan(keys: []) }
        let band = scan.contentBand
        let resting = CropPlan(keys: [.init(time: range.lowerBound, rect: centered(frame: frame, band: band), cut: false)])
        guard samples.contains(where: { !$0.faces.isEmpty }) else { return resting }

        // Each turn owns the time up to the next one, so the window stays put
        // through the pause after someone finishes.
        var spans = turns.filter { $0.end > range.lowerBound && $0.start < range.upperBound }
        if spans.isEmpty { spans = [SpeakerTurn(speaker: "", start: range.lowerBound, end: range.upperBound)] }
        let speech = spans
        for i in spans.indices {
            spans[i].start = i == 0 ? range.lowerBound : speech[i].start
            spans[i].end = i + 1 < spans.count ? speech[i + 1].start : range.upperBound
        }
        func span(at time: Double) -> Int {
            spans.lastIndex { $0.start <= time } ?? 0
        }

        // Votes: mouth movement seen on each face while each speaker talks.
        var votes: [String: [Int: Double]] = [:]
        var local = [[Int: Double]](repeating: [:], count: spans.count)
        var seen = [[Int: Int]](repeating: [:], count: spans.count)
        var area: [Int: Double] = [:]
        for sample in samples {
            let i = span(at: sample.time)
            let talking = speech[i].start - 0.2 <= sample.time && sample.time <= speech[i].end + 0.2
            for face in sample.faces {
                seen[i][face.track, default: 0] += 1
                area[face.track] = max(area[face.track] ?? 0, face.rect.width * face.rect.height)
                guard talking else { continue }
                votes[spans[i].speaker, default: [:]][face.track, default: 0] += face.motion
                local[i][face.track, default: 0] += face.motion
            }
        }

        // The face each turn looks at.
        var subjects = [Int?](repeating: nil, count: spans.count)
        var previous: Int?
        for i in spans.indices {
            let present = seen[i].filter { $0.value >= 2 }.map(\.key)
            defer { if let subject = subjects[i] { previous = subject } }
            guard !present.isEmpty else { continue }
            let length = speech[i].end - speech[i].start
            if length < 1.2, let previous, present.contains(previous) {
                // "Mm-hm" is not worth a cut.
                subjects[i] = previous
                continue
            }
            let everywhere = votes[spans[i].speaker] ?? [:]
            let overall = present.reduce(0) { $0 + (everywhere[$1] ?? 0) }
            let here = present.reduce(0) { $0 + (local[i][$1] ?? 0) }
            let weight = min(1, length / 4)
            var best: (track: Int, score: Double)?
            for track in present {
                var score = 0.0
                if overall > 0 { score += (everywhere[track] ?? 0) / overall }
                if here > 0 { score += weight * (local[i][track] ?? 0) / here }
                if score > (best?.score ?? 0) { best = (track, score) }
            }
            if let best {
                subjects[i] = best.track
            } else if let previous, present.contains(previous) {
                subjects[i] = previous
            } else {
                // Nobody's mouth moved: take the biggest face.
                subjects[i] = present.max { (area[$0] ?? 0) < (area[$1] ?? 0) }
            }
        }

        // Runs of turns on the same face become one steady shot.
        var keys: [CropPlan.Key] = []
        var i = 0
        while i < spans.count {
            guard let subject = subjects[i] else {
                i += 1
                continue
            }
            var j = i
            while j + 1 < spans.count, subjects[j + 1] == nil || subjects[j + 1] == subject { j += 1 }
            let from = spans[i].start
            let to = spans[j].end
            let shot = samples.filter { $0.time >= from - 0.001 && $0.time < to }
            keys += shotKeys(subject: subject, samples: shot, start: from, scan: scan, first: keys.isEmpty)
            i = j + 1
        }
        return keys.isEmpty ? resting : CropPlan(keys: keys)
    }

    /// Keys for one shot: a fixed zoom on one face, following it only when it
    /// moves far enough to matter.
    private static func shotKeys(
        subject: Int, samples: [FrameScan.FaceSample], start: Double, scan: FrameScan, first: Bool
    ) -> [CropPlan.Key] {
        let W = scan.size.width
        let H = scan.size.height
        let faces = samples.compactMap { sample in sample.faces.first { $0.track == subject }.map { (sample.time, $0.rect) } }
        guard !faces.isEmpty else { return [] }
        let faceHeight = median(faces.map { $0.1.height }) * H
        let faceY = median(faces.map { $0.1.midY }) * H

        // In a grid of tiles the rows are separated by flat gaps, which the
        // scan found. The window stays inside this face's row so it does not
        // show slices of the people above and below.
        let strip = scan.band(at: faceY / H)
        // A hair inside the strip, to leave out the outline call apps draw
        // around the active speaker's tile.
        let trim = scan.bands.count > 1 ? (strip.upperBound - strip.lowerBound) * H * 0.015 : 0
        var floorY = strip.lowerBound * H + trim
        var ceilingY = strip.upperBound * H - trim
        if scan.bands.count == 1 {
            // No gaps to go by (tiles that touch). If other faces sit above
            // or below, fall back to the spacing between the rows of faces.
            var rows: [Double] = [faceY]
            for sample in samples {
                for face in sample.faces where face.track != subject {
                    let y = face.rect.midY * H
                    if !rows.contains(where: { abs($0 - y) < faceHeight * 0.6 }) { rows.append(y) }
                }
            }
            rows.sort()
            if rows.count > 1 {
                let pitch = median(zip(rows.dropFirst(), rows).map { $0 - $1 })
                floorY = max(floorY, faceY - pitch * 0.48)
                ceilingY = min(ceilingY, faceY + pitch * 0.48)
            }
        }

        // Head and shoulders, without enlarging the picture more than threefold.
        var height = min(max(faceHeight * 3, H / 3), max(1, ceilingY - floorY))
        var width = height * aspect
        if width > W {
            width = W
            height = min(H, width / aspect)
        }

        func rect(_ cx: Double, _ cy: Double) -> CGRect {
            let x = min(max(0, cx - width / 2), W - width)
            // The face sits a little above the middle of the window.
            let lowest = floorY
            let highest = max(lowest, ceilingY - height)
            let y = min(max(lowest, cy - height * 0.55), highest)
            return CGRect(x: x, y: min(max(0, y), H - height), width: width, height: height)
        }

        let opening = faces.prefix(5)
        var cx = median(opening.map { $0.1.midX }) * W
        var cy = median(opening.map { $0.1.midY }) * H
        var keys: [CropPlan.Key] = [.init(time: start, rect: rect(cx, cy), cut: !first)]
        var moving = false
        for (time, face) in faces {
            let dx = face.midX * W - cx
            let dy = face.midY * H - cy
            let distance = max(abs(dx) / width, abs(dy) / height)
            if !moving, distance > 0.1 { moving = true }
            if moving {
                cx += dx * 0.35
                cy += dy * 0.35
                if distance < 0.02 { moving = false }
            }
            if time > start { keys.append(.init(time: time, rect: rect(cx, cy), cut: false)) }
        }
        return keys
    }

    /// With no face to go on: the middle of the picture, as tall as it is.
    static func centered(frame: CGSize, band: ClosedRange<Double>) -> CGRect {
        var height = (band.upperBound - band.lowerBound) * frame.height
        var width = height * aspect
        if width > frame.width {
            width = frame.width
            height = min(frame.height, width / aspect)
        }
        let middle = (band.lowerBound + band.upperBound) / 2 * frame.height
        return CGRect(
            x: (frame.width - width) / 2, y: min(max(0, middle - height / 2), frame.height - height), width: width,
            height: height)
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}

/// A participant name drawn on the picture, and when it is on screen.
struct NameLabel: Sendable, Equatable {
    /// Pixels, origin at the bottom left, padded to cover the label's backing.
    var rect: CGRect
    var from: Double
    var to: Double
}

/// Picks the name labels out of all the text seen on screen.
///
/// Call apps draw each person's name in a corner of their tile: a few small
/// bright words on a dark backing that stay put. Captions, slides and chat
/// are longer, darker on light, or gone a second later.
enum NameLabelFinder {
    static func labels(in scan: FrameScan, knownNames: [String] = []) -> [NameLabel] {
        let known = knownNames.map { $0.lowercased() }.filter { $0.count >= 3 }
        struct Track {
            /// Where the letters are; sightings are matched on this.
            var text: CGRect
            /// What gets painted out.
            var cover: CGRect
            var first: Double
            var last: Double
            var hits: Int
            var named: Bool
        }
        var tracks: [Track] = []
        let times = Set(scan.texts.map(\.time))

        for text in scan.texts.sorted(by: { $0.time < $1.time }) {
            let string = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let words = string.split(separator: " ").count
            let lower = string.lowercased()
            let named = known.contains { lower.contains($0) }
            let small = text.rect.height <= 0.07 && text.rect.width <= 0.4
            let short = (2...32).contains(string.count) && words <= 4
            guard small, named || (short && text.lightOnDark) else { continue }

            // The plate behind the letters when the scan could trace it;
            // otherwise a guess with room for padding and a mic icon.
            let h = text.rect.height
            let cover =
                text.backing
                ?? CGRect(
                    x: text.rect.minX - h * 2.2, y: text.rect.minY - h * 0.5, width: text.rect.width + h * 2.9,
                    height: h * 2.25)

            if let i = tracks.firstIndex(where: { FaceTracker.overlap($0.text, text.rect) > 0.3 }) {
                tracks[i].text = tracks[i].text.union(text.rect)
                tracks[i].cover = tracks[i].cover.union(cover)
                tracks[i].last = text.time
                tracks[i].hits += 1
                tracks[i].named = tracks[i].named || named
            } else {
                tracks.append(Track(text: text.rect, cover: cover, first: text.time, last: text.time, hits: 1, named: named))
            }
        }

        // One sighting could be a caption flashing by; a label is there again
        // on the next look. Clips too short for a second look keep everything.
        let needed = times.count >= 3 ? 2 : 1
        return tracks.filter { $0.named || $0.hits >= needed }.map { track in
            let pixels = CGRect(
                x: track.cover.minX * scan.size.width, y: track.cover.minY * scan.size.height,
                width: track.cover.width * scan.size.width, height: track.cover.height * scan.size.height
            ).intersection(CGRect(origin: .zero, size: scan.size))
            return NameLabel(rect: pixels, from: track.first - scan.textInterval, to: track.last + scan.textInterval)
        }.filter { !$0.rect.isEmpty }
    }
}
