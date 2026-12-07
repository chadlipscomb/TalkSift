import AVFoundation
import CryptoKit
import Foundation

public enum AnalysisStage: Int, CaseIterable, Sendable {
    case audio
    case transcribe
    case speakers
    case conversations

    public var title: String {
        switch self {
        case .audio: return "Reading audio"
        case .transcribe: return "Transcribing"
        case .speakers: return "Identifying speakers"
        case .conversations: return "Finding conversations"
        }
    }
}

public struct AnalysisProgress: Sendable, Equatable {
    public var stage: AnalysisStage
    /// 0...1 within the stage, or nil when it cannot be measured.
    public var fraction: Double?
    public var note: String?

    public init(stage: AnalysisStage, fraction: Double? = nil, note: String? = nil) {
        self.stage = stage
        self.fraction = fraction
        self.note = note
    }
}

public enum AnalyzerError: LocalizedError {
    case noSpeech

    public var errorDescription: String? { "No speech was found in this recording." }
}

/// Runs the whole pipeline: audio -> words + speakers -> utterances -> conversations.
public enum Analyzer {
    public typealias ProgressHandler = @Sendable (AnalysisProgress) -> Void

    public static func analyze(
        url: URL, limits: LengthLimits = .saved, progress: @escaping ProgressHandler = { _ in }
    ) async throws -> Project {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds

        progress(.init(stage: .audio, fraction: 0))
        let samples = try await AudioExtractor.samples(from: asset) { progress(.init(stage: .audio, fraction: $0)) }
        try Task.checkCancellation()

        let downloadNote = "Downloading speech models (first run only)"
        let loadNote = "Loading speech models"
        progress(.init(stage: .transcribe))
        let words = try await SpeechEngine.transcribe(samples: samples) { phase in
            switch phase {
            case .preparingModels(let f, let downloading):
                progress(.init(stage: .transcribe, fraction: downloading ? f : nil, note: downloading ? downloadNote : loadNote))
            case .working(let f): progress(.init(stage: .transcribe, fraction: f))
            }
        }
        try Task.checkCancellation()
        guard !words.isEmpty else { throw AnalyzerError.noSpeech }

        progress(.init(stage: .speakers))
        let segments = try await SpeechEngine.diarize(samples: samples) { phase in
            switch phase {
            case .preparingModels: progress(.init(stage: .speakers, note: loadNote))
            case .working(let f): progress(.init(stage: .speakers, fraction: f))
            }
        }
        try Task.checkCancellation()

        let utterances = TranscriptBuilder.build(words: words, segments: segments)
        guard !utterances.isEmpty else { throw AnalyzerError.noSpeech }

        progress(.init(stage: .conversations))
        var project = Project(
            sourcePath: url.path, duration: duration.isFinite ? duration : (utterances.last?.end ?? 0),
            utterances: utterances, conversations: [], conversationSource: .pauses)
        try await findConversations(in: &project, limits: limits)
        return project
    }

    /// Fills in `project.conversations`, with Claude when a key is available and
    /// by pauses otherwise. Speaker names the user already set are kept.
    public static func findConversations(in project: inout Project, limits: LengthLimits = .saved) async throws {
        do {
            let result = try await Assistant.conversations(utterances: project.utterances, limits: limits)
            project.conversations = result.conversations
            project.speakerNames = result.speakerNames.merging(project.speakerNames) { _, mine in mine }
            project.conversationSource = .claude
            project.fallbackReason = nil
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            project.conversations = ConversationFinder.splitOnPauses(project.utterances, limits: limits)
            project.conversationSource = .pauses
            project.fallbackReason = error.localizedDescription
        }
    }
}

/// Caches analyzed projects so reopening a recording is instant and edits stick.
public enum ProjectStore {
    public static var directory: URL {
        // `defaults write <bundle id> projectsFolder <path>` keeps a test copy
        // of the app away from the real cache.
        if let override = UserDefaults.standard.string(forKey: "projectsFolder"), !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("TalkSift/Projects", isDirectory: true)
    }

    /// Identifies a recording by path, size and modification time, so a file
    /// that is replaced in place is analyzed again.
    static func key(for url: URL) -> String {
        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let digest = SHA256.hash(data: Data("\(url.path)|\(size)|\(Int(modified))".utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    public static func file(for url: URL) -> URL {
        directory.appendingPathComponent(key(for: url) + ".json")
    }

    public static func load(for url: URL) -> Project? {
        load(file: file(for: url))
    }

    public static func load(file: URL) -> Project? {
        guard let data = try? Data(contentsOf: file),
            let project = try? JSONDecoder().decode(Project.self, from: data),
            project.version == Project.currentVersion, !project.utterances.isEmpty
        else { return nil }
        return project
    }

    public static func save(_ project: Project, for url: URL) {
        save(project, toFile: file(for: url))
    }

    public static func save(_ project: Project, toFile file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(project).write(to: file, options: .atomic)
    }

    /// Every cached project file.
    public static func allFiles(in directory: URL = ProjectStore.directory) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
    }

    public static func remove(for url: URL) {
        try? FileManager.default.removeItem(at: file(for: url))
    }
}
