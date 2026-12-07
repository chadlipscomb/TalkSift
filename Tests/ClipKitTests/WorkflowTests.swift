import Foundation
import Testing

@testable import ClipKit

private func talk(_ lines: [(String, String)]) -> [Utterance] {
    lines.enumerated().map { i, line in
        Utterance(id: i, speaker: line.0, start: Double(i) * 10, end: Double(i) * 10 + 9, text: line.1)
    }
}

private func project(_ utterances: [Utterance], conversations: [Conversation], names: [String: String] = [:]) -> Project {
    Project(
        sourcePath: "/tmp/does-not-exist/call.mp4", duration: Double(utterances.count) * 10, utterances: utterances,
        conversations: conversations, speakerNames: names, conversationSource: .claude)
}

@Suite struct ShortlistTests {
    let utterances = talk((0..<30).map { ($0 % 2 == 0 ? "S1" : "S2", "Line \($0).") })

    private func answer(_ moments: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["answer": "Some good material.", "moments": moments])
    }

    @Test func bestScoreComesFirstAndOverlapsAreDropped() throws {
        let data = try answer([
            ["first": 0, "last": 3, "title": "Fine", "why": "w", "score": 6],
            ["first": 10, "last": 14, "title": "Best", "why": "w", "score": 9],
            // Overlaps the best one and scores lower: dropped.
            ["first": 13, "last": 17, "title": "Overlap", "why": "w", "score": 7],
            ["first": 20, "last": 23, "title": "Also fine", "why": "w", "score": 6],
        ])
        let search = try MomentFinder.parseShortlist(
            data, request: .init(limits: LengthLimits(shortest: 20, longest: 90)), utterances: utterances)
        #expect(search.isShortlist)
        #expect(search.clips.map(\.title) == ["Best", "Fine", "Also fine"])
        #expect(search.clips.first?.score == 9)
    }

    @Test func clipsFarOutsideTheLengthAreLeftOut() throws {
        let data = try answer([
            ["first": 0, "last": 0, "title": "Nine seconds", "why": "w", "score": 9],  // under half of 20 s
            ["first": 2, "last": 20, "title": "Three minutes", "why": "w", "score": 9],  // over 1.5 x 90 s
            ["first": 22, "last": 26, "title": "Right size", "why": "w", "score": 5],
        ])
        let search = try MomentFinder.parseShortlist(
            data, request: .init(limits: LengthLimits(shortest: 20, longest: 90)), utterances: utterances)
        #expect(search.clips.map(\.title) == ["Right size"])
    }

    @Test func countIsRespectedAndThePromptCarriesTheRules() throws {
        let data = try answer((0..<6).map { ["first": $0 * 4, "last": $0 * 4 + 2, "title": "T\($0)", "why": "w", "score": 5] })
        let request = MomentFinder.ShortlistRequest(limits: LengthLimits(shortest: 20, longest: 90), count: 3, featuring: ["S1"])
        let search = try MomentFinder.parseShortlist(data, request: request, utterances: utterances)
        #expect(search.clips.count == 3)
        let prompt = MomentFinder.shortlistSystem(for: request, names: ["S1": "Dana"])
        #expect(prompt.contains("between 20 seconds and 90 seconds"))
        #expect(prompt.contains("S1 (Dana)"))
        #expect(prompt.contains("at most 3"))
    }
}

@Suite struct StatusTests {
    let utterances = talk((0..<12).map { ($0 % 2 == 0 ? "S1" : "S2", "Line \($0).") })

    private func sample() -> Project {
        var p = project(
            utterances,
            conversations: [
                Conversation(title: "A", summary: "", first: 0, last: 3),
                Conversation(title: "B", summary: "", first: 4, last: 7),
                Conversation(title: "C", summary: "", first: 8, last: 11),
            ])
        p.searches = [Search(question: "q", answer: "", clips: [Conversation(title: "M", summary: "", first: 5, last: 6)])]
        return p
    }

    @Test func statusFollowsKeepExportPost() {
        var p = sample()
        let id = p.conversations[1].id
        #expect(p.status(of: id) == .open)
        p.rejected.insert(id)
        #expect(p.status(of: id) == .rejected)
        p.rejected.remove(id)
        p.kept.insert(id)
        #expect(p.status(of: id) == .candidate)
        p.exports[id] = [ExportRecord(path: "/tmp/x.mp4", date: Date(), vertical: true)]
        #expect(p.status(of: id) == .exported)
        p.posted[id] = Date()
        #expect(p.status(of: id) == .posted)
    }

    @Test func aMomentInsideAPostedConversationIsFlagged() {
        var p = sample()
        p.posted[p.conversations[1].id] = Date()
        let moment = p.searches[0].clips[0]
        #expect(p.postedTwin(of: moment)?.title == "B")
        #expect(p.postedTwin(of: p.conversations[0]) == nil)
        #expect(PostCheck.flags(for: moment, in: p, mentions: [:]) == [.alreadyPosted(title: "B")])
    }

    @Test func statusSurvivesSavingAndOldCachesStillOpen() throws {
        var p = sample()
        p.kept.insert(p.conversations[0].id)
        p.okSpeakers = ["S1"]
        p.exports[p.conversations[2].id] = [ExportRecord(path: "/tmp/c.mp4", date: Date(timeIntervalSince1970: 1_000), vertical: false)]
        let data = try JSONEncoder().encode(p)
        #expect(try JSONDecoder().decode(Project.self, from: data) == p)

        // A cache written before any of this existed.
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["kept", "rejected", "exports", "posted", "okSpeakers", "searches"] { old[key] = nil }
        let reopened = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(reopened.kept.isEmpty && reopened.okSpeakers == nil && reopened.conversations.count == 3)
    }

    @Test func movingAConversationEdgeKeepsTheRecordingTiled() {
        var p = sample()
        let b = p.conversations[1].id
        let earlier = p.moveStart(of: b, by: -1)
        #expect(earlier)
        #expect(p.conversations.map(\.first) == [0, 3, 8] && p.conversations.map(\.last) == [2, 7, 11])
        let later = p.moveEnd(of: b, by: 2)
        #expect(later)
        #expect(p.conversations.map(\.first) == [0, 3, 10] && p.conversations.map(\.last) == [2, 9, 11])
        // The first conversation's start and the last one's end cannot move.
        let firstStart = p.moveStart(of: p.conversations[0].id, by: 1)
        let lastEnd = p.moveEnd(of: p.conversations[2].id, by: -1)
        // A neighbour is never emptied.
        let swallow = p.moveEnd(of: b, by: 2)
        #expect(!firstStart && !lastEnd && !swallow)
    }

    @Test func movingAMomentEdgeLeavesEverythingElseAlone() {
        var p = sample()
        let m = p.searches[0].clips[0].id
        let start = p.moveStart(of: m, by: -2)
        let end = p.moveEnd(of: m, by: 1)
        #expect(start && end)
        #expect(p.searches[0].clips[0].first == 3 && p.searches[0].clips[0].last == 7)
        let pastOwnEnd = p.moveStart(of: m, by: 5)
        let pastRecording = p.moveEnd(of: m, by: 10)
        #expect(!pastOwnEnd && !pastRecording)
        #expect(p.conversations.map(\.first) == [0, 4, 8])
    }

    @Test func pruningDropsStatusOfClipsThatAreGone() {
        var p = sample()
        let gone = p.searches[0].clips[0].id
        p.kept = [gone, p.conversations[0].id]
        p.posted[gone] = Date()
        p.searches = []
        p.pruneStatus()
        #expect(p.kept == [p.conversations[0].id] && p.posted.isEmpty)
    }
}

@Suite struct PostCheckTests {
    let utterances = talk([
        ("S1", "Welcome back, everyone."),
        ("S2", "Thanks, Dana. I talked to my sister Maria about it."),
        ("S1", "And what did she say?"),
        ("S3", "Can I jump in here?"),
    ])

    private func sample() -> Project {
        project(
            utterances, conversations: [Conversation(title: "All", summary: "", first: 0, last: 3)],
            names: ["S1": "Dana", "S2": "Priya"])
    }

    @Test func namesSaidAloudAreFound() {
        let mentions = NameSpotter.mentions(in: utterances, known: ["Dana", "Priya"])
        #expect(mentions[1]?.contains("Dana") == true)
        #expect(mentions[1]?.contains("Maria") == true)
        #expect(mentions[0] == nil && mentions[2] == nil)
    }

    @Test func aKnownNameIsFoundEvenWhenItIsAnOrdinaryWord() {
        let lines = talk([("S1", "I think Hope's point stands."), ("S2", "There is hope for all of us.")])
        let mentions = NameSpotter.mentions(in: lines, known: ["Hope Lang"])
        #expect(mentions[0]?.contains("Hope") == true)
        #expect(mentions[1] == nil)
    }

    @Test func nobodyIsFlaggedForAppearingUntilSomeoneIsMarked() {
        let p = sample()
        let flags = PostCheck.flags(for: p.conversations[0], in: p, mentions: [1: ["Dana", "Maria"]])
        #expect(flags == [.spokenName(name: "Dana", line: 1), .spokenName(name: "Maria", line: 1)])
    }

    @Test func unmarkedSpeakersAreFlaggedAndOKNamesAreNot() {
        var p = sample()
        p.okSpeakers = ["S1"]
        let flags = PostCheck.flags(for: p.conversations[0], in: p, mentions: [1: ["Dana", "Maria"]])
        #expect(flags.contains(.speaker(key: "S2", seconds: 9)))
        #expect(flags.contains(.speaker(key: "S3", seconds: 9)))
        #expect(flags.contains(.spokenName(name: "Maria", line: 1)))
        #expect(!flags.contains(.spokenName(name: "Dana", line: 1)))
        #expect(flags[0].text(in: p) == "Priya is not marked OK to show (talks for 9s)")
    }

    @Test func notesCarryTheSourceTheFlagsAndTheWords() {
        let p = sample()
        let text = ClipNotes.text(for: p.conversations[0], in: p, flags: [.spokenName(name: "Maria", line: 1)])
        #expect(text.hasPrefix("All\n"))
        #expect(text.contains("From: call.mp4"))
        #expect(text.contains("Speakers: Dana, Priya, Speaker 3"))
        #expect(text.contains("- “Maria” is said aloud at 0:10"))
        #expect(text.contains("Priya: Thanks, Dana. I talked to my sister Maria about it."))
        #expect(ClipNotes.url(beside: URL(fileURLWithPath: "/x/03 Title 9x16.mp4")).lastPathComponent == "03 Title 9x16.txt")
    }
}

@Suite struct LibraryTests {
    private func store() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("talksift-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func sample(path: String) -> Project {
        var p = Project(
            sourcePath: path, duration: 80,
            utterances: talk([
                ("S1", "Pricing is the hard part."), ("S2", "We doubled it and nobody left."),
                ("S1", "Now the garden."), ("S2", "Tomatoes did well this year."),
            ]),
            conversations: [
                Conversation(title: "Pricing", summary: "Raising prices", first: 0, last: 1),
                Conversation(title: "Garden", summary: "Vegetables", first: 2, last: 3),
            ], speakerNames: ["S1": "Dana"], conversationSource: .claude)
        p.searches = [Search(question: "funny bits", answer: "", clips: [Conversation(title: "Nobody left", summary: "", first: 1, last: 1)])]
        return p
    }

    @Test func scopesAndSearch() throws {
        let dir = try store()
        defer { try? FileManager.default.removeItem(at: dir) }
        var p = sample(path: "/tmp/gone/monday call.mp4")
        p.kept = [p.conversations[0].id]
        p.posted[p.searches[0].clips[0].id] = Date()
        ProjectStore.save(p, toFile: dir.appendingPathComponent("a.json"))

        let all = Library.entries(in: dir)
        #expect(all.count == 3)
        #expect(Library.filter(all, scope: .active, query: "").map(\.clip.title) == ["Nobody left", "Pricing"])
        #expect(Library.filter(all, scope: .candidates, query: "").map(\.clip.title) == ["Pricing"])
        #expect(Library.filter(all, scope: .posted, query: "").first?.question == "funny bits")
        // Words said, speakers and the recording's name are all searchable.
        #expect(Library.filter(all, scope: .everything, query: "tomatoes").map(\.clip.title) == ["Garden"])
        #expect(Library.filter(all, scope: .everything, query: "dana garden").map(\.clip.title) == ["Garden"])
        #expect(Library.filter(all, scope: .everything, query: "monday").count == 3)
        #expect(Library.filter(all, scope: .active, query: "tomatoes").isEmpty)
        #expect(all.allSatisfy { !$0.recordingExists })
    }

    @Test func markingPostedFromTheLibraryIsSaved() throws {
        let dir = try store()
        defer { try? FileManager.default.removeItem(at: dir) }
        let p = sample(path: "/tmp/gone/call.mp4")
        let file = dir.appendingPathComponent("a.json")
        ProjectStore.save(p, toFile: file)
        Library.setPosted(true, clip: p.conversations[1].id, cacheFile: file)
        #expect(ProjectStore.load(file: file)?.status(of: p.conversations[1].id) == .posted)
        Library.setPosted(false, clip: p.conversations[1].id, cacheFile: file)
        #expect(ProjectStore.load(file: file)?.status(of: p.conversations[1].id) == .open)
    }

    @Test func aReplacedRecordingShowsOnlyItsNewestAnalysis() throws {
        let dir = try store()
        defer { try? FileManager.default.removeItem(at: dir) }
        var old = sample(path: "/tmp/gone/call.mp4")
        old.conversations[0].title = "Old pricing"
        ProjectStore.save(old, toFile: dir.appendingPathComponent("old.json"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: dir.appendingPathComponent("old.json").path)
        ProjectStore.save(sample(path: "/tmp/gone/call.mp4"), toFile: dir.appendingPathComponent("new.json"))
        let titles = Library.entries(in: dir).map(\.clip.title)
        #expect(titles.contains("Pricing") && !titles.contains("Old pricing"))
    }

    @Test func theWatchFolderWaitsForAFileToStopGrowing() throws {
        let dir = try store()
        defer { try? FileManager.default.removeItem(at: dir) }
        let recording = dir.appendingPathComponent("call.mp4")
        try Data(count: 100).write(to: recording)
        try Data(count: 10).write(to: dir.appendingPathComponent("notes.txt"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("call clips"), withIntermediateDirectories: true)

        var sizes: [String: Int64] = [:]
        #expect(WatchFolder.recordings(in: dir).map(\.lastPathComponent) == ["call.mp4"])
        let firstSighting = WatchFolder.ready(in: dir, sizes: &sizes)
        try Data(count: 200).write(to: recording)
        let stillGrowing = WatchFolder.ready(in: dir, sizes: &sizes)
        let settled = WatchFolder.ready(in: dir, sizes: &sizes)
        let ignored = WatchFolder.ready(in: dir, sizes: &sizes, ignoring: Set(settled.map(\.path)))
        #expect(firstSighting.isEmpty && stillGrowing.isEmpty && ignored.isEmpty)
        #expect(settled.map(\.lastPathComponent) == ["call.mp4"])
    }
}
