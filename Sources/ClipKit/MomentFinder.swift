import Foundation

/// Answers a question about the recording by pointing at the stretches of the
/// transcript that answer it. Unlike conversations, these are free ranges:
/// any run of lines, wherever it starts and ends.
public enum MomentFinder {
    static let system = """
        You are helping someone pull clips out of a long video call or stream recording. They ask a question about \
        the recording, and you answer by pointing at the exact stretches of the transcript that answer it. Each \
        stretch you return is cut out of the video as a standalone clip, so the choice of where it starts and ends \
        is the work.

        The transcript follows these instructions, one line per utterance: [index] time speaker: text. It comes from \
        automatic transcription and speaker labelling, so expect the occasional misheard word or mislabelled line.

        Find every stretch that genuinely answers the question. A moment is any run of consecutive lines: it does \
        not need to line up with a change of topic, and it can be a single sentence or several minutes. Pick first \
        and last so the clip makes sense to someone who sees nothing else: begin at the line that sets the moment \
        up (the question being answered, or the start of the thought) and end where the thought lands, never in \
        the middle of a sentence. Keep each one tight, leaving out lead-up and follow-on talk the moment does not \
        need. Moments must not overlap, and are listed in the order they happen. If the question asks for a number \
        of moments, return that many at most. If nothing in the recording fits, return an empty list instead of \
        stretching to find something.

        For each moment give:
        - first, last: the indexes of its first and last lines, inclusive
        - title: a few specific words that tell this moment apart from the others
        - why: one sentence on what happens in it and how it answers the question

        Also give answer: one or two plain sentences to the user summing up what you found, or saying that the \
        recording has nothing on it.
        """

    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "answer": ["type": "string"],
            "moments": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "first": ["type": "integer"],
                        "last": ["type": "integer"],
                        "title": ["type": "string"],
                        "why": ["type": "string"],
                    ],
                    "required": ["first", "last", "title", "why"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["answer", "moments"],
        "additionalProperties": false,
    ]

    public static func find(
        question: String, utterances: [Utterance], speakerNames: [String: String], client: ClaudeClient
    ) async throws -> Search {
        let data = try await client.json(
            model: .fast, effort: "medium", system: system,
            context: "Transcript:\n" + ConversationFinder.render(utterances, names: speakerNames),
            user: "Question: \(question)", schema: schema, maxTokens: 16_000)
        return try parse(data, question: question, utterances: utterances)
    }

    private struct Wire: Decodable {
        struct Moment: Decodable {
            var first: Int
            var last: Int
            var title: String
            var why: String
            var score: Int?
        }
        var answer: String
        var moments: [Moment]
    }

    /// Cleans up the model's ranges: out-of-range indexes are pulled back in,
    /// reversed ranges are flipped, and duplicates are dropped.
    static func parse(_ data: Data, question: String, utterances: [Utterance]) throws -> Search {
        let wire = try JSONDecoder().decode(Wire.self, from: data)
        var clips = clean(wire.moments, utterances: utterances)
        clips.sort { ($0.first, $0.last) < ($1.first, $1.last) }
        return Search(
            question: question, answer: wire.answer.trimmingCharacters(in: .whitespacesAndNewlines), clips: clips)
    }

    private static func clean(_ moments: [Wire.Moment], utterances: [Utterance]) -> [Conversation] {
        let count = utterances.count
        var seen = Set<[Int]>()
        var clips: [Conversation] = []
        for moment in moments where count > 0 {
            let a = min(max(0, min(moment.first, moment.last)), count - 1)
            let b = min(max(0, max(moment.first, moment.last)), count - 1)
            guard seen.insert([a, b]).inserted else { continue }
            let title = moment.title.trimmingCharacters(in: .whitespacesAndNewlines)
            clips.append(
                Conversation(
                    title: title.isEmpty ? Project.fallbackTitle(from: utterances[a].text) : title,
                    summary: moment.why.trimmingCharacters(in: .whitespacesAndNewlines), first: a, last: b,
                    score: moment.score.map { min(10, max(1, $0)) }))
        }
        return clips
    }

    // MARK: The shortlist

    /// What the shortlist should look like.
    public struct ShortlistRequest: Codable, Sendable, Equatable {
        /// How long each clip should run.
        public var limits: LengthLimits
        /// The most clips to return.
        public var count: Int
        /// Speaker keys the clips should be about. Empty means anyone.
        public var featuring: [String]

        public init(limits: LengthLimits = .savedForClips, count: Int = 10, featuring: [String] = []) {
            self.limits = limits
            self.count = max(1, count)
            self.featuring = featuring
        }
    }

    static func shortlistSystem(for request: ShortlistRequest, names: [String: String]) -> String {
        var text = """
            You are helping someone pull short clips out of a long video call or stream recording, to be posted on \
            their own as short vertical videos. A viewer scrolling past sees one clip with no idea what came before \
            it. Your job is to find the stretches that work that way and rank them.

            The transcript follows these instructions, one line per utterance: [index] time speaker: text. It comes \
            from automatic transcription and speaker labelling, so expect the occasional misheard word or mislabelled \
            line. The times are minutes:seconds from the start, which is how you judge a stretch's length.

            A stretch belongs on the list when all of this is true:
            - Its first line earns attention by itself: a claim, a confession, a question worth hearing answered, the \
            start of a story. Not a greeting, not "so, yeah", not an answer whose question is missing.
            - It is one complete thought that needs nothing from earlier in the recording: no "like I said", no \
            unexplained "that" or "she", no reference to a slide or an exercise the viewer has not seen.
            - Something happens in it: a realization, a turn, a story with a point, a piece of advice someone could \
            use, a moment of real feeling or a real laugh.
            - It ends where the thought lands, on a finished sentence.

            Choose first and last with care, since they are the cut points. Leave out lead-up and follow-on talk the \
            moment does not need. Stretches must not overlap. Skip housekeeping, scheduling and technical trouble. \
            A recording may hold only a few stretches this good, or none: return fewer, or an empty list, instead of \
            padding the list with weak ones.
            """
        text += "\n\nReturn at most \(request.count), best first."
        let limits = request.limits
        if limits.shortest > 0, limits.longest > 0 {
            text += " Each should run between \(TimeFormat.spoken(limits.shortest)) and \(TimeFormat.spoken(limits.longest))."
        } else if limits.shortest > 0 {
            text += " Each should run at least \(TimeFormat.spoken(limits.shortest))."
        } else if limits.longest > 0 {
            text += " Each should run at most \(TimeFormat.spoken(limits.longest))."
        }
        if !request.featuring.isEmpty {
            let who = request.featuring.map { key in
                names[key].flatMap { $0.isEmpty ? nil : "\(key) (\($0))" } ?? key
            }.joined(separator: ", ")
            text += """
                 Only these people may be shown: \(who). Choose stretches in which they do the talking; anyone else \
                may at most say a few words in passing.
                """
        }
        text += """


            For each stretch give:
            - first, last: the indexes of its first and last lines, inclusive
            - title: a few specific words that tell it apart from the others
            - why: one sentence on what makes it work alone, quoting or paraphrasing its opening
            - score: 1 to 10 for how well it would hold a stranger's attention with no context, where 10 is rare

            Also give answer: one plain sentence to the user on what the best material in this recording is, or \
            saying that nothing in it stands well on its own.
            """
        return text
    }

    static let shortlistSchema: [String: Any] = {
        var schema = MomentFinder.schema
        guard var properties = schema["properties"] as? [String: Any], var moments = properties["moments"] as? [String: Any],
            var items = moments["items"] as? [String: Any], var fields = items["properties"] as? [String: Any]
        else { return schema }
        fields["score"] = ["type": "integer"]
        items["properties"] = fields
        items["required"] = ["first", "last", "title", "why", "score"]
        moments["items"] = items
        properties["moments"] = moments
        schema["properties"] = properties
        return schema
    }()

    /// Finds the stretches that stand best on their own, best first.
    public static func shortlist(
        _ request: ShortlistRequest, utterances: [Utterance], speakerNames: [String: String], client: ClaudeClient
    ) async throws -> Search {
        let data = try await client.json(
            model: .fast, effort: "high", system: shortlistSystem(for: request, names: speakerNames),
            context: "Transcript:\n" + ConversationFinder.render(utterances, names: speakerNames),
            user: "Shortlist the best standalone clips.", schema: shortlistSchema, maxTokens: 24_000)
        return try parseShortlist(data, request: request, utterances: utterances)
    }

    /// Orders by score (the model's own order breaking ties), drops any that
    /// overlap a better one or are far outside the length asked for, and
    /// keeps the best `count`.
    static func parseShortlist(_ data: Data, request: ShortlistRequest, utterances: [Utterance]) throws -> Search {
        let wire = try JSONDecoder().decode(Wire.self, from: data)
        let ordered = clean(wire.moments, utterances: utterances).enumerated()
            .sorted { a, b in
                let (x, y) = (a.element.score ?? 0, b.element.score ?? 0)
                return x == y ? a.offset < b.offset : x > y
            }
            .map(\.element)
        var clips: [Conversation] = []
        for clip in ordered {
            let length = utterances[clip.last].end - utterances[clip.first].start
            let limits = request.limits
            if limits.longest > 0, length > limits.longest * 1.5 { continue }
            if limits.shortest > 0, length < limits.shortest * 0.5 { continue }
            if clips.contains(where: { $0.first <= clip.last && clip.first <= $0.last }) { continue }
            clips.append(clip)
            if clips.count == request.count { break }
        }
        return Search(
            question: Search.shortlistTitle, answer: wire.answer.trimmingCharacters(in: .whitespacesAndNewlines),
            clips: clips, ranked: true)
    }
}
