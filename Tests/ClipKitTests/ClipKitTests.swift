import Foundation
import Testing

@testable import ClipKit

@Suite struct TranscriptBuilderTests {
    @Test func groupsWordsBySpeakerInOrderOfAppearance() {
        let words = [
            Word(text: "Hi", start: 0.0, end: 0.2), Word(text: "there.", start: 0.25, end: 0.5),
            Word(text: "Hello!", start: 1.0, end: 1.4),
            Word(text: "How", start: 1.5, end: 1.6), Word(text: "are", start: 1.6, end: 1.7), Word(text: "you?", start: 1.7, end: 1.9),
        ]
        let segments = [
            SpeakerSegment(speaker: "7", start: 0, end: 0.6),
            SpeakerSegment(speaker: "2", start: 0.9, end: 2.0),
        ]
        let utterances = TranscriptBuilder.build(words: words, segments: segments)
        #expect(utterances.map(\.speaker) == ["S1", "S2"])
        #expect(utterances.map(\.text) == ["Hi there.", "Hello! How are you?"])
        #expect(utterances.map(\.id) == [0, 1])
        #expect(utterances[1].start == 1.0 && utterances[1].end == 1.9)
    }

    @Test func wordInAGapTakesTheNearestSpeaker() {
        let words = [Word(text: "a", start: 0, end: 0.2), Word(text: "b", start: 1.0, end: 1.1), Word(text: "c", start: 2.0, end: 2.2)]
        let segments = [SpeakerSegment(speaker: "A", start: 0, end: 0.3), SpeakerSegment(speaker: "B", start: 1.3, end: 3)]
        let utterances = TranscriptBuilder.build(words: words, segments: segments)
        // "b" is 0.2 s from B and 0.7 s from A.
        #expect(utterances.map(\.text) == ["a", "b c"])
    }

    @Test func longPauseSplitsOneSpeakersTurn() {
        let words = [Word(text: "One.", start: 0, end: 0.5), Word(text: "Two.", start: 3, end: 3.5)]
        let utterances = TranscriptBuilder.build(words: words, segments: [SpeakerSegment(speaker: "A", start: 0, end: 4)])
        #expect(utterances.count == 2)
        #expect(utterances.allSatisfy { $0.speaker == "S1" })
    }

    @Test func eachFullSentenceIsItsOwnLine() {
        // One speaker, three sentences of five words each at two words a second.
        var words: [Word] = []
        let sentences = ["We shipped the new build.", "Did anyone test it yet?", "Yeah. I ran it twice."]
        var t = 0.0
        for sentence in sentences {
            for w in sentence.split(separator: " ") {
                words.append(Word(text: String(w), start: t, end: t + 0.4))
                t += 0.5
            }
        }
        let utterances = TranscriptBuilder.build(words: words, segments: [SpeakerSegment(speaker: "A", start: 0, end: t)])
        // "Yeah." alone is too short to stand as a line, so it stays with its sentence.
        #expect(utterances.map(\.text) == sentences)
        #expect(utterances[1].start == 2.5)
    }

    @Test func speakerChangeSnapsToTheSentenceBoundary() {
        // The diarizer hands over one word late: "I" is still inside A's segment.
        let texts = ["Who", "would", "like", "to", "start?", "I", "can", "go", "first."]
        let words = texts.enumerated().map { i, t in Word(text: t, start: Double(i) * 0.3, end: Double(i) * 0.3 + 0.25) }
        let segments = [SpeakerSegment(speaker: "A", start: 0, end: 1.78), SpeakerSegment(speaker: "B", start: 1.78, end: 3)]
        let utterances = TranscriptBuilder.build(words: words, segments: segments)
        #expect(utterances.map(\.text) == ["Who would like to start?", "I can go first."])
        #expect(utterances.map(\.speaker) == ["S1", "S2"])
    }

    @Test func midSentenceInterruptionFarFromABoundaryIsLeftAlone() {
        let texts = ["So", "what", "we", "decided", "was", "hang", "on", "let", "me", "finish"]
        let words = texts.enumerated().map { i, t in Word(text: t, start: Double(i) * 0.3, end: Double(i) * 0.3 + 0.25) }
        let segments = [SpeakerSegment(speaker: "A", start: 0, end: 1.5), SpeakerSegment(speaker: "B", start: 1.5, end: 3)]
        let utterances = TranscriptBuilder.build(words: words, segments: segments)
        #expect(utterances.map(\.text) == ["So what we decided was", "hang on let me finish"])
    }

    @Test func noDiarizationStillYieldsATranscript() {
        let utterances = TranscriptBuilder.build(words: [Word(text: "Solo", start: 0, end: 1)], segments: [])
        #expect(utterances.map(\.speaker) == ["S1"])
    }
}

@Suite struct ConversationFinderTests {
    let utterances = (0..<10).map { Utterance(id: $0, speaker: $0 % 2 == 0 ? "S1" : "S2", start: Double($0) * 10, end: Double($0) * 10 + 8, text: "Line \($0) of talk") }

    @Test func answerBecomesAFullPartition() throws {
        let json = """
            {"speakers":[{"id":"S1","name":"Dana"},{"id":"S2","name":""},{"id":"S9","name":"Ghost"}],
             "conversations":[{"start":6,"title":"Later","summary":"b"},{"start":2,"title":"  ","summary":"a"},
                              {"start":6,"title":"Dup","summary":"x"},{"start":99,"title":"Out of range","summary":"x"}]}
            """
        let result = try ConversationFinder.parse(Data(json.utf8), utterances: utterances)
        // Sorted, deduplicated, out-of-range dropped, first forced to 0, every utterance covered once.
        #expect(result.conversations.map(\.first) == [0, 6])
        #expect(result.conversations.map(\.last) == [5, 9])
        #expect(result.conversations[0].title == "Line 0 of talk…")
        #expect(result.conversations[1].title == "Later")
        #expect(result.speakerNames == ["S1": "Dana"])
    }

    @Test func emptyAnswerIsAnError() {
        let json = #"{"speakers":[],"conversations":[]}"#
        #expect(throws: ConversationFinder.FinderError.self) {
            try ConversationFinder.parse(Data(json.utf8), utterances: utterances)
        }
    }

    @Test func pauseSplitCoversEverything() {
        var long: [Utterance] = []
        var t = 0.0
        for i in 0..<60 {
            long.append(Utterance(id: i, speaker: "S1", start: t, end: t + 9, text: "Utterance number \(i)"))
            t += i % 12 == 11 ? 14 : 9.5
        }
        let conversations = ConversationFinder.splitOnPauses(long)
        #expect(conversations.count > 1)
        #expect(conversations.first?.first == 0)
        #expect(conversations.last?.last == 59)
        for (a, b) in zip(conversations, conversations.dropFirst()) { #expect(a.last + 1 == b.first) }
    }
}

@Suite struct ProjectTests {
    func project() -> Project {
        let utterances = [
            Utterance(id: 0, speaker: "S1", start: 1.0, end: 4.0, text: "Welcome everyone to the call."),
            Utterance(id: 1, speaker: "S2", start: 4.1, end: 9.0, text: "Thanks, glad to be here."),
            Utterance(id: 2, speaker: "S1", start: 12.0, end: 20.0, text: "First topic is the budget for next year."),
            Utterance(id: 3, speaker: "S2", start: 20.2, end: 30.0, text: "I think we should raise it."),
        ]
        return Project(
            sourcePath: "/tmp/x.mp4", duration: 31, utterances: utterances,
            conversations: [Conversation(title: "Hello", summary: "", first: 0, last: 1), Conversation(title: "Budget", summary: "", first: 2, last: 3)],
            conversationSource: .claude)
    }

    @Test func timeRangePadsSpeechWithoutReachingIntoNeighbours() {
        let p = project()
        let first = p.timeRange(for: p.conversations[0])
        #expect(abs(first.lowerBound - 0.7) < 0.001)
        #expect(abs(first.upperBound - 9.45) < 0.001)
        let second = p.timeRange(for: p.conversations[1])
        #expect(abs(second.lowerBound - 11.7) < 0.001)
        #expect(abs(second.upperBound - 30.45) < 0.001)
    }

    @Test func splitThenMergeRoundTrips() {
        var p = project()
        let original = p.conversations
        let newID = p.split(at: 3)
        #expect(newID != nil)
        #expect(p.conversations.map(\.first) == [0, 2, 3])
        #expect(p.conversations.map(\.last) == [1, 2, 3])
        #expect(p.split(at: 0) == nil)  // already a boundary
        p.mergeWithNext(p.conversations[1].id)
        #expect(p.conversations.map(\.first) == original.map(\.first))
        #expect(p.conversations.map(\.last) == original.map(\.last))
        #expect(p.conversations[1].id == original[1].id)
    }

    @Test func speakerNamesFallBackToNumbers() {
        var p = project()
        p.speakerNames = ["S2": "Dana"]
        #expect(p.displayName(for: "S1") == "Speaker 1")
        #expect(p.displayName(for: "S2") == "Dana")
    }
}

@Suite struct ExporterTests {
    @Test func fileNamesAreSafeAndNumbered() {
        #expect(Exporter.fileName(number: 3, title: "Q&A: pricing / annual plan?") == "03 Q&A pricing annual plan.mp4")
        #expect(Exporter.fileName(number: 12, title: " ... ") == "12 Clip.mp4")
    }

    @Test func formatsTimes() {
        #expect(TimeFormat.clock(75) == "1:15")
        #expect(TimeFormat.clock(3725) == "1:02:05")
        #expect(TimeFormat.length(200) == "3m 20s")
        #expect(TimeFormat.length(45) == "45s")
    }
}
