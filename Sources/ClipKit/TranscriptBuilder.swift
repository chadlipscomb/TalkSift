import Foundation

/// Combines recognized words with diarizer speaker segments into utterances.
public enum TranscriptBuilder {
    public struct Options: Sendable {
        /// A silence this long inside one speaker's turn starts a new utterance.
        public var pauseBreak: Double = 1.2
        /// Each sentence becomes its own utterance once it is at least this long
        /// (or has `sentenceMinWords` words), so the transcript can follow the
        /// video sentence by sentence and a click lands close to what was read.
        /// Shorter sentences ("Yeah. Okay.") stay attached to what follows.
        public var sentenceMinDuration: Double = 2.0
        public var sentenceMinWords: Int = 6
        /// Unpunctuated speech is broken at this length regardless.
        public var hardMaxDuration: Double = 30
        /// A word with no overlapping speaker segment takes the nearest segment
        /// within this many seconds, else the previous word's speaker.
        public var nearestWindow: Double = 1.5

        public init() {}
    }

    public static func build(
        words: [Word], segments: [SpeakerSegment], options: Options = Options()
    ) -> [Utterance] {
        let words = words.filter { !$0.text.isEmpty }.sorted { $0.start < $1.start }
        guard !words.isEmpty else { return [] }
        let rawSpeakers = snapToSentences(
            words: words, speakers: assignSpeakers(words: words, segments: segments, options: options))

        // Rename diarizer ids to S1, S2, ... by first appearance.
        var keyFor: [String: String] = [:]
        func key(_ raw: String) -> String {
            if let k = keyFor[raw] { return k }
            let k = "S\(keyFor.count + 1)"
            keyFor[raw] = k
            return k
        }

        var utterances: [Utterance] = []
        var current: (speaker: String, start: Double, end: Double, words: [String])?

        func flush() {
            guard let c = current else { return }
            utterances.append(
                Utterance(
                    id: utterances.count, speaker: c.speaker, start: c.start, end: c.end,
                    text: c.words.joined(separator: " ")))
            current = nil
        }

        for (word, raw) in zip(words, rawSpeakers) {
            let speaker = key(raw)
            if let c = current {
                let pause = word.start - c.end
                let endsSentence = c.words.last.map { $0.hasSuffix(".") || $0.hasSuffix("?") || $0.hasSuffix("!") } ?? false
                let length = c.end - c.start
                let sentenceDone =
                    endsSentence && (length >= options.sentenceMinDuration || c.words.count >= options.sentenceMinWords)
                if speaker != c.speaker || pause >= options.pauseBreak || sentenceDone || length >= options.hardMaxDuration {
                    flush()
                }
            }
            if current == nil {
                current = (speaker, word.start, word.end, [word.text])
            } else {
                current!.end = max(current!.end, word.end)
                current!.words.append(word.text)
            }
        }
        flush()
        return utterances
    }

    /// Diarizer boundaries are only accurate to a few hundred milliseconds, so a
    /// speaker change often lands a word or two away from where the sentence
    /// actually changes hands ("...start us off? I | can go."). When a change
    /// falls mid-sentence within two words and a second of a sentence boundary,
    /// move it to that boundary.
    static func snapToSentences(words: [Word], speakers: [String]) -> [String] {
        var speakers = speakers
        let maxShift = 2
        let maxDuration = 1.0
        func endsSentence(_ i: Int) -> Bool {
            let t = words[i].text
            return t.hasSuffix(".") || t.hasSuffix("?") || t.hasSuffix("!")
        }

        var p = 1
        while p < words.count {
            defer { p += 1 }
            guard speakers[p] != speakers[p - 1], !endsSentence(p - 1) else { continue }
            let before = speakers[p - 1]
            let after = speakers[p]
            for shift in 1...maxShift {
                // Sentence started `shift` words earlier: those words belong to the new speaker.
                let back = p - shift
                if back >= 1, endsSentence(back - 1), speakers[back..<p].allSatisfy({ $0 == before }),
                    words[p - 1].end - words[back].start <= maxDuration
                {
                    for i in back..<p { speakers[i] = after }
                    break
                }
                // Sentence ends `shift` words later: those words belong to the old speaker.
                let forward = p + shift
                if forward <= words.count, endsSentence(forward - 1), speakers[p..<forward].allSatisfy({ $0 == after }),
                    words[forward - 1].end - words[p].start <= maxDuration
                {
                    for i in p..<forward { speakers[i] = before }
                    break
                }
            }
        }
        return speakers
    }

    /// Returns one raw diarizer speaker id per word.
    static func assignSpeakers(words: [Word], segments: [SpeakerSegment], options: Options) -> [String] {
        let segments = segments.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        guard !segments.isEmpty else { return Array(repeating: "spk", count: words.count) }

        var result: [String] = []
        result.reserveCapacity(words.count)
        var lo = 0
        var previous: String?

        for word in words {
            // Segments are sorted by start, so everything before `lo` that ended
            // well before this word can never match a later word either.
            while lo < segments.count - 1 && segments[lo].end < word.start - options.nearestWindow { lo += 1 }

            var bestOverlap = 0.0
            var bestSpeaker: String?
            var nearestGap = Double.infinity
            var nearestSpeaker: String?

            var i = lo
            while i < segments.count && segments[i].start <= word.end + options.nearestWindow {
                let seg = segments[i]
                let overlap = min(seg.end, word.end) - max(seg.start, word.start)
                if overlap > bestOverlap {
                    bestOverlap = overlap
                    bestSpeaker = seg.speaker
                }
                let gap = max(0, max(seg.start - word.end, word.start - seg.end))
                if gap < nearestGap {
                    nearestGap = gap
                    nearestSpeaker = seg.speaker
                }
                i += 1
            }

            let speaker: String
            if let s = bestSpeaker {
                speaker = s
            } else if let s = nearestSpeaker, nearestGap <= options.nearestWindow {
                speaker = s
            } else {
                speaker = previous ?? segments[min(lo, segments.count - 1)].speaker
            }
            result.append(speaker)
            previous = speaker
        }
        return result
    }
}
