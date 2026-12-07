import CoreGraphics
import Foundation
import Testing

@testable import ClipKit

/// `count` utterances of `each` seconds, back to back, with a longer pause
/// before every index in `pauses`.
private func lines(_ count: Int, each: Double = 10, pauses: Set<Int> = []) -> [Utterance] {
    var time = 0.0
    return (0..<count).map { i in
        if pauses.contains(i) { time += 3 }
        defer { time += each }
        return Utterance(id: i, speaker: i % 2 == 0 ? "S1" : "S2", start: time, end: time + each - 0.5, text: "Line \(i).")
    }
}

@Suite struct LengthLimitTests {
    @Test func shortConversationsAreFoldedIntoANeighbour() {
        let utterances = lines(12)
        let found = [
            Conversation(title: "Long opening", summary: "", first: 0, last: 5),
            Conversation(title: "Aside", summary: "", first: 6, last: 6),
            Conversation(title: "Middle", summary: "", first: 7, last: 9),
            Conversation(title: "End", summary: "", first: 10, last: 11),
        ]
        let result = ConversationFinder.enforce(LengthLimits(shortest: 25), on: found, utterances: utterances)
        // The 10 s aside joins the shorter neighbour, then the 20 s ending is folded in too.
        #expect(result.map(\.first) == [0, 6])
        #expect(result.map(\.last) == [5, 11])
        #expect(result[1].title == "Middle")
        // Still a partition.
        #expect(result.first?.first == 0 && result.last?.last == 11)
    }

    @Test func longConversationsAreDividedAtPauses() {
        // 30 lines of 10 s = 5 minutes, with pauses before lines 10 and 20.
        let utterances = lines(30, pauses: [10, 20])
        let whole = [Conversation(title: "Everything", summary: "s", first: 0, last: 29)]
        let result = ConversationFinder.enforce(LengthLimits(longest: 120), on: whole, utterances: utterances)
        #expect(result.count == 3)
        #expect(result.map(\.first) == [0, 10, 20])
        #expect(result.map(\.title) == ["Everything (1/3)", "Everything (2/3)", "Everything (3/3)"])
        for c in result { #expect(utterances[c.last].end - utterances[c.first].start <= 120) }
        // Contiguous, nothing dropped.
        for (a, b) in zip(result, result.dropFirst()) { #expect(a.last + 1 == b.first) }
        #expect(result.last?.last == 29)
    }

    @Test func dividingDoesNotLeaveAPieceUnderTheMinimum() {
        // 13 lines of 10 s with one long pause early on, where an even split would not go.
        let utterances = lines(13, pauses: [4])
        let whole = [Conversation(title: "T", summary: "", first: 0, last: 12)]
        let result = ConversationFinder.enforce(LengthLimits(shortest: 60, longest: 120), on: whole, utterances: utterances)
        #expect(result.count == 2)
        for c in result {
            let length = utterances[c.last].end - utterances[c.first].start
            #expect(length >= 60 && length <= 120)
        }
    }

    @Test func noLimitsChangesNothing() {
        let utterances = lines(6)
        let found = [Conversation(title: "A", summary: "", first: 0, last: 0), Conversation(title: "B", summary: "", first: 1, last: 5)]
        #expect(ConversationFinder.enforce(.none, on: found, utterances: utterances) == found)
    }

    @Test func promptCarriesTheRange() {
        #expect(ConversationFinder.system(for: .none) == ConversationFinder.system)
        let prompt = ConversationFinder.system(for: LengthLimits(shortest: 30, longest: 180))
        #expect(prompt.contains("at least 30 seconds and at most 3 minutes"))
    }
}

@Suite struct MomentFinderTests {
    @Test func cleansUpRanges() throws {
        let utterances = lines(10)
        let json = """
            {"answer": " Two moments. ", "moments": [
              {"first": 7, "last": 5, "title": "Reversed", "why": "w"},
              {"first": 2, "last": 3, "title": "", "why": "w"},
              {"first": 2, "last": 3, "title": "Duplicate", "why": "w"},
              {"first": 8, "last": 40, "title": "Past the end", "why": "w"}
            ]}
            """
        let search = try MomentFinder.parse(Data(json.utf8), question: "q", utterances: utterances)
        #expect(search.answer == "Two moments.")
        #expect(search.clips.map(\.first) == [2, 5, 8])
        #expect(search.clips.map(\.last) == [3, 7, 9])
        #expect(search.clips[0].title == "Line 2…")
    }

    @Test func oldCachesWithoutSearchesStillOpen() throws {
        let old = """
            {"version":2,"sourcePath":"/a.mp4","duration":10,"utterances":[],"conversations":[],
             "speakerNames":{},"conversationSource":"claude"}
            """
        let project = try JSONDecoder().decode(Project.self, from: Data(old.utf8))
        #expect(project.searches.isEmpty)
    }
}

@Suite struct ReframerTests {
    /// Two faces side by side; `talking` says whose mouth moves at each time.
    private func scan(talking: (Double) -> Int) -> FrameScan {
        var scan = FrameScan(size: CGSize(width: 1280, height: 720))
        let left = CGRect(x: 0.2, y: 0.4, width: 0.1, height: 0.25)
        let right = CGRect(x: 0.7, y: 0.4, width: 0.1, height: 0.25)
        scan.faceSamples = stride(from: 0.0, to: 20.0, by: 0.2).map { t in
            .init(
                time: t,
                faces: [
                    .init(rect: left, track: 0, motion: talking(t) == 0 ? 0.1 : 0.005),
                    .init(rect: right, track: 1, motion: talking(t) == 1 ? 0.1 : 0.005),
                ])
        }
        return scan
    }

    @Test func windowCutsToWhoeverIsTalking() {
        let turns = [SpeakerTurn(speaker: "S1", start: 0, end: 9.5), SpeakerTurn(speaker: "S2", start: 10, end: 20)]
        let plan = Reframer.plan(scan: scan { $0 < 10 ? 0 : 1 }, turns: turns, range: 0...20)
        #expect(plan.cuts == 1)
        let early = plan.rect(at: 4)
        let late = plan.rect(at: 15)
        // 9:16, three face-heights tall, centred on the face that is talking.
        #expect(abs(early.width / early.height - 9.0 / 16.0) < 0.001)
        #expect(abs(early.height - 540) < 0.001)
        #expect(abs(early.midX - 0.25 * 1280) < 2)
        #expect(abs(late.midX - 0.75 * 1280) < 2)
        // The cut lands on the change of speaker, with no glide across.
        #expect(plan.rect(at: 9.9) == early)
        #expect(plan.rect(at: 10.05).midX > 900)
    }

    @Test func aQuickInterjectionDoesNotCut() {
        let turns = [
            SpeakerTurn(speaker: "S1", start: 0, end: 9), SpeakerTurn(speaker: "S2", start: 9.2, end: 9.8),
            SpeakerTurn(speaker: "S1", start: 10, end: 20),
        ]
        let plan = Reframer.plan(scan: scan { (9.2...9.8).contains($0) ? 1 : 0 }, turns: turns, range: 0...20)
        #expect(plan.cuts == 0)
    }

    @Test func noFacesMeansACentredWindow() {
        let plan = Reframer.plan(scan: FrameScan(size: CGSize(width: 1280, height: 720)), turns: [], range: 0...5)
        let rect = plan.rect(at: 2)
        #expect(rect.height == 720)
        #expect(abs(rect.midX - 640) < 1)
    }

    @Test func inAGridTheWindowStaysInsideTheSpeakersRow() {
        // Two rows of tiles with a flat gap between them at 47%...53%.
        var grid = FrameScan(size: CGSize(width: 1280, height: 720))
        grid.bands = [0.02...0.47, 0.53...0.98]
        let top = CGRect(x: 0.2, y: 0.62, width: 0.1, height: 0.2)
        let bottom = CGRect(x: 0.2, y: 0.14, width: 0.1, height: 0.2)
        grid.faceSamples = stride(from: 0.0, to: 6.0, by: 0.2).map { t in
            .init(time: t, faces: [.init(rect: top, track: 0, motion: 0.1), .init(rect: bottom, track: 1, motion: 0)])
        }
        let plan = Reframer.plan(scan: grid, turns: [SpeakerTurn(speaker: "S1", start: 0, end: 6)], range: 0...6)
        let rect = plan.rect(at: 3)
        #expect(rect.minY >= 0.53 * 720)
        #expect(rect.maxY <= 0.98 * 720)
    }

    @Test func flatRowsBecomeBands() {
        // 100 rows: flat bars at 0..<10 and 45..<55, picture elsewhere, plus a 2-row stray line of picture.
        var counts = [Int](repeating: 0, count: 100)
        for row in 0..<10 { counts[row] = 5 }
        for row in 45..<55 { counts[row] = 5 }
        counts[4] = 0
        counts[5] = 0
        let bands = FrameScanner.bands(flatCounts: counts, looks: 5)
        #expect(bands == [0.10...0.45, 0.55...1.0])
    }
}

@Suite struct NameLabelTests {
    private func text(_ string: String, at time: Double, x: Double = 0.05, y: Double = 0.08, light: Bool = true) -> FrameScan.Text {
        .init(
            time: time, rect: CGRect(x: x, y: y, width: 0.08, height: 0.02), string: string, lightOnDark: light,
            backing: CGRect(x: x - 0.01, y: y - 0.005, width: 0.1, height: 0.03))
    }

    @Test func aLabelThatStaysPutIsHiddenForItsWholeStay() {
        var scan = FrameScan(size: CGSize(width: 1000, height: 500))
        scan.texts = (0..<5).map { text("Dana Lee", at: Double($0)) }
        let labels = NameLabelFinder.labels(in: scan)
        #expect(labels.count == 1)
        #expect(labels[0].from == -1 && labels[0].to == 5)
        // The traced plate, in pixels.
        #expect(labels[0].rect.minX == 40 && labels[0].rect.width == 100)
    }

    @Test func captionsAndSlidesAreLeftAlone() {
        var scan = FrameScan(size: CGSize(width: 1000, height: 500))
        scan.texts =
            (0..<5).map { text("so what I was trying to say is", at: Double($0), x: 0.3) }  // a sentence
            + (0..<5).map { text("Agenda", at: Double($0), x: 0.6, light: false) }  // dark on light
            + [text("Flash", at: 2, x: 0.8)]  // seen once
        #expect(NameLabelFinder.labels(in: scan).isEmpty)
    }

    @Test func aKnownNameIsHiddenEvenOnOneSighting() {
        var scan = FrameScan(size: CGSize(width: 1000, height: 500))
        scan.texts = (0..<5).map { text("Other", at: Double($0), x: 0.5, light: false) } + [text("Priya Nair", at: 3, light: false)]
        let labels = NameLabelFinder.labels(in: scan, knownNames: ["Priya"])
        #expect(labels.count == 1)
    }
}
