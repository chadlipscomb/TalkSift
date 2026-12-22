import AVFoundation
import AppKit
import ClipKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum Screen {
    case welcome
    case analyzing
    case ready
}

/// A pass through one list of clips, deciding on each in turn.
struct ReviewSession: Equatable {
    var queue: [Conversation.ID]
    /// What the list is, for the bar: a question, or "Conversations".
    var name: String
    var finished = false
}

enum ExportState: Equatable {
    case idle
    case running(done: Int, total: Int, fraction: Double)
    case finished([URL])
    case failed(String)
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var screen: Screen = .welcome
    var sourceURL: URL?
    var project: Project? {
        didSet { conversationStarts = project.map { p in p.conversations.map { p.timeRange(for: $0).lowerBound } } ?? [] }
    }

    // Analysis
    var progress: AnalysisProgress?
    var analysisError: String?
    var isRefinding = false

    // Selection and playback. The player always holds the whole recording;
    // a conversation is a region of its timeline.
    /// The conversation under the playhead, or a found moment the user
    /// clicked. Setting it from the UI jumps there.
    var selection: Conversation.ID? {
        didSet {
            guard selection != oldValue, !followingPlayhead, let project, let clip = selectedClip else { return }
            seek(to: project.timeRange(for: clip).lowerBound, play: autoplayOnSelect)
        }
    }
    /// Conversations and found moments ticked for export. Kept with the
    /// recording, so the ticks are still there next time it is opened.
    var checked: Set<Conversation.ID> { project?.kept ?? [] }

    // Asking Claude for moments
    var isAsking = false
    var askError: String?
    /// What is being asked right now, when it was not typed by the user.
    var askNote: String?
    /// The tab the Settings window shows.
    var settingsTab = "clips"
    /// Whether there is a way to reach Claude. Kept here so views need not
    /// look in the Keychain each time they draw.
    private(set) var isClaudeConnected = ClaudeAccess.resolve() != .none
    /// Bumped by the menu command to put the cursor in the question field.
    var askFocus = 0
    /// Questions worth asking of every recording.
    var savedQuestions: [String] = AutoSteps.savedQuestions {
        didSet { AutoSteps.savedQuestions = savedQuestions }
    }

    /// The review pass in progress, if any.
    private(set) var review: ReviewSession?
    /// Names said aloud, by transcript line. Filled in after a recording opens.
    private(set) var nameMentions: [Int: [String]] = [:]
    /// A clip to select once the recording being opened is showing.
    private var pendingSelection: Conversation.ID?
    private var keyMonitor: Any?

    // Export options, remembered between launches.
    var exportVertical = UserDefaults.standard.bool(forKey: "exportVertical") {
        didSet { UserDefaults.standard.set(exportVertical, forKey: "exportVertical") }
    }
    var exportHideNames = UserDefaults.standard.bool(forKey: "exportHideNames") {
        didSet { UserDefaults.standard.set(exportHideNames, forKey: "exportHideNames") }
    }
    /// Write a text file with the transcript beside each clip.
    static var writesNotes: Bool {
        UserDefaults.standard.object(forKey: "exportNotes") == nil ? true : UserDefaults.standard.bool(forKey: "exportNotes")
    }
    let player = AVPlayer()
    var isPlaying = false
    /// Playhead position in the recording, in seconds.
    private(set) var playhead: Double = 0
    /// Index of the utterance being spoken right now.
    private(set) var currentUtterance: Int?
    /// Width over height of the recording's picture; nil for audio-only files.
    private(set) var videoAspect: Double?
    /// True while the user drags on the timeline.
    var isScrubbing = false
    var rate: Float = 1 {
        didSet {
            player.defaultRate = rate
            if player.rate != 0 { player.rate = rate }
        }
    }

    var exportState: ExportState = .idle
    /// Bumped when the export destination changes, so views re-read it.
    private(set) var exportFolderRevision = 0

    private var asset: AVURLAsset?
    private var analysisTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var askTask: Task<Void, Never>?
    private var conversationStarts: [Double] = []
    private var autoplayOnSelect = true
    private var followingPlayhead = false
    private var seeksInFlight = 0
    private var timeObserver: Any?
    private var rateObservation: NSKeyValueObservation?

    init() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.playerTicked(time.seconds) }
        }
        rateObservation = player.observe(\.rate) { [weak self] player, _ in
            let playing = player.rate != 0
            Task { @MainActor in self?.isPlaying = playing }
        }
    }

    // MARK: Opening and analysis

    static let openableTypes: [UTType] = [.movie, .audio]

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.openableTypes
        panel.allowsMultipleSelection = false
        panel.message = "Choose a call or stream recording"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    /// Opens a recording, or just jumps to `clip` if it is already open.
    func open(_ url: URL, selecting clip: Conversation.ID? = nil) {
        if url == sourceURL, screen == .ready {
            if let clip, project?.clip(clip) != nil { selection = clip }
            return
        }
        Inbox.shared.yield(url)
        closeRecording()
        pendingSelection = clip
        sourceURL = url
        let asset = AVURLAsset(url: url)
        self.asset = asset
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        Recents.add(url)
        Task {
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                let (size, transform) = try? await track.load(.naturalSize, .preferredTransform)
            else { return }
            let shown = size.applying(transform)
            guard sourceURL == url, shown.height != 0 else { return }
            videoAspect = abs(shown.width / shown.height)
        }
        if let cached = ProjectStore.load(for: url) {
            show(cached)
        } else {
            analyze()
        }
    }

    func analyze() {
        guard let url = sourceURL else { return }
        analysisTask?.cancel()
        analysisError = nil
        progress = AnalysisProgress(stage: .audio, fraction: 0)
        screen = .analyzing
        analysisTask = Task {
            do {
                let project = try await Analyzer.analyze(url: url) { update in
                    Task { @MainActor in
                        guard self.sourceURL == url, self.screen == .analyzing else { return }
                        self.progress = update
                    }
                }
                guard !Task.isCancelled, sourceURL == url else { return }
                ProjectStore.save(project, for: url)
                show(project)
                runAutoSteps()
            } catch is CancellationError {
            } catch {
                guard sourceURL == url else { return }
                analysisError = error.localizedDescription
            }
        }
    }

    func reanalyze() {
        guard let url = sourceURL else { return }
        player.pause()
        ProjectStore.remove(for: url)
        project = nil
        analyze()
    }

    func closeRecording() {
        analysisTask?.cancel()
        exportTask?.cancel()
        askTask?.cancel()
        isAsking = false
        askError = nil
        askNote = nil
        endReview()
        nameMentions = [:]
        pendingSelection = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        project = nil
        sourceURL = nil
        asset = nil
        videoAspect = nil
        selection = nil
        currentUtterance = nil
        playhead = 0
        exportState = .idle
        analysisError = nil
        screen = .welcome
    }

    private func show(_ project: Project) {
        var project = project
        // People already marked OK in other recordings are OK here too.
        if project.okSpeakers == nil, let remembered = TrustedNames.speakers(in: project), let url = sourceURL {
            project.okSpeakers = remembered
            ProjectStore.save(project, for: url)
        }
        self.project = project
        screen = .ready
        exportState = .idle
        isClaudeConnected = ClaudeAccess.resolve() != .none
        endReview()
        // Park on the first conversation (or the clip asked for) without
        // starting playback: nothing should make noise until the user clicks.
        autoplayOnSelect = false
        selection = nil
        selection = pendingSelection.flatMap { project.clip($0)?.id } ?? project.conversations.first?.id
        pendingSelection = nil
        autoplayOnSelect = true
        spotNames()
    }

    /// Finds the names said aloud, off the main thread.
    private func spotNames() {
        guard let project, let url = sourceURL else { return }
        let utterances = project.utterances
        let known = project.speakers.compactMap { project.speakerNames[$0] }.filter { !$0.isEmpty }
        Task {
            let found = await Task.detached { NameSpotter.mentions(in: utterances, known: known) }.value
            guard sourceURL == url else { return }
            nameMentions = found
        }
    }

    /// Runs conversation finding again on the existing transcript.
    func refindConversations() {
        guard var working = project, let url = sourceURL, !isRefinding else { return }
        isRefinding = true
        Task {
            defer { isRefinding = false }
            do {
                try await Analyzer.findConversations(in: &working)
            } catch { return }
            guard sourceURL == url else { return }
            ProjectStore.save(working, for: url)
            player.pause()
            show(working)
            // Whatever went wrong before, Claude answered this time: an old
            // complaint is out of date, and the steps that follow an
            // analysis can run now if they could not then.
            if working.conversationSource == .claude {
                askError = nil
                runAutoSteps()
            }
        }
    }

    /// A key was saved or removed in Settings. An open recording that had
    /// to make do without Claude gets what it missed, without being asked.
    func claudeAccessChanged() {
        isClaudeConnected = ClaudeAccess.resolve() != .none
        askError = nil
        guard isClaudeConnected, screen == .ready, let project else { return }
        if project.conversationSource == .pauses {
            // Finding conversations again replaces them, so it only happens
            // by itself while nothing has been decided about the old ones.
            let decided = project.kept.union(project.rejected).union(project.exports.keys).union(project.posted.keys)
            if decided.isDisjoint(with: project.conversations.map(\.id)) { refindConversations() }
        } else {
            runAutoSteps()
        }
    }

    // MARK: Conversations

    var conversations: [Conversation] { project?.conversations ?? [] }
    var duration: Double { project?.duration ?? 0 }

    var searches: [Search] { project?.searches ?? [] }

    /// The selected conversation or found moment.
    var selectedClip: Conversation? { project?.clip(selection) }

    /// The list a clip belongs to: all conversations, or one question's moments.
    private func siblings(of id: Conversation.ID?) -> [Conversation] {
        guard let id, let project else { return [] }
        if project.conversations.contains(where: { $0.id == id }) { return project.conversations }
        return project.searches.first { $0.clips.contains { $0.id == id } }?.clips ?? []
    }

    func isMoment(_ id: Conversation.ID?) -> Bool {
        guard let id else { return false }
        return searches.contains { $0.clips.contains { $0.id == id } }
    }

    /// Position in its own list, from 1.
    func number(of clip: Conversation) -> Int {
        (siblings(of: clip.id).firstIndex { $0.id == clip.id } ?? 0) + 1
    }

    func duration(of conversation: Conversation) -> Double {
        guard let range = project?.timeRange(for: conversation) else { return 0 }
        return range.upperBound - range.lowerBound
    }

    /// Where each conversation sits on the timeline, as fractions of the
    /// recording. Regions run start to next start, so they tile the whole bar.
    var timelineRegions: [(id: Conversation.ID, from: Double, to: Double)] {
        guard duration > 0 else { return [] }
        return conversations.enumerated().map { i, c in
            let from = i == 0 ? 0 : conversationStarts[i]
            let to = i + 1 < conversationStarts.count ? conversationStarts[i + 1] : duration
            return (c.id, from / duration, to / duration)
        }
    }

    /// Where found moments sit on the timeline. They can overlap each other
    /// and cut across conversations, so they are drawn as their own strip.
    var momentRegions: [(id: Conversation.ID, from: Double, to: Double)] {
        guard let project, duration > 0 else { return [] }
        return project.searches.flatMap(\.clips).map { clip in
            let range = project.timeRange(for: clip)
            return (clip.id, range.lowerBound / duration, range.upperBound / duration)
        }
    }

    private func edit(_ change: (inout Project) -> Void) {
        guard var working = project, let url = sourceURL else { return }
        change(&working)
        working.pruneStatus()
        project = working
        ProjectStore.save(working, for: url)
        updateCurrent(at: playhead)
    }

    func setTitle(_ title: String, for id: Conversation.ID) {
        edit { p in
            if let i = p.conversations.firstIndex(where: { $0.id == id }) {
                p.conversations[i].title = title
                return
            }
            for s in p.searches.indices {
                if let i = p.searches[s].clips.firstIndex(where: { $0.id == id }) { p.searches[s].clips[i].title = title }
            }
        }
    }

    // MARK: Asking

    /// Asks Claude which stretches of the recording answer `question`. The
    /// moments it finds are listed above the conversations.
    func ask(_ question: String) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        run([.question(question)], showing: true)
    }

    /// Has Claude pick the clips that stand best on their own, best first,
    /// at the clip length chosen in Settings.
    func shortlist() {
        run([.shortlist], showing: true)
    }

    /// The shortlist and saved questions this recording has not had yet.
    /// Runs after a fresh analysis; what turns up appears in the list without
    /// moving the selection.
    func runAutoSteps() {
        // With no way to reach Claude there is nothing to try, and the
        // notice above the list already says so.
        guard let project, isClaudeConnected else { return }
        let steps = AutoSteps.pending(for: project)
        if !steps.isEmpty { run(steps, showing: false) }
    }

    private func run(_ steps: [AutoSteps.Step], showing: Bool) {
        guard !isAsking, project != nil, let url = sourceURL else { return }
        isAsking = true
        askError = nil
        askTask = Task {
            defer {
                isAsking = false
                askNote = nil
            }
            for step in steps {
                guard !Task.isCancelled, sourceURL == url, let project else { return }
                switch step {
                case .shortlist: askNote = "Shortlisting the best clips…"
                case .question(let question): askNote = showing ? nil : "Asking “\(question)”…"
                }
                do {
                    let search = try await AutoSteps.perform(step, on: project)
                    guard !Task.isCancelled, sourceURL == url else { return }
                    edit { p in
                        if search.isShortlist {
                            // A new shortlist replaces the old one, except for
                            // clips the user already acted on.
                            let acted = Set(p.allClips.map(\.id).filter { ![.open, .rejected].contains(p.status(of: $0)) })
                            for i in p.searches.indices where p.searches[i].isShortlist {
                                p.searches[i].question = "Earlier shortlist"
                                p.searches[i].clips.removeAll { !acted.contains($0.id) }
                            }
                            p.searches.removeAll { $0.isShortlist && $0.clips.isEmpty }
                        }
                        p.searches.insert(search, at: 0)
                    }
                    // Show the first one straight away.
                    if showing, let first = search.clips.first { selection = first.id }
                } catch is CancellationError {
                    return
                } catch {
                    guard sourceURL == url else { return }
                    askError = error.localizedDescription
                }
            }
        }
    }

    func removeSearch(_ id: Search.ID) {
        edit { $0.searches.removeAll { $0.id == id } }
    }

    func setChecked(_ search: Search, _ on: Bool) {
        edit { p in
            for clip in search.clips {
                if on {
                    p.kept.insert(clip.id)
                    p.rejected.remove(clip.id)
                } else {
                    p.kept.remove(clip.id)
                }
            }
        }
        if case .finished = exportState { exportState = .idle }
    }

    func isSaved(_ question: String) -> Bool {
        savedQuestions.contains { $0.caseInsensitiveCompare(question) == .orderedSame }
    }

    func setSaved(_ question: String, _ on: Bool) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        savedQuestions.removeAll { $0.caseInsensitiveCompare(question) == .orderedSame }
        if on { savedQuestions.append(question) }
    }

    func renameSpeaker(_ speaker: String, to name: String) {
        edit { $0.speakerNames[speaker] = name.trimmingCharacters(in: .whitespacesAndNewlines) }
        spotNames()
    }

    // MARK: People and the check before posting

    /// True once someone in this recording has been marked OK to show.
    var peopleCheckIsOn: Bool { project?.okSpeakers != nil }

    func isOK(_ speaker: String) -> Bool { project?.okSpeakers?.contains(speaker) ?? false }

    /// Marks a speaker as fine (or not) to show in clips. A named speaker is
    /// remembered for other recordings.
    func setOK(_ speaker: String, _ ok: Bool) {
        edit { p in
            var marked = p.okSpeakers ?? []
            if ok { marked.insert(speaker) } else { marked.remove(speaker) }
            p.okSpeakers = marked.isEmpty ? nil : marked
        }
        if let name = project?.speakerNames[speaker], !name.isEmpty { TrustedNames.set(name, trusted: ok) }
    }

    /// What to look at before this clip is posted.
    func flags(for clip: Conversation) -> [PostFlag] {
        guard let project else { return [] }
        return PostCheck.flags(for: clip, in: project, mentions: nameMentions)
    }

    func status(of id: Conversation.ID) -> ClipStatus { project?.status(of: id) ?? .open }

    func setPosted(_ id: Conversation.ID, _ posted: Bool) {
        edit { $0.posted[id] = posted ? Date() : nil }
    }

    func setRejected(_ id: Conversation.ID, _ rejected: Bool) {
        edit { p in
            if rejected {
                p.rejected.insert(id)
                p.kept.remove(id)
            } else {
                p.rejected.remove(id)
            }
        }
    }

    func revealLastExport(of id: Conversation.ID) {
        guard let path = project?.exports[id]?.last?.path, FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    // MARK: Review

    /// Starts deciding on the clips of one list, one after another: a
    /// question's moments, or the conversations when `search` is nil. Each
    /// clip plays on a loop until it is kept, rejected or skipped.
    func startReview(of search: Search? = nil) {
        guard let project, screen == .ready else { return }
        let clips = search?.clips ?? project.conversations
        guard !clips.isEmpty else { return }
        review = ReviewSession(queue: clips.map(\.id), name: search?.question ?? "Conversations")
        installKeyMonitor()
        let undecided = clips.filter { project.status(of: $0.id) == .open }.map(\.id)
        let start: Conversation.ID
        if let selection, undecided.contains(selection) {
            start = selection
        } else {
            start = undecided.first ?? clips[0].id
        }
        reviewShow(start)
    }

    /// Reviews the list the selected clip belongs to.
    func startReviewOfSelection() {
        startReview(of: searches.first { $0.clips.contains { $0.id == selection } })
    }

    func endReview() {
        review = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// How the review stands: decided so far, and how many clips in all.
    var reviewCounts: (kept: Int, rejected: Int, total: Int) {
        guard let review, let project else { return (0, 0, 0) }
        let statuses = review.queue.map { project.status(of: $0) }
        return (
            statuses.filter { [.candidate, .exported, .posted].contains($0) }.count,
            statuses.filter { $0 == .rejected }.count, statuses.count
        )
    }

    private func reviewShow(_ id: Conversation.ID) {
        guard let project, let clip = project.clip(id) else { return }
        review?.finished = false
        if selection == id {
            seek(to: project.timeRange(for: clip).lowerBound, play: true)
        } else {
            selection = id
        }
    }

    func reviewKeep() {
        guard let id = selection, review != nil else { return }
        setChecked(id, true)
        reviewAdvance()
    }

    func reviewReject() {
        guard let id = selection, review != nil else { return }
        setRejected(id, true)
        reviewAdvance()
    }

    /// On to the next clip nobody has decided on, looking past the end of the
    /// list back to the start. With none left, the review is finished.
    func reviewAdvance() {
        guard let review, let project else { return }
        let here = review.queue.firstIndex { $0 == selection } ?? -1
        let order = Array(review.queue[(here + 1)...]) + Array(review.queue[..<max(0, here)])
        if let next = order.first(where: { project.status(of: $0) == .open }) {
            reviewShow(next)
        } else {
            self.review?.finished = true
            player.pause()
        }
    }

    /// One step along the list without deciding anything.
    func reviewStep(_ offset: Int) {
        guard let review, let here = review.queue.firstIndex(where: { $0 == selection }) else { return }
        let target = here + offset
        guard review.queue.indices.contains(target) else { return }
        reviewShow(review.queue[target])
    }

    func reviewReplay() {
        guard let project, let clip = selectedClip else { return }
        seek(to: project.timeRange(for: clip).lowerBound, play: true)
    }

    /// Moves the clip's first line one sentence earlier or later, and plays
    /// from the new start.
    func nudgeStart(_ lines: Int) {
        guard let id = selection, let before = selectedClip else { return }
        edit { $0.moveStart(of: id, by: lines) }
        guard let project, let clip = project.clip(id), clip.first != before.first else {
            NSSound.beep()
            return
        }
        seek(to: project.timeRange(for: clip).lowerBound, play: true)
    }

    /// Moves the clip's last line one sentence earlier or later, and plays
    /// the last few seconds so the new ending can be heard.
    func nudgeEnd(_ lines: Int) {
        guard let id = selection, let before = selectedClip else { return }
        edit { $0.moveEnd(of: id, by: lines) }
        guard let project, let clip = project.clip(id), clip.last != before.last else {
            NSSound.beep()
            return
        }
        let range = project.timeRange(for: clip)
        seek(to: max(range.lowerBound, range.upperBound - 3), play: true)
    }

    /// While a review is on, single keys decide on the clip. They are caught
    /// before the list or the transcript sees them, but left alone while the
    /// cursor is in a text field.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors are called on the main thread.
            nonisolated(unsafe) let event = event
            let handled = MainActor.assumeIsolated { self?.handleReviewKey(event) ?? false }
            return handled ? nil : event
        }
    }

    private func handleReviewKey(_ event: NSEvent) -> Bool {
        guard let review, let window = event.window, window.identifier?.rawValue.hasPrefix("main") == true else { return false }
        if window.firstResponder is NSTextView { return false }
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return false }
        if event.keyCode == 53 {  // Escape
            endReview()
            return true
        }
        if review.finished {
            if event.keyCode == 36 { endReview() }
            return event.keyCode == 36
        }
        switch event.keyCode {
        case 36: reviewKeep()  // Return
        case 51: reviewReject()  // Delete
        default:
            switch event.charactersIgnoringModifiers {
            case "k", "K": reviewKeep()
            case "x", "X": reviewReject()
            case "l", "L": reviewAdvance()
            case "j", "J": reviewStep(-1)
            case "r", "R": reviewReplay()
            case "[": nudgeStart(-1)
            case "]": nudgeStart(1)
            case "{": nudgeEnd(-1)
            case "}": nudgeEnd(1)
            default: return false
            }
        }
        return true
    }

    /// Ends the conversation just before `utterance` and starts a new one there.
    func split(at utterance: Int) {
        edit { $0.split(at: utterance) }
    }

    func mergeWithNext(_ id: Conversation.ID) {
        edit { $0.mergeWithNext(id) }
    }

    func mergeWithPrevious(_ id: Conversation.ID) {
        guard let i = conversations.firstIndex(where: { $0.id == id }), i > 0 else { return }
        mergeWithNext(conversations[i - 1].id)
    }

    /// Previous or next in the list the selection belongs to.
    func selectNeighbour(_ offset: Int) {
        let list = siblings(of: selection)
        guard let i = list.firstIndex(where: { $0.id == selection }) else { return }
        let target = i + offset
        guard list.indices.contains(target) else { return }
        selection = list[target].id
    }

    // MARK: Ticking for export

    func isChecked(_ id: Conversation.ID) -> Bool { checked.contains(id) }

    func setChecked(_ id: Conversation.ID, _ on: Bool) {
        edit { p in
            if on {
                p.kept.insert(id)
                p.rejected.remove(id)
            } else {
                p.kept.remove(id)
            }
        }
        if case .finished = exportState { exportState = .idle }
    }

    func toggleCheckedSelection() {
        guard let id = selection else { return }
        setChecked(id, !checked.contains(id))
    }

    func checkAll() {
        edit { p in
            p.kept.formUnion(p.conversations.map(\.id))
            p.rejected.subtract(p.kept)
        }
    }

    func checkNone() { edit { $0.kept = [] } }

    /// What Export will write: everything ticked, in the order it happens, or
    /// the current clip when nothing is ticked.
    var exportTargets: [Conversation] {
        guard let project else { return [] }
        if checked.isEmpty { return selectedClip.map { [$0] } ?? [] }
        return (project.conversations + project.searches.flatMap(\.clips))
            .filter { checked.contains($0.id) }
            .sorted { ($0.first, $0.last) < ($1.first, $1.last) }
    }

    // MARK: Playback

    func togglePlay() {
        guard player.currentItem != nil else { return }
        if player.rate != 0 {
            player.pause()
        } else {
            if duration > 0, playhead >= duration - 0.15 { seek(to: 0) }
            player.play()
        }
    }

    /// Moves the playhead to a time in the recording. `precise` lands on the
    /// exact frame; scrubbing trades that for speed.
    func seek(to time: Double, play: Bool = false, precise: Bool = true) {
        let target = min(max(0, time), max(duration, 0))
        seeksInFlight += 1
        playhead = target
        updateCurrent(at: target)
        let tolerance = precise ? CMTime.zero : CMTime(seconds: 0.25, preferredTimescale: 600)
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance
        ) { [weak self] _ in
            Task { @MainActor in self?.seeksInFlight -= 1 }
        }
        if play { player.play() }
    }

    /// Timeline drags: `fraction` is 0...1 across the whole recording.
    func scrub(toFraction fraction: Double, finished: Bool) {
        isScrubbing = !finished
        seek(to: fraction * duration, precise: finished)
    }

    private func playerTicked(_ time: Double) {
        // While a seek is landing the player still reports the old position.
        guard time.isFinite, seeksInFlight == 0, !isScrubbing else { return }
        // A clip under review plays round and round.
        if let review, !review.finished, isPlaying, let project, let clip = selectedClip {
            let range = project.timeRange(for: clip)
            if time >= range.upperBound - 0.03 {
                seek(to: range.lowerBound, play: true)
                return
            }
        }
        playhead = time
        updateCurrent(at: time)
    }

    /// Keeps the highlighted transcript line and the selection in step with
    /// the playhead.
    private func updateCurrent(at time: Double) {
        guard let project, !project.conversations.isEmpty else { return }
        // Last conversation whose region has started.
        var index = 0
        for (i, start) in conversationStarts.enumerated() where start <= time + 0.001 { index = i }
        var current = project.conversations[index]

        // A found moment stays selected for as long as the playhead is in it.
        if let selected = selectedClip, isMoment(selected.id) {
            let range = project.timeRange(for: selected)
            if time >= range.lowerBound - 0.05, time <= range.upperBound { current = selected }
        }
        // The clip under review stays put wherever the playhead goes.
        if let review, !review.finished, let selected = selectedClip, review.queue.contains(selected.id) {
            current = selected
        }
        if current.id != selection {
            followingPlayhead = true
            selection = current.id
            followingPlayhead = false
        }

        // Last utterance that has started, by binary search.
        let utterances = project.utterances
        var lo = 0
        var hi = utterances.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if utterances[mid].start <= time + 0.05 { lo = mid + 1 } else { hi = mid }
        }
        // A clip's region opens a moment before its first words.
        let line = min(max(lo - 1, current.first), current.last)
        if line != currentUtterance { currentUtterance = line }
    }

    // MARK: Export

    var isExporting: Bool {
        if case .running = exportState { return true }
        return false
    }

    /// Where clips go: a folder the user picked, else "<recording> clips"
    /// beside the recording.
    var exportFolder: URL? {
        _ = exportFolderRevision
        if let chosen = UserDefaults.standard.string(forKey: "exportFolder") {
            return URL(fileURLWithPath: chosen, isDirectory: true)
        }
        guard let source = sourceURL else { return nil }
        let name = source.deletingPathExtension().lastPathComponent
        return source.deletingLastPathComponent().appendingPathComponent("\(name) clips", isDirectory: true)
    }

    var hasChosenExportFolder: Bool {
        _ = exportFolderRevision
        return UserDefaults.standard.string(forKey: "exportFolder") != nil
    }

    func chooseExportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose where clips are saved"
        panel.directoryURL = exportFolder?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        UserDefaults.standard.set(folder.path, forKey: "exportFolder")
        exportFolderRevision += 1
    }

    func resetExportFolder() {
        UserDefaults.standard.removeObject(forKey: "exportFolder")
        exportFolderRevision += 1
    }

    /// A TalkSift folder in iCloud Drive, which the Files app on a phone
    /// shows. Nil when iCloud Drive is not set up on this Mac.
    static var iCloudFolder: URL? {
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: drive.path) else { return nil }
        return drive.appendingPathComponent("TalkSift", isDirectory: true)
    }

    var exportsToICloud: Bool { Self.iCloudFolder.map { $0.path == exportFolder?.path } ?? false }

    func exportToICloud() {
        guard let folder = Self.iCloudFolder else { return }
        UserDefaults.standard.set(folder.path, forKey: "exportFolder")
        exportFolderRevision += 1
    }

    /// Starts exporting straight away, with no dialog in the way.
    func export() {
        let targets = exportTargets
        guard !targets.isEmpty, !isExporting, let project, let asset, let preferredFolder = exportFolder else { return }

        let quality = ExportQuality(rawValue: UserDefaults.standard.string(forKey: "exportQuality") ?? "") ?? .high
        let hasPicture = videoAspect != nil
        let options = ExportOptions(
            quality: quality, vertical: exportVertical && hasPicture, hideNames: exportHideNames && hasPicture)
        let names = project.speakers.compactMap { project.speakerNames[$0] }
        let jobs = targets.map { c in
            let range = project.timeRange(for: c)
            var name = Exporter.fileName(number: number(of: c), title: c.title)
            // Keeps a vertical cut from landing on top of the wide one.
            if options.vertical { name = name.replacingOccurrences(of: ".mp4", with: " 9x16.mp4") }
            let notes = Self.writesNotes ? ClipNotes.text(for: c, in: project, flags: flags(for: c)) : nil
            return (id: c.id, range: range, name: name, turns: project.turns(in: range), notes: notes)
        }
        let recordingName = sourceURL?.deletingPathExtension().lastPathComponent ?? "Recording"

        exportState = .running(done: 0, total: jobs.count, fraction: 0)
        exportTask = Task {
            var written: [URL] = []
            var folder = preferredFolder
            do {
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                } catch {
                    // The recording's folder is read-only: fall back to Movies.
                    folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("TalkSift/\(recordingName)", isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                }
                for (i, job) in jobs.enumerated() {
                    try Task.checkCancellation()
                    let url = Exporter.uniqueURL(in: folder, name: job.name)
                    try await Exporter.export(
                        asset: asset, range: job.range, to: url, options: options, turns: job.turns, names: names
                    ) { fraction in
                        Task { @MainActor in
                            guard case .running(let done, let total, _) = self.exportState, done == i else { return }
                            self.exportState = .running(done: done, total: total, fraction: fraction)
                        }
                    }
                    written.append(url)
                    if let notes = job.notes {
                        try? notes.write(to: ClipNotes.url(beside: url), atomically: true, encoding: .utf8)
                    }
                    // The clip moves on from candidate to exported.
                    edit { p in
                        p.exports[job.id, default: []].append(ExportRecord(path: url.path, date: Date(), vertical: options.vertical))
                        p.kept.remove(job.id)
                    }
                    exportState = .running(done: i + 1, total: jobs.count, fraction: 0)
                }
                exportState = .finished(written)
            } catch is CancellationError {
                exportState = written.isEmpty ? .idle : .finished(written)
            } catch {
                exportState = Task.isCancelled ? (written.isEmpty ? .idle : .finished(written)) : .failed(error.localizedDescription)
            }
        }
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    func revealExports() {
        guard case .finished(let urls) = exportState, !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

enum Recents {
    private static let key = "recentRecordings"

    static var urls: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    static func add(_ url: URL) {
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(8)), forKey: key)
    }
}

enum SpeakerPalette {
    static let colors: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .brown, .indigo]

    /// "S3" -> the third colour.
    static func color(for speaker: String) -> Color {
        let n = Int(speaker.dropFirst()) ?? 1
        return colors[(max(1, n) - 1) % colors.count]
    }
}
