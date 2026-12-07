import Foundation
import UniformTypeIdentifiers

/// One clip in the library: a conversation or found moment from any
/// recording, with where it stands.
public struct LibraryEntry: Identifiable, Sendable, Equatable {
    public var clip: Conversation
    public var status: ClipStatus
    /// The recording it comes from.
    public var recording: URL
    public var recordingExists: Bool
    /// The cached project it was read from.
    public var cacheFile: URL
    public var range: ClosedRange<Double>
    /// Display names of who talks in it.
    public var speakers: [String]
    /// The question that found it, if it is a found moment.
    public var question: String?
    public var lastExport: ExportRecord?
    public var postedOn: Date?
    /// Everything searchable about it, lowercased.
    var haystack: String

    public var id: UUID { clip.id }
    public var length: Double { range.upperBound - range.lowerBound }
    public var recordingName: String { recording.deletingPathExtension().lastPathComponent }

    /// Most recent thing that happened to it, for sorting.
    public var touched: Date { postedOn ?? lastExport?.date ?? .distantPast }
}

/// Every clip across every analyzed recording.
public enum Library {
    public enum Scope: String, CaseIterable, Sendable, Identifiable {
        /// Kept, exported or posted.
        case active
        case candidates
        case exported
        case posted
        /// Every conversation and moment, decided or not.
        case everything

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .active: return "In progress"
            case .candidates: return "Candidates"
            case .exported: return "Exported"
            case .posted: return "Posted"
            case .everything: return "Everything"
            }
        }

        func includes(_ status: ClipStatus) -> Bool {
            switch self {
            case .active: return status == .candidate || status == .exported || status == .posted
            case .candidates: return status == .candidate
            case .exported: return status == .exported
            case .posted: return status == .posted
            case .everything: return true
            }
        }
    }

    /// The cached projects worth showing: one per recording. A recording that
    /// was replaced on disk leaves its old cache behind; the cache matching
    /// the file as it is now wins, else the newest.
    public static func projects(in directory: URL = ProjectStore.directory) -> [(project: Project, file: URL)] {
        var best: [String: (project: Project, file: URL, current: Bool, modified: Date)] = [:]
        for file in ProjectStore.allFiles(in: directory) {
            guard let project = ProjectStore.load(file: file) else { continue }
            let source = URL(fileURLWithPath: project.sourcePath)
            let current = ProjectStore.key(for: source) + ".json" == file.lastPathComponent
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if let have = best[project.sourcePath], have.current || (!current && have.modified >= modified) { continue }
            best[project.sourcePath] = (project, file, current, modified)
        }
        return best.values.map { ($0.project, $0.file) }.sorted { $0.project.sourcePath < $1.project.sourcePath }
    }

    public static func entries(in directory: URL = ProjectStore.directory) -> [LibraryEntry] {
        projects(in: directory).flatMap { entries(of: $0.project, file: $0.file) }
    }

    public static func entries(of project: Project, file: URL) -> [LibraryEntry] {
        let recording = URL(fileURLWithPath: project.sourcePath)
        let exists = FileManager.default.fileExists(atPath: recording.path)
        var entries: [LibraryEntry] = []
        func add(_ clip: Conversation, question: String?) {
            let speakers = project.speakers(in: clip).map { project.displayName(for: $0) }
            let words = project.utterances(in: clip).map(\.text).joined(separator: " ")
            let haystack = [clip.title, clip.summary, speakers.joined(separator: " "), recording.lastPathComponent, question ?? "", words]
                .joined(separator: "\n").lowercased()
            entries.append(
                LibraryEntry(
                    clip: clip, status: project.status(of: clip.id), recording: recording, recordingExists: exists,
                    cacheFile: file, range: project.timeRange(for: clip), speakers: speakers, question: question,
                    lastExport: project.exports[clip.id]?.last, postedOn: project.posted[clip.id], haystack: haystack))
        }
        for search in project.searches {
            for clip in search.clips { add(clip, question: search.question) }
        }
        for conversation in project.conversations { add(conversation, question: nil) }
        return entries
    }

    /// Narrows to a scope and to entries containing every word of `query`.
    /// Sorted by what happened most recently, then by recording and position.
    public static func filter(_ entries: [LibraryEntry], scope: Scope, query: String) -> [LibraryEntry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return entries
            .filter { entry in scope.includes(entry.status) && words.allSatisfy { entry.haystack.contains($0) } }
            .sorted { a, b in
                if a.touched != b.touched { return a.touched > b.touched }
                if a.recording != b.recording { return a.recording.path < b.recording.path }
                return a.range.lowerBound < b.range.lowerBound
            }
    }

    /// Marks a clip posted (or not) in a recording that is not open.
    public static func setPosted(_ posted: Bool, clip id: UUID, cacheFile: URL, on date: Date = Date()) {
        guard var project = ProjectStore.load(file: cacheFile) else { return }
        project.posted[id] = posted ? date : nil
        ProjectStore.save(project, toFile: cacheFile)
    }

    /// Paths of every clip the app has written, so a folder that is both
    /// watched and exported to does not feed on itself.
    public static func exportedPaths(in directory: URL = ProjectStore.directory) -> Set<String> {
        var paths = Set<String>()
        for file in ProjectStore.allFiles(in: directory) {
            guard let project = ProjectStore.load(file: file) else { continue }
            for records in project.exports.values { for record in records { paths.insert(record.path) } }
        }
        return paths
    }
}

/// A folder the app keeps an eye on: recordings that land in it are analyzed
/// without being opened.
public enum WatchFolder {
    public static let key = "watchFolder"

    public static var folder: URL? {
        guard let path = UserDefaults.standard.string(forKey: key), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Recordings directly inside `folder`, newest first.
    public static func recordings(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { url in
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                    let type = UTType(filenameExtension: url.pathExtension)
                else { return false }
                return type.conforms(to: .movie) || type.conforms(to: .audio)
            }
            .sorted { modified($0) > modified($1) }
    }

    /// Recordings that have no analysis yet and have stopped growing: their
    /// size is the same as at the previous look, so a file still being copied
    /// or recorded is left alone. `sizes` carries the sizes between looks.
    public static func ready(in folder: URL, sizes: inout [String: Int64], ignoring: Set<String> = []) -> [URL] {
        var ready: [URL] = []
        var seen: [String: Int64] = [:]
        for url in recordings(in: folder) where !ignoring.contains(url.path) {
            guard ProjectStore.load(for: url) == nil else { continue }
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            seen[url.path] = size
            if size > 0, sizes[url.path] == size { ready.append(url) }
        }
        sizes = seen
        return ready
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
}

/// What happens by itself once a recording has been analyzed: the shortlist,
/// and the questions the user saved.
public enum AutoSteps {
    public static let questionsKey = "savedQuestions"
    public static let askKey = "autoAskSaved"
    public static let shortlistKey = "autoShortlist"

    public enum Step: Sendable, Equatable {
        case shortlist
        case question(String)
    }

    public static var savedQuestions: [String] {
        get { UserDefaults.standard.stringArray(forKey: questionsKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: questionsKey) }
    }

    /// On unless the user turned it off.
    static func isOn(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? true : UserDefaults.standard.bool(forKey: key)
    }

    /// The steps `project` has not had yet.
    public static func pending(for project: Project) -> [Step] {
        var steps: [Step] = []
        if isOn(shortlistKey), !project.searches.contains(where: \.isShortlist) { steps.append(.shortlist) }
        if isOn(askKey) {
            let asked = Set(project.searches.map { $0.question.lowercased() })
            steps += savedQuestions.filter { !asked.contains($0.lowercased()) }.map(Step.question)
        }
        return steps
    }

    public static func perform(_ step: Step, on project: Project) async throws -> Search {
        switch step {
        case .shortlist: return try await Assistant.shortlist(shortlistRequest(for: project), for: project)
        case .question(let question): return try await Assistant.ask(question, about: project)
        }
    }

    /// The saved clip length, and the people marked OK to show if any are.
    public static func shortlistRequest(for project: Project) -> MomentFinder.ShortlistRequest {
        MomentFinder.ShortlistRequest(
            limits: .savedForClips, count: 10, featuring: project.speakers.filter { project.okSpeakers?.contains($0) ?? false })
    }

    /// Runs every pending step, adding what each finds. A step that fails is
    /// skipped; the rest still run. Returns how many failed.
    @discardableResult
    public static func runAll(on project: inout Project) async -> Int {
        var failures = 0
        for step in pending(for: project) {
            if Task.isCancelled { break }
            do {
                let search = try await perform(step, on: project)
                project.searches.insert(search, at: 0)
            } catch {
                failures += 1
            }
        }
        return failures
    }
}
