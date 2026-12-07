import AVFoundation
import ClipKit
import Foundation

// Command-line runner for the analysis pipeline, for testing without the UI.
//
//   talksift-cli analyze <recording> [--fresh] [--transcript] [--min s] [--max s]
//   talksift-cli find <recording> [--min s] [--max s]     redo the conversations only
//   talksift-cli ask <recording> "<question>"             find moments
//   talksift-cli shortlist <recording> [--min s] [--max s] [--count n]   best standalone clips, ranked
//   talksift-cli check <recording>                        what to look at before posting each conversation
//   talksift-cli notes <recording> <n>                    the text file written beside conversation n
//   talksift-cli library [words…]                         kept, exported and posted clips of every recording
//   talksift-cli export <recording> <n> <out.mp4> [--vertical] [--hide-names] [--original]
//   talksift-cli clip <recording> <start> <end> <out.mp4> [--vertical] [--hide-names]

HelperMode.runIfRequested()

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 || args.first == "library" else {
    fail("usage: talksift-cli analyze|find|ask|shortlist|check|notes|export|clip <recording> ... | library [words]")
}
let url = URL(fileURLWithPath: args.count >= 2 ? args[1] : "")

func number(after flag: String) -> Double {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count, let value = Double(args[i + 1]) else { return 0 }
    return value
}
let limits = LengthLimits(shortest: number(after: "--min"), longest: number(after: "--max"))
let options = ExportOptions(
    quality: args.contains("--original") ? .original : .high, vertical: args.contains("--vertical"),
    hideNames: args.contains("--hide-names"))

func printConversations(_ project: Project) {
    for (i, c) in project.conversations.enumerated() {
        let r = project.timeRange(for: c)
        let who = project.speakers(in: c).map { project.displayName(for: $0) }.joined(separator: ", ")
        print(String(format: "%2d. %@–%@ (%@)  %@", i + 1, TimeFormat.clock(r.lowerBound), TimeFormat.clock(r.upperBound),
            TimeFormat.length(r.upperBound - r.lowerBound), c.title))
        print("      \(c.summary)  [\(who)]")
    }
}

func export(_ project: Project, range: ClosedRange<Double>, to path: String) async throws {
    let started = Date()
    let scanDone = Locked<Date?>(nil)
    let summary = try await Exporter.export(
        asset: AVURLAsset(url: url), range: range, to: URL(fileURLWithPath: path), options: options,
        turns: project.turns(in: range), names: project.speakers.compactMap { project.speakerNames[$0] }
    ) { fraction in
        // The bar's first share is the look at the picture; note when it ends.
        if fraction > 0.46, fraction < 1 { _ = scanDone.setIfNil(Date()) }
    }
    if options.vertical || options.hideNames, let at = scanDone.swap(nil) {
        print(String(format: "picture scan took about %.1fs", at.timeIntervalSince(started)))
    }
    print(String(format: "exported %.1fs of video in %.1fs", range.upperBound - range.lowerBound, Date().timeIntervalSince(started)))
    if options.vertical {
        print("faces in \(summary.framesWithFaces) of \(summary.framesScanned) frames looked at, \(summary.cuts) cuts")
    }
    if options.hideNames { print("\(summary.nameLabels) name labels hidden") }
}

func loadOrAnalyze(fresh: Bool) async throws -> Project {
    if !fresh, let cached = ProjectStore.load(for: url) { return cached }
    let started = Date()
    let lastStage = Locked<AnalysisStage?>(nil)
    let project = try await Analyzer.analyze(url: url, limits: limits) { p in
        if lastStage.swap(p.stage) != p.stage {
            print("[\(String(format: "%5.1f", Date().timeIntervalSince(started)))s] \(p.stage.title)\(p.note.map { " (\($0))" } ?? "")")
        }
    }
    print("[\(String(format: "%5.1f", Date().timeIntervalSince(started)))s] done")
    ProjectStore.save(project, for: url)
    return project
}

final class Locked<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ value: T) { self.value = value }
    func setIfNil<U>(_ new: U) -> Bool where T == U? {
        lock.lock()
        defer { lock.unlock() }
        guard value == nil else { return false }
        value = new
        return true
    }
    func swap(_ new: T) -> T {
        lock.lock()
        defer { lock.unlock() }
        let old = value
        value = new
        return old
    }
}

let done = DispatchSemaphore(value: 0)
Task.detached {
    do {
        switch args[0] {
        case "analyze":
            let project = try await loadOrAnalyze(fresh: args.contains("--fresh"))
            print("\n\(project.utterances.count) utterances, \(project.speakers.count) speakers, "
                + "\(project.conversations.count) conversations (\(project.conversationSource.rawValue))")
            if let reason = project.fallbackReason { print("fallback reason: \(reason)") }
            for speaker in project.speakers { print("  \(speaker) = \(project.displayName(for: speaker))") }
            print("")
            printConversations(project)
            if args.contains("--transcript") {
                print("")
                for u in project.utterances { print("[\(u.id)] \(TimeFormat.clock(u.start)) \(u.speaker): \(u.text)") }
            }
        case "find":
            var project = try await loadOrAnalyze(fresh: false)
            let started = Date()
            try await Analyzer.findConversations(in: &project, limits: limits)
            print(String(format: "%d conversations (%@) in %.1fs", project.conversations.count,
                project.conversationSource.rawValue, Date().timeIntervalSince(started)))
            if let reason = project.fallbackReason { print("fallback reason: \(reason)") }
            printConversations(project)
        case "ask":
            guard args.count >= 3 else { fail("usage: ask <recording> \"<question>\"") }
            let project = try await loadOrAnalyze(fresh: false)
            let started = Date()
            let search = try await Assistant.ask(args[2], about: project)
            print(String(format: "%d moments in %.1fs", search.clips.count, Date().timeIntervalSince(started)))
            print(search.answer + "\n")
            for clip in search.clips {
                let r = project.timeRange(for: clip)
                print("\(TimeFormat.clock(r.lowerBound))–\(TimeFormat.clock(r.upperBound)) (\(TimeFormat.length(r.upperBound - r.lowerBound)))  \(clip.title)  [lines \(clip.first)–\(clip.last)]")
                print("      \(clip.summary)")
                if args.contains("--transcript") {
                    for u in project.utterances(in: clip) { print("        \(project.displayName(for: u.speaker)): \(u.text)") }
                }
            }
        case "shortlist":
            let project = try await loadOrAnalyze(fresh: false)
            let started = Date()
            var request = AutoSteps.shortlistRequest(for: project)
            if limits.isSet { request.limits = limits }
            if number(after: "--count") > 0 { request.count = Int(number(after: "--count")) }
            let search = try await Assistant.shortlist(request, for: project)
            print(String(format: "%d clips in %.1fs", search.clips.count, Date().timeIntervalSince(started)))
            print(search.answer + "\n")
            for (i, clip) in search.clips.enumerated() {
                let r = project.timeRange(for: clip)
                let who = project.speakers(in: clip).map { project.displayName(for: $0) }.joined(separator: ", ")
                print("#\(i + 1) [\(clip.score ?? 0)/10] \(TimeFormat.clock(r.lowerBound))–\(TimeFormat.clock(r.upperBound)) (\(TimeFormat.length(r.upperBound - r.lowerBound)))  \(clip.title)  [\(who)]")
                print("      \(clip.summary)")
                if args.contains("--transcript") {
                    for u in project.utterances(in: clip) { print("        \(project.displayName(for: u.speaker)): \(u.text)") }
                }
            }
        case "check":
            let project = try await loadOrAnalyze(fresh: false)
            let known = project.speakers.compactMap { project.speakerNames[$0] }
            let started = Date()
            let mentions = NameSpotter.mentions(in: project.utterances, known: known)
            print(String(format: "names found in %d of %d lines in %.2fs", mentions.count, project.utterances.count, Date().timeIntervalSince(started)))
            for (i, c) in project.conversations.enumerated() {
                let flags = PostCheck.flags(for: c, in: project, mentions: mentions)
                print("\(i + 1). \(c.title)\(flags.isEmpty ? "  (clear)" : "")")
                for flag in flags { print("      ! \(flag.text(in: project))") }
            }
        case "notes":
            guard args.count >= 3, let n = Int(args[2]) else { fail("usage: notes <recording> <n>") }
            let project = try await loadOrAnalyze(fresh: false)
            guard project.conversations.indices.contains(n - 1) else { fail("no conversation \(n)") }
            let clip = project.conversations[n - 1]
            let mentions = NameSpotter.mentions(in: project.utterances, known: project.speakers.compactMap { project.speakerNames[$0] })
            print(ClipNotes.text(for: clip, in: project, flags: PostCheck.flags(for: clip, in: project, mentions: mentions)))
        case "library":
            let words = args.dropFirst().filter { !$0.hasPrefix("--") }.joined(separator: " ")
            let scope: Library.Scope = args.contains("--everything") || !words.isEmpty ? .everything : .active
            let entries = Library.filter(Library.entries(), scope: scope, query: words)
            print("\(entries.count) clips")
            for e in entries.prefix(40) {
                print("[\(e.status.label)] \(e.clip.title)  (\(TimeFormat.length(e.length)), \(e.recordingName), \(e.speakers.joined(separator: ", ")))")
            }
        case "export":
            guard args.count >= 4, let n = Int(args[2]) else { fail("usage: export <recording> <n> <out.mp4>") }
            let project = try await loadOrAnalyze(fresh: false)
            guard project.conversations.indices.contains(n - 1) else { fail("no conversation \(n)") }
            try await export(project, range: project.timeRange(for: project.conversations[n - 1]), to: args[3])
        case "clip":
            guard args.count >= 5, let from = Double(args[2]), let to = Double(args[3]), to > from else {
                fail("usage: clip <recording> <start> <end> <out.mp4>")
            }
            try await export(try await loadOrAnalyze(fresh: false), range: from...to, to: args[4])
        case "audio":
            // Times audio extraction alone.
            let started = Date()
            let samples = try await AudioExtractor.samples(from: AVURLAsset(url: url))
            print(String(format: "%.1f min of audio read in %.1fs", Double(samples.count) / 16_000 / 60, Date().timeIntervalSince(started)))
        default:
            fail("unknown command \(args[0])")
        }
    } catch {
        fail("error: \(error.localizedDescription)")
    }
    done.signal()
}
done.wait()
