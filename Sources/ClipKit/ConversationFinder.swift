import Foundation

/// Divides a transcript into conversations.
public enum ConversationFinder {
    public struct Result: Codable, Sendable, Equatable {
        public var conversations: [Conversation]
        /// Real names Claude could read off the transcript, keyed by speaker key.
        public var speakerNames: [String: String]

        public init(conversations: [Conversation], speakerNames: [String: String]) {
            self.conversations = conversations
            self.speakerNames = speakerNames
        }
    }

    public enum FinderError: LocalizedError {
        case noConversations

        public var errorDescription: String? { "Claude did not return any conversations." }
    }

    static let system = """
        You are helping someone cut a long video call or stream recording into clips. They will see your list of \
        conversations, click through them, and export the ones they want as standalone videos.

        The transcript is one line per utterance: [index] time speaker: text. Speakers are labelled S1, S2, ... by an \
        automatic diarizer that sometimes mislabels a line, and the transcription sometimes mishears words.

        Divide the whole recording into conversations. A conversation is a continuous stretch about one subject (a \
        question and its answer, a story, an agenda item, a demo, a tangent) that would make sense to someone who \
        watched only that stretch. Put each boundary where the subject actually changes, at the utterance that opens \
        the new subject, so a clip starts cleanly instead of on the tail of the previous topic. Most conversations \
        run from under a minute to several minutes. Prefer splitting a long stretch into its distinct sub-topics over \
        one catch-all entry, but do not split a single continuous thought. Greetings, technical setup and sign-offs \
        are conversations of their own, so they are easy to skip.

        Every utterance belongs to exactly one conversation: each one runs from its start index up to the next \
        conversation's start, and the first starts at index 0.

        For each conversation give:
        - start: the index of its first utterance
        - title: a specific label of a few words that tells this conversation apart from the others in the list \
        (what was asked, decided or told), not a generic one like "Discussion"
        - summary: one sentence on what is said, naming who says it when that matters

        Also list every speaker label. Set name to the person's real name only when the transcript makes it clear \
        (they are addressed by name or introduce themselves); otherwise leave name as an empty string.
        """

    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "speakers": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": ["id": ["type": "string"], "name": ["type": "string"]],
                    "required": ["id", "name"],
                    "additionalProperties": false,
                ],
            ],
            "conversations": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "start": ["type": "integer"],
                        "title": ["type": "string"],
                        "summary": ["type": "string"],
                    ],
                    "required": ["start", "title", "summary"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["speakers", "conversations"],
        "additionalProperties": false,
    ]

    public static func find(
        utterances: [Utterance], client: ClaudeClient, limits: LengthLimits = .none
    ) async throws -> Result {
        let data = try await client.json(system: system(for: limits), user: render(utterances), schema: schema)
        var result = try parse(data, utterances: utterances)
        result.conversations = enforce(limits, on: result.conversations, utterances: utterances)
        return result
    }

    /// The prompt, with the user's length range added when they set one.
    static func system(for limits: LengthLimits) -> String {
        let shortest = TimeFormat.spoken(limits.shortest)
        let longest = TimeFormat.spoken(limits.longest)
        let range: String
        switch (limits.shortest > 0, limits.longest > 0) {
        case (true, true): range = "at least \(shortest) and at most \(longest)"
        case (true, false): range = "at least \(shortest)"
        case (false, true): range = "at most \(longest)"
        case (false, false): return system
        }
        return system + """


            The user has set a length range for this recording: every conversation should run \(range). This \
            overrides the usual lengths above. Fold anything shorter into the neighbouring conversation it belongs \
            with, and divide anything longer at its clearest shift in subject, even when that shift is a small one.
            """
    }

    static func render(_ utterances: [Utterance], names: [String: String] = [:]) -> String {
        utterances.map { u in
            let name = names[u.speaker].flatMap { $0.isEmpty ? nil : "\(u.speaker) (\($0))" } ?? u.speaker
            return "[\(u.id)] \(TimeFormat.clock(u.start)) \(name): \(u.text)"
        }.joined(separator: "\n")
    }

    private struct Wire: Decodable {
        struct Speaker: Decodable {
            var id: String
            var name: String
        }
        struct Entry: Decodable {
            var start: Int
            var title: String
            var summary: String
        }
        var speakers: [Speaker]
        var conversations: [Entry]
    }

    /// Turns the model's answer into a clean partition of the transcript. The
    /// answer only carries start indexes, so the result always covers every
    /// utterance exactly once, whatever the model returned.
    static func parse(_ data: Data, utterances: [Utterance]) throws -> Result {
        let wire = try JSONDecoder().decode(Wire.self, from: data)
        let count = utterances.count
        guard count > 0 else { return Result(conversations: [], speakerNames: [:]) }

        var seen = Set<Int>()
        var entries = wire.conversations
            .filter { (0..<count).contains($0.start) && seen.insert($0.start).inserted }
            .sorted { $0.start < $1.start }
        guard !entries.isEmpty else { throw FinderError.noConversations }
        entries[0].start = 0

        var conversations: [Conversation] = []
        for (i, entry) in entries.enumerated() {
            let last = i + 1 < entries.count ? entries[i + 1].start - 1 : count - 1
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            conversations.append(
                Conversation(
                    title: title.isEmpty ? Project.fallbackTitle(from: utterances[entry.start].text) : title,
                    summary: entry.summary.trimmingCharacters(in: .whitespacesAndNewlines),
                    first: entry.start, last: last))
        }

        let known = Set(utterances.map(\.speaker))
        var names: [String: String] = [:]
        for speaker in wire.speakers where known.contains(speaker.id) {
            let name = speaker.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { names[speaker.id] = name }
        }
        return Result(conversations: conversations, speakerNames: names)
    }

    // MARK: Length limits

    /// Makes a partition respect the user's length range whatever the model
    /// returned: conversations that are too short are folded into a neighbour,
    /// and ones that are too long are divided at their longest pauses.
    public static func enforce(
        _ limits: LengthLimits, on conversations: [Conversation], utterances: [Utterance]
    ) -> [Conversation] {
        guard limits.isSet, !utterances.isEmpty else { return conversations }
        func length(_ c: Conversation) -> Double { utterances[c.last].end - utterances[c.first].start }
        var list = conversations

        if limits.shortest > 0 {
            while list.count > 1 {
                // Shortest first, so a run of fragments builds up evenly.
                guard let i = list.indices.filter({ length(list[$0]) < limits.shortest }).min(by: { length(list[$0]) < length(list[$1]) })
                else { break }
                let into: Int
                if i == 0 {
                    into = 1
                } else if i == list.count - 1 {
                    into = i - 1
                } else {
                    into = length(list[i - 1]) <= length(list[i + 1]) ? i - 1 : i + 1
                }
                let a = min(i, into)
                let b = max(i, into)
                // The longer half is what the merged stretch is mostly about.
                var merged = length(list[a]) >= length(list[b]) ? list[a] : list[b]
                merged.first = list[a].first
                merged.last = list[b].last
                list.replaceSubrange(a...b, with: [merged])
            }
        }

        if limits.longest > 0 {
            list = list.flatMap { c in
                length(c) > limits.longest
                    ? divide(c, longest: limits.longest, shortest: limits.shortest, utterances: utterances) : [c]
            }
        }
        return list
    }

    /// Cuts one conversation into pieces no longer than `longest`, each cut at
    /// the longest pause near an even division, without leaving a piece under
    /// `shortest` where that can be helped.
    static func divide(
        _ conversation: Conversation, longest: Double, shortest: Double = 0, utterances: [Utterance]
    ) -> [Conversation] {
        let start = utterances[conversation.first].start
        let total = utterances[conversation.last].end - start
        // Aim a little under the limit so each cut has room to find a pause.
        let parts = Int((total / (longest * 0.85)).rounded(.up))
        guard parts > 1, conversation.last > conversation.first else { return [conversation] }
        let ideal = total / Double(parts)
        let slack = max(0, longest - ideal) / 2

        let end = utterances[conversation.last].end
        var cuts: [Int] = []  // index of the utterance that opens each later piece
        var floor = conversation.first + 1
        var pieceStart = start
        for k in 1..<parts {
            guard floor <= conversation.last else { break }
            let target = start + ideal * Double(k)
            // A cut is no good if it leaves this piece, or the room for the
            // pieces still to come, under the minimum.
            let roomy = (floor...conversation.last).filter {
                utterances[$0 - 1].end - pieceStart >= shortest
                    && end - utterances[$0].start >= shortest * Double(parts - k)
            }
            let candidates = roomy.isEmpty ? Array(floor...conversation.last) : roomy
            let inWindow = candidates.filter { abs(utterances[$0].start - target) <= slack }
            let pick: Int
            if let best = inWindow.max(by: { gap(before: $0, utterances) < gap(before: $1, utterances) }) {
                pick = best
            } else {
                pick = candidates.min { abs(utterances[$0].start - target) < abs(utterances[$1].start - target) }!
            }
            cuts.append(pick)
            floor = pick + 1
            pieceStart = utterances[pick].start
        }
        guard !cuts.isEmpty else { return [conversation] }

        let starts = [conversation.first] + cuts
        return starts.enumerated().map { n, first in
            Conversation(
                id: n == 0 ? conversation.id : UUID(),
                title: "\(conversation.title) (\(n + 1)/\(starts.count))", summary: conversation.summary,
                first: first, last: n + 1 < starts.count ? starts[n + 1] - 1 : conversation.last)
        }
    }

    private static func gap(before index: Int, _ utterances: [Utterance]) -> Double {
        utterances[index].start - utterances[index - 1].end
    }

    /// Fallback when Claude cannot be reached: start a new conversation at the
    /// first real pause once the current one has run a while.
    public static func splitOnPauses(_ utterances: [Utterance], limits: LengthLimits = .none) -> [Conversation] {
        enforce(limits, on: pauseSplit(utterances), utterances: utterances)
    }

    static func pauseSplit(_ utterances: [Utterance]) -> [Conversation] {
        guard !utterances.isEmpty else { return [] }
        let minLength = 90.0
        let pause = 2.0
        let maxLength = 360.0

        var starts = [0]
        var conversationStart = utterances[0].start
        for i in 1..<max(1, utterances.count) {
            let elapsed = utterances[i].start - conversationStart
            let gap = utterances[i].start - utterances[i - 1].end
            let speakerChanged = utterances[i].speaker != utterances[i - 1].speaker
            if (elapsed >= minLength && gap >= pause) || (elapsed >= maxLength && speakerChanged) {
                starts.append(i)
                conversationStart = utterances[i].start
            }
        }
        return starts.enumerated().map { n, start in
            Conversation(
                title: Project.fallbackTitle(from: utterances[start].text), summary: "",
                first: start, last: n + 1 < starts.count ? starts[n + 1] - 1 : utterances.count - 1)
        }
    }
}
