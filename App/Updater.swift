import AppKit
import ClipKit
import Observation

/// Keeps the app up to date from its GitHub releases: checks once a day,
/// and on the user's say-so downloads the new disk image, checks that it is
/// signed by the same developer as this copy, swaps it in and relaunches.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppRelease)
        case downloading(AppRelease)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date? = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date

    var checksAutomatically: Bool = UserDefaults.standard.object(forKey: "checksForUpdates") == nil
        ? true : UserDefaults.standard.bool(forKey: "checksForUpdates")
    {
        didSet { UserDefaults.standard.set(checksAutomatically, forKey: "checksForUpdates") }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// At launch: a quiet check, at most once a day.
    func checkIfDue() {
        guard checksAutomatically else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < 24 * 3600 { return }
        check(announce: false)
    }

    /// Looks for a newer release. With `announce`, the result is shown in a
    /// dialog whatever it is; otherwise only a new version is.
    func check(announce: Bool) {
        if case .checking = state { return }
        if case .downloading = state { return }
        state = .checking
        Task {
            do {
                var request = URLRequest(url: UpdateSource.latestReleaseAPI)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "accept")
                request.timeoutInterval = 20
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 404 { throw UpdateError.noReleases }
                guard status == 200 else { throw UpdateError.failed("GitHub answered \(status).") }
                let release = try AppRelease.parse(data)
                lastChecked = Date()
                UserDefaults.standard.set(lastChecked, forKey: "lastUpdateCheck")
                if AppVersion.isNewer(release.version, than: Self.currentVersion) {
                    state = .available(release)
                    offer(release)
                } else {
                    state = .upToDate
                    if announce { tell("TalkSift is up to date", "Version \(Self.currentVersion) is the newest there is.") }
                }
            } catch {
                state = .failed(error.localizedDescription)
                if announce { tell("Could not check for updates", error.localizedDescription) }
            }
        }
    }

    private func offer(_ release: AppRelease) {
        let alert = NSAlert()
        alert.messageText = "TalkSift \(release.version) is available"
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.informativeText =
            "You have \(Self.currentVersion)." + (notes.isEmpty ? "" : "\n\n" + String(notes.prefix(600)))
        alert.addButton(withTitle: "Install and Relaunch")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Release Notes")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: install(release)
        case .alertThirdButtonReturn: NSWorkspace.shared.open(release.page)
        default: break
        }
    }

    /// Downloads, verifies, replaces this copy and relaunches.
    func install(_ release: AppRelease) {
        state = .downloading(release)
        Task {
            do {
                let replacement = try await Self.fetch(release)
                try Self.swapIn(replacement)
            } catch {
                state = .failed(error.localizedDescription)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "The update was not installed"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "Open Releases Page")
                alert.addButton(withTitle: "OK")
                if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.page) }
            }
        }
    }

    /// Downloads the release's disk image and returns a verified copy of the
    /// app from it, placed beside the running copy ready to be swapped in.
    private static func fetch(_ release: AppRelease) async throws -> URL {
        let running = Bundle.main.bundleURL
        guard !Installer.isRunningFromDiskImage else { throw UpdateError.notInstalled }
        guard let team = UpdateSource.teamOfRunningApp() else { throw UpdateError.unsignedBuild }
        guard let link = release.diskImage else { throw UpdateError.noDiskImage }
        let bundleID = Bundle.main.bundleIdentifier ?? ""

        let (downloaded, response) = try await URLSession.shared.download(from: link)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.failed("The download failed.") }

        return try await Task.detached {
            let files = FileManager.default
            let work = files.temporaryDirectory.appendingPathComponent("talksift-update-\(UUID().uuidString)", isDirectory: true)
            try files.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? files.removeItem(at: work) }
            let image = work.appendingPathComponent("update.dmg")
            try files.moveItem(at: downloaded, to: image)

            let mount = work.appendingPathComponent("mount", isDirectory: true)
            try run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
            defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

            let fresh = mount.appendingPathComponent(running.lastPathComponent)
            guard files.fileExists(atPath: fresh.path) else { throw UpdateError.failed("The disk image does not hold the app.") }
            try UpdateSource.verify(appAt: fresh, bundleID: bundleID, team: team)

            // Staged on the same disk as the running copy so the swap is a rename.
            let staged = running.deletingLastPathComponent().appendingPathComponent(".TalkSift-update.app")
            try? files.removeItem(at: staged)
            do {
                try files.copyItem(at: fresh, to: staged)
            } catch {
                throw UpdateError.failed("TalkSift may not write to \(running.deletingLastPathComponent().path). Download the new version from the releases page.")
            }
            // Checked again where it will run from.
            try UpdateSource.verify(appAt: staged, bundleID: bundleID, team: team)
            return staged
        }.value
    }

    /// Replaces the running copy with `replacement`, then starts the new copy
    /// once this one has quit.
    private static func swapIn(_ replacement: URL) throws {
        let running = Bundle.main.bundleURL
        _ = try FileManager.default.replaceItemAt(running, withItemAt: replacement)
        let pid = ProcessInfo.processInfo.processIdentifier
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", running.path]
        try relaunch.run()
        NSApp.terminate(nil)
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError.failed(message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func tell(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
