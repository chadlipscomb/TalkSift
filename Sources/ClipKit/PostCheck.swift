import Foundation
import NaturalLanguage

/// Finds people's names said aloud in the transcript. Runs on this Mac.
public enum NameSpotter {
    /// Names said in each line, keyed by utterance index. Lines with none are
    /// left out. `known` are the speakers' own names, which are matched even
    /// when the language model does not take them for names.
    public static func mentions(in utterances: [Utterance], known: [String]) -> [Int: [String]] {
        let knownFirsts = Set(known.compactMap(firstName).filter { $0.count >= 3 })
        let tagger = NLTagger(tagSchemes: [.nameType])
        var result: [Int: [String]] = [:]
        for utterance in utterances {
            var found: [String] = []
            let text = utterance.text
            tagger.string = text
            tagger.enumerateTags(
                in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                options: [.omitWhitespace, .omitPunctuation, .joinNames]
            ) { tag, range in
                if tag == .personalName {
                    let name = String(text[range]).trimmingCharacters(in: .whitespaces)
                    let parts = name.split(separator: " ").map(String.init)
                    if parts.count > 1, parts.contains(where: knownFirsts.contains) {
                        // Two speakers named in a row ("Priya, Sam") are two names, not one.
                        found += parts.filter { $0.count >= 3 && !notNames.contains($0) }
                    } else if name.count >= 3, name.first?.isUppercase == true, !notNames.contains(name) {
                        found.append(name)
                    }
                }
                return true
            }
            if !knownFirsts.isEmpty {
                for word in text.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }) {
                    var word = String(word)
                    for suffix in ["'s", "’s"] where word.hasSuffix(suffix) { word.removeLast(2) }
                    if knownFirsts.contains(word), !found.contains(where: { firstName($0) == word }) { found.append(word) }
                }
            }
            if !found.isEmpty { result[utterance.id] = unique(found) }
        }
        return result
    }

    /// Capitalised openers the language model sometimes takes for names.
    static let notNames: Set<String> = [
        "Sorry", "Thanks", "Thank", "Yeah", "Yes", "Okay", "Well", "Right", "Wow", "Hey", "Hello", "Sure", "Please",
        "God", "Lord", "Jesus", "Gosh", "Man", "Mom", "Dad", "Honey", "Zoom", "Google",
    ]

    /// "Dana Whitfield" -> "Dana".
    static func firstName(_ name: String) -> String? {
        name.split(separator: " ").first.map(String.init)
    }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }
}

/// Something to look at before a clip is posted.
public enum PostFlag: Sendable, Equatable, Hashable {
    /// A person's name is said aloud at this line.
    case spokenName(name: String, line: Int)
    /// Someone not marked as fine to show talks for this long.
    case speaker(key: String, seconds: Double)
    /// Much of the clip is in one already marked as posted.
    case alreadyPosted(title: String)

    public func text(in project: Project) -> String {
        switch self {
        case .spokenName(let name, let line):
            let at = project.utterances.indices.contains(line) ? " at \(TimeFormat.clock(project.utterances[line].start))" : ""
            return "“\(name)” is said aloud\(at)"
        case .speaker(let key, let seconds):
            return "\(project.displayName(for: key)) is not marked OK to show (talks for \(TimeFormat.length(max(1, seconds))))"
        case .alreadyPosted(let title):
            return "Overlaps “\(title)”, which is already posted"
        }
    }
}

public enum PostCheck {
    /// Everything worth a look before `clip` goes out.
    ///
    /// The people check only runs once someone in the recording has been
    /// marked OK to show; before that nobody is flagged for appearing. A name
    /// said aloud is not flagged when it belongs to someone marked OK.
    public static func flags(for clip: Conversation, in project: Project, mentions: [Int: [String]]) -> [PostFlag] {
        var flags: [PostFlag] = []
        if let twin = project.postedTwin(of: clip) { flags.append(.alreadyPosted(title: twin.title)) }

        let ok = project.okSpeakers
        if let ok {
            let talk = project.talkTime(in: clip)
            for speaker in project.speakers(in: clip) where !ok.contains(speaker) {
                flags.append(.speaker(key: speaker, seconds: talk[speaker] ?? 0))
            }
        }

        let okFirsts = Set((ok ?? []).compactMap { project.speakerNames[$0] }.compactMap(NameSpotter.firstName))
        var seen = Set<String>()
        for utterance in project.utterances(in: clip) {
            for name in mentions[utterance.id] ?? [] {
                if let first = NameSpotter.firstName(name), okFirsts.contains(first) { continue }
                // One flag per name: the first time it is said.
                if seen.insert(name).inserted { flags.append(.spokenName(name: name, line: utterance.id)) }
            }
        }
        return flags
    }
}

/// Names remembered as fine to show, so the same people need not be marked
/// again in every recording.
public enum TrustedNames {
    static let key = "okNames"

    public static var all: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    public static func set(_ name: String, trusted: Bool) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var names = all
        if trusted { names.insert(name) } else { names.remove(name) }
        UserDefaults.standard.set(names.sorted(), forKey: key)
    }

    /// The speakers of `project` whose names are remembered, or nil if none.
    public static func speakers(in project: Project) -> Set<String>? {
        let names = all
        let matches = project.speakers.filter { key in project.speakerNames[key].map(names.contains) ?? false }
        return matches.isEmpty ? nil : Set(matches)
    }
}

/// The text file written beside an exported clip: where it came from and what
/// is said in it, for whoever writes the post.
public enum ClipNotes {
    public static func text(for clip: Conversation, in project: Project, flags: [PostFlag] = []) -> String {
        let range = project.timeRange(for: clip)
        let recording = URL(fileURLWithPath: project.sourcePath).lastPathComponent
        var lines: [String] = [clip.title, ""]
        lines.append("From: \(recording)")
        lines.append(
            "Time: \(TimeFormat.clock(range.lowerBound))–\(TimeFormat.clock(range.upperBound)) (\(TimeFormat.length(range.upperBound - range.lowerBound)))")
        let speakers = project.speakers(in: clip).map { project.displayName(for: $0) }
        if !speakers.isEmpty { lines.append("Speakers: \(speakers.joined(separator: ", "))") }
        if let search = project.searches.first(where: { $0.clips.contains { $0.id == clip.id } }) {
            lines.append(search.isShortlist ? "Found by: the shortlist" : "Found by asking: \(search.question)")
        }
        if !clip.summary.isEmpty { lines.append("About: \(clip.summary)") }
        if !flags.isEmpty {
            lines.append("")
            lines.append("Check before posting:")
            lines.append(contentsOf: flags.map { "- \($0.text(in: project))" })
        }
        lines.append("")
        lines.append("Transcript")
        lines.append("")
        // One paragraph per speaker turn.
        var speaker: String?
        var paragraph: [String] = []
        func flush() {
            guard let speaker, !paragraph.isEmpty else { return }
            lines.append("\(project.displayName(for: speaker)): \(paragraph.joined(separator: " "))")
            lines.append("")
        }
        for utterance in project.utterances(in: clip) {
            if utterance.speaker != speaker {
                flush()
                speaker = utterance.speaker
                paragraph = []
            }
            paragraph.append(utterance.text)
        }
        flush()
        return lines.joined(separator: "\n")
    }

    /// "03 Title.mp4" -> "03 Title.txt", in the same folder.
    public static func url(beside clip: URL) -> URL {
        clip.deletingPathExtension().appendingPathExtension("txt")
    }
}
