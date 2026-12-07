import AppKit
import ClipKit
import Observation

/// A recording in the watch folder that has been analyzed and is ready to open.
struct InboxItem: Identifiable, Equatable {
    var url: URL
    var modified: Date
    var conversations: Int
    var shortlisted: Int
    var moments: Int
    var kept: Int

    var id: String { url.path }
}

/// Watches one folder while the app is open. A recording that lands there is
/// analyzed in the background, then given the shortlist and the saved
/// questions, so its candidates are waiting when it is opened.
@MainActor
@Observable
final class Inbox {
    static let shared = Inbox()

    private(set) var folder: URL? = WatchFolder.folder
    /// The recording being analyzed now, and what stage it is at.
    private(set) var current: URL?
    private(set) var stage: String?
    private(set) var waiting: [URL] = []
    /// Analyzed recordings in the folder, newest first.
    private(set) var ready: [InboxItem] = []
    /// Recordings that could not be analyzed, and why. Not retried until relaunch.
    private(set) var failed: [String: String] = [:]

    private var sizes: [String: Int64] = [:]
    private var timer: Timer?
    private var worker: Task<Void, Never>?
    /// Summaries by path and modification time, so each project is read once.
    private var summaries: [String: InboxItem] = [:]

    func start() {
        timer?.invalidate()
        guard folder != nil else { return }
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        look()
        // A second look soon after the first: a file is only picked up once
        // its size has held still between two looks.
        Task {
            try? await Task.sleep(for: .seconds(3))
            look()
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Watch This Folder"
        panel.message = "Recordings added to this folder are analyzed automatically while TalkSift is open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setFolder(url)
    }

    func setFolder(_ url: URL?) {
        worker?.cancel()
        worker = nil
        current = nil
        stage = nil
        waiting = []
        failed = [:]
        sizes = [:]
        ready = []
        folder = url
        UserDefaults.standard.set(url?.path, forKey: WatchFolder.key)
        start()
    }

    /// The user opened this recording themselves: leave it to the main window.
    func yield(_ url: URL) {
        waiting.removeAll { $0 == url }
        guard current == url else { return }
        worker?.cancel()
        worker = nil
        current = nil
        stage = nil
    }

    func look() {
        guard let folder else { return }
        var found = WatchFolder.ready(in: folder, sizes: &sizes)
        if !found.isEmpty {
            // Clips exported into the watched folder are not recordings.
            let exported = Library.exportedPaths()
            found.removeAll { exported.contains($0.path) }
        }
        let open = AppModel.shared.sourceURL
        waiting = found.filter { $0 != current && $0 != open && failed[$0.path] == nil }
        refreshReady()
        startNext()
    }

    private func startNext() {
        // One analysis at a time, and never alongside the one on screen.
        guard worker == nil, AppModel.shared.screen != .analyzing, let url = waiting.first else { return }
        waiting.removeFirst()
        current = url
        stage = AnalysisStage.audio.title
        worker = Task {
            do {
                var project = try await Analyzer.analyze(url: url) { update in
                    Task { @MainActor in
                        guard self.current == url else { return }
                        self.stage = update.stage.title
                    }
                }
                try Task.checkCancellation()
                ProjectStore.save(project, for: url)
                stage = "Finding the best clips"
                await AutoSteps.runAll(on: &project)
                try Task.checkCancellation()
                ProjectStore.save(project, for: url)
            } catch is CancellationError {
                return
            } catch {
                failed[url.path] = error.localizedDescription
            }
            guard current == url else { return }
            current = nil
            stage = nil
            worker = nil
            look()
        }
    }

    private func refreshReady() {
        guard let folder else {
            ready = []
            return
        }
        var items: [InboxItem] = []
        var kept: [String: InboxItem] = [:]
        for url in WatchFolder.recordings(in: folder) {
            // Keyed on when the analysis was last saved, so ticks and newly
            // found moments show up.
            let cache = ProjectStore.file(for: url)
            guard let modified = try? cache.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { continue }
            if let have = summaries[url.path], have.modified == modified {
                items.append(have)
                kept[url.path] = have
                continue
            }
            guard let project = ProjectStore.load(file: cache) else { continue }
            let item = InboxItem(
                url: url, modified: modified, conversations: project.conversations.count,
                shortlisted: project.searches.filter(\.isShortlist).reduce(0) { $0 + $1.clips.count },
                moments: project.searches.filter { !$0.isShortlist }.reduce(0) { $0 + $1.clips.count },
                kept: project.kept.count)
            items.append(item)
            kept[url.path] = item
        }
        summaries = kept
        if items != ready { ready = items }
    }
}
