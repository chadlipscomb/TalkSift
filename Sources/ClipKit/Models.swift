import Foundation

/// One recognized word with its position in the recording, in seconds.
public struct Word: Codable, Sendable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// A stretch of the recording attributed to one speaker by the diarizer.
public struct SpeakerSegment: Codable, Sendable, Equatable {
    public var speaker: String
    public var start: Double
    public var end: Double

    public init(speaker: String, start: Double, end: Double) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }
}

/// One speaker turn (or part of a long turn). `id` is the utterance's index in
/// `Project.utterances`, which is what conversations refer to.
public struct Utterance: Codable, Sendable, Identifiable, Equatable {
    public var id: Int
    /// Stable speaker key, "S1", "S2", ... in order of first appearance.
    public var speaker: String
    public var start: Double
    public var end: Double
    public var text: String

    public init(id: Int, speaker: String, start: Double, end: Double, text: String) {
        self.id = id
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
    }
}

/// One speaker talking without another speaker cutting in.
public struct SpeakerTurn: Sendable, Equatable {
    public var speaker: String
    public var start: Double
    public var end: Double

    public init(speaker: String, start: Double, end: Double) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }
}

/// A contiguous run of utterances about one subject.
public struct Conversation: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var title: String
    public var summary: String
    /// Index of the first utterance, inclusive.
    public var first: Int
    /// Index of the last utterance, inclusive.
    public var last: Int
    /// How well it stands on its own, 1 to 10. Only shortlisted clips have one.
    public var score: Int?

    public init(id: UUID = UUID(), title: String, summary: String, first: Int, last: Int, score: Int? = nil) {
        self.id = id
        self.title = title
        self.summary = summary
        self.first = first
        self.last = last
        self.score = score
    }
}

/// One question the user asked about the recording, and the stretches Claude
/// pointed at in answer. The clips are free ranges of the transcript: they can
/// overlap each other and cut across conversations.
public struct Search: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var question: String
    /// Claude's short answer in words.
    public var answer: String
    public var clips: [Conversation]
    /// True for the shortlist: its clips are in order of merit, best first,
    /// instead of the order they happen.
    public var ranked: Bool?

    public init(id: UUID = UUID(), question: String, answer: String, clips: [Conversation], ranked: Bool? = nil) {
        self.id = id
        self.question = question
        self.answer = answer
        self.clips = clips
        self.ranked = ranked
    }

    public var isShortlist: Bool { ranked == true }
    public static let shortlistTitle = "Best standalone clips"
}

/// One file written for a clip.
public struct ExportRecord: Codable, Sendable, Equatable {
    public var path: String
    public var date: Date
    public var vertical: Bool

    public init(path: String, date: Date, vertical: Bool) {
        self.path = path
        self.date = date
        self.vertical = vertical
    }
}

/// Where a clip is on its way to being posted.
public enum ClipStatus: String, Sendable, CaseIterable {
    /// Nothing decided yet.
    case open
    case rejected
    /// Kept, not exported yet.
    case candidate
    case exported
    case posted

    public var label: String {
        switch self {
        case .open: return "Undecided"
        case .rejected: return "Rejected"
        case .candidate: return "Candidate"
        case .exported: return "Exported"
        case .posted: return "Posted"
        }
    }
}

/// How short and how long a conversation may be, in seconds. Zero means no
/// limit on that side.
public struct LengthLimits: Codable, Sendable, Equatable {
    public var shortest: Double
    public var longest: Double

    public init(shortest: Double = 0, longest: Double = 0) {
        self.shortest = max(0, shortest)
        self.longest = max(0, longest)
    }

    public static let none = LengthLimits()
    public static let shortestKey = "minConversationLength"
    public static let longestKey = "maxConversationLength"

    /// The limits chosen in the app (Settings or the opening screen).
    public static var saved: LengthLimits {
        LengthLimits(
            shortest: UserDefaults.standard.double(forKey: shortestKey),
            longest: UserDefaults.standard.double(forKey: longestKey))
    }

    public var isSet: Bool { shortest > 0 || longest > 0 }

    public static let clipShortestKey = "shortlistShortest"
    public static let clipLongestKey = "shortlistLongest"

    /// The length a shortlisted clip should be: 20 to 90 seconds unless the
    /// user chose otherwise.
    public static var savedForClips: LengthLimits {
        let defaults = UserDefaults.standard
        let shortest = defaults.object(forKey: clipShortestKey) == nil ? 20 : defaults.double(forKey: clipShortestKey)
        let longest = defaults.object(forKey: clipLongestKey) == nil ? 90 : defaults.double(forKey: clipLongestKey)
        return LengthLimits(shortest: shortest, longest: longest)
    }
}

public enum ConversationSource: String, Codable, Sendable {
    /// Topic boundaries found by Claude.
    case claude
    /// Fallback split on long pauses, used when Claude is unavailable.
    case pauses
}

/// Everything known about one analyzed recording. This is what gets cached.
public struct Project: Codable, Sendable, Equatable {
    // 2: utterances are sentence-level.
    public static let currentVersion = 2

    public var version: Int = Project.currentVersion
    public var sourcePath: String
    public var duration: Double
    public var utterances: [Utterance]
    public var conversations: [Conversation]
    /// Display names keyed by speaker key ("S1" -> "Dana").
    public var speakerNames: [String: String]
    public var conversationSource: ConversationSource
    /// Why Claude was not used, when `conversationSource` is `.pauses`.
    public var fallbackReason: String?
    /// Questions asked about the recording, newest first.
    public var searches: [Search] = []
    /// Clips the user kept (ticked for export).
    public var kept: Set<UUID> = []
    /// Clips the user turned down in review.
    public var rejected: Set<UUID> = []
    /// Files written for each clip, oldest first.
    public var exports: [UUID: [ExportRecord]] = [:]
    /// When each clip was marked as posted.
    public var posted: [UUID: Date] = [:]
    /// Speaker keys the user marked as fine to show. Nil until someone is
    /// marked, which is what switches the people check on for this recording.
    public var okSpeakers: Set<String>?

    public init(
        sourcePath: String, duration: Double, utterances: [Utterance], conversations: [Conversation],
        speakerNames: [String: String] = [:], conversationSource: ConversationSource, fallbackReason: String? = nil
    ) {
        self.sourcePath = sourcePath
        self.duration = duration
        self.utterances = utterances
        self.conversations = conversations
        self.speakerNames = speakerNames
        self.conversationSource = conversationSource
        self.fallbackReason = fallbackReason
    }

    // Written out so caches saved before `searches` existed still open.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        sourcePath = try c.decode(String.self, forKey: .sourcePath)
        duration = try c.decode(Double.self, forKey: .duration)
        utterances = try c.decode([Utterance].self, forKey: .utterances)
        conversations = try c.decode([Conversation].self, forKey: .conversations)
        speakerNames = try c.decode([String: String].self, forKey: .speakerNames)
        conversationSource = try c.decode(ConversationSource.self, forKey: .conversationSource)
        fallbackReason = try c.decodeIfPresent(String.self, forKey: .fallbackReason)
        searches = try c.decodeIfPresent([Search].self, forKey: .searches) ?? []
        kept = try c.decodeIfPresent(Set<UUID>.self, forKey: .kept) ?? []
        rejected = try c.decodeIfPresent(Set<UUID>.self, forKey: .rejected) ?? []
        exports = try c.decodeIfPresent([UUID: [ExportRecord]].self, forKey: .exports) ?? [:]
        posted = try c.decodeIfPresent([UUID: Date].self, forKey: .posted) ?? [:]
        okSpeakers = try c.decodeIfPresent(Set<String>.self, forKey: .okSpeakers)
    }

    // MARK: Clips and their status

    /// Every conversation and found moment.
    public var allClips: [Conversation] { conversations + searches.flatMap(\.clips) }

    public func isMoment(_ id: UUID) -> Bool {
        searches.contains { $0.clips.contains { $0.id == id } }
    }

    public func status(of id: UUID) -> ClipStatus {
        if posted[id] != nil { return .posted }
        if !(exports[id] ?? []).isEmpty { return .exported }
        if kept.contains(id) { return .candidate }
        if rejected.contains(id) { return .rejected }
        return .open
    }

    /// Another clip, already posted, that covers much of the same lines.
    public func postedTwin(of clip: Conversation) -> Conversation? {
        guard !posted.isEmpty else { return nil }
        return allClips.first { other in
            guard other.id != clip.id, posted[other.id] != nil else { return false }
            let shared = min(clip.last, other.last) - max(clip.first, other.first) + 1
            let smaller = min(clip.last - clip.first, other.last - other.first) + 1
            return shared > 0 && Double(shared) >= 0.5 * Double(smaller)
        }
    }

    /// Drops status kept for clips that no longer exist.
    public mutating func pruneStatus() {
        let alive = Set(allClips.map(\.id))
        kept.formIntersection(alive)
        rejected.formIntersection(alive)
        exports = exports.filter { alive.contains($0.key) }
        posted = posted.filter { alive.contains($0.key) }
    }

    /// Moves a clip's first line by `lines` (negative is earlier). A found
    /// moment simply grows or shrinks. Conversations tile the recording, so
    /// the line changes hands with the conversation before.
    @discardableResult
    public mutating func moveStart(of id: UUID, by lines: Int) -> Bool {
        if let i = conversations.firstIndex(where: { $0.id == id }) {
            guard i > 0 else { return false }
            let target = conversations[i].first + lines
            guard target > conversations[i - 1].first, target <= conversations[i].last else { return false }
            conversations[i].first = target
            conversations[i - 1].last = target - 1
            return true
        }
        for s in searches.indices {
            guard let i = searches[s].clips.firstIndex(where: { $0.id == id }) else { continue }
            let target = searches[s].clips[i].first + lines
            guard target >= 0, target <= searches[s].clips[i].last else { return false }
            searches[s].clips[i].first = target
            return true
        }
        return false
    }

    /// Moves a clip's last line by `lines` (positive is later).
    @discardableResult
    public mutating func moveEnd(of id: UUID, by lines: Int) -> Bool {
        if let i = conversations.firstIndex(where: { $0.id == id }) {
            guard i + 1 < conversations.count else { return false }
            let target = conversations[i].last + lines
            guard target >= conversations[i].first, target < conversations[i + 1].last else { return false }
            conversations[i].last = target
            conversations[i + 1].first = target + 1
            return true
        }
        for s in searches.indices {
            guard let i = searches[s].clips.firstIndex(where: { $0.id == id }) else { continue }
            let target = searches[s].clips[i].last + lines
            guard target >= searches[s].clips[i].first, target < utterances.count else { return false }
            searches[s].clips[i].last = target
            return true
        }
        return false
    }

    /// Seconds each speaker talks in a clip.
    public func talkTime(in clip: Conversation) -> [String: Double] {
        var time: [String: Double] = [:]
        for u in utterances(in: clip) { time[u.speaker, default: 0] += max(0, u.end - u.start) }
        return time
    }

    /// A conversation or a found moment, by id.
    public func clip(_ id: UUID?) -> Conversation? {
        guard let id else { return nil }
        if let conversation = conversations.first(where: { $0.id == id }) { return conversation }
        for search in searches {
            if let clip = search.clips.first(where: { $0.id == id }) { return clip }
        }
        return nil
    }

    /// Who is talking when, across one stretch of the recording. Consecutive
    /// lines from the same speaker are joined into one turn.
    public func turns(in range: ClosedRange<Double>) -> [SpeakerTurn] {
        var turns: [SpeakerTurn] = []
        for u in utterances where u.end > range.lowerBound && u.start < range.upperBound {
            if let last = turns.last, last.speaker == u.speaker {
                turns[turns.count - 1].end = max(last.end, u.end)
            } else {
                turns.append(SpeakerTurn(speaker: u.speaker, start: u.start, end: u.end))
            }
        }
        return turns
    }

    /// Speaker keys in order of first appearance.
    public var speakers: [String] {
        var seen = Set<String>()
        return utterances.compactMap { seen.insert($0.speaker).inserted ? $0.speaker : nil }
    }

    public func displayName(for speaker: String) -> String {
        if let name = speakerNames[speaker], !name.isEmpty { return name }
        if speaker.hasPrefix("S"), let n = Int(speaker.dropFirst()) { return "Speaker \(n)" }
        return speaker
    }

    public func utterances(in conversation: Conversation) -> ArraySlice<Utterance> {
        guard !utterances.isEmpty else { return [] }
        let lo = max(0, min(conversation.first, utterances.count - 1))
        let hi = max(lo, min(conversation.last, utterances.count - 1))
        return utterances[lo...hi]
    }

    public func speakers(in conversation: Conversation) -> [String] {
        var seen = Set<String>()
        return utterances(in: conversation).compactMap { seen.insert($0.speaker).inserted ? $0.speaker : nil }
    }

    /// The part of the recording a conversation covers, in seconds.
    ///
    /// Speech edges get a little breathing room so a clip does not start on the
    /// first phoneme or end on the last one, but never so much that it reaches
    /// into the neighbouring conversation's speech.
    public func timeRange(for conversation: Conversation) -> ClosedRange<Double> {
        let slice = utterances(in: conversation)
        guard let firstU = slice.first, let lastU = slice.last else { return 0...0 }
        let leadIn = 0.3
        let tail = 0.45

        var start = max(0, firstU.start - leadIn)
        if firstU.id > 0 {
            let prev = utterances[firstU.id - 1]
            start = max(start, min(prev.end, firstU.start))
        }
        let speechEnd = slice.map(\.end).max() ?? lastU.end
        var end = min(duration > 0 ? duration : speechEnd + tail, speechEnd + tail)
        if lastU.id + 1 < utterances.count {
            let next = utterances[lastU.id + 1]
            end = min(end, max(next.start, speechEnd))
        }
        if end <= start { end = max(start + 0.1, speechEnd) }
        return start...end
    }

    // MARK: Editing

    /// Splits the conversation containing `utteranceIndex` so that a new
    /// conversation starts at that utterance. Returns the new conversation's id.
    @discardableResult
    public mutating func split(at utteranceIndex: Int) -> UUID? {
        guard let i = conversations.firstIndex(where: { $0.first < utteranceIndex && utteranceIndex <= $0.last })
        else { return nil }
        let original = conversations[i]
        conversations[i].last = utteranceIndex - 1
        let opening = utterances[utteranceIndex].text
        let second = Conversation(
            title: Project.fallbackTitle(from: opening), summary: "", first: utteranceIndex, last: original.last)
        conversations.insert(second, at: i + 1)
        return second.id
    }

    /// Merges the conversation with the one after it, keeping the first one's
    /// identity and title.
    public mutating func mergeWithNext(_ id: UUID) {
        guard let i = conversations.firstIndex(where: { $0.id == id }), i + 1 < conversations.count else { return }
        let next = conversations.remove(at: i + 1)
        conversations[i].last = next.last
        if conversations[i].summary.isEmpty { conversations[i].summary = next.summary }
    }

    public static func fallbackTitle(from text: String) -> String {
        let words = text.split(separator: " ").prefix(7).joined(separator: " ")
        let trimmed = words.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?- "))
        return trimmed.isEmpty ? "Untitled" : trimmed + "…"
    }
}

public enum TimeFormat {
    /// 75 -> "1:15", 3725 -> "1:02:05".
    public static func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// 30 -> "30 seconds", 90 -> "90 seconds", 300 -> "5 minutes".
    public static func spoken(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        if total >= 120, total % 60 == 0 { return "\(total / 60) minutes" }
        if total == 60 { return "1 minute" }
        return "\(total) seconds"
    }

    /// 200 -> "3m 20s", 45 -> "45s", 3700 -> "1h 1m".
    public static func length(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return s > 0 ? "\(m)m \(s)s" : "\(m)m" }
        return "\(s)s"
    }
}
