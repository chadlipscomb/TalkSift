import AppKit
import Foundation

/// When the app is started straight from its disk image, offers to copy it
/// to the Applications folder, then carries on from there.
@MainActor
enum Installer {
    private static let appName = "TalkSift.app"

    /// True when this copy is running from a mounted disk image. A downloaded
    /// app opened from its disk image is run by macOS from a randomized
    /// read-only location ("translocation"), which counts too.
    static var isRunningFromDiskImage: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    /// /Applications when this user may write there, otherwise the
    /// Applications folder in their home folder.
    static var destinationFolder: URL {
        let shared = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if FileManager.default.isWritableFile(atPath: shared.path) { return shared }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    }

    /// An installed copy, in either Applications folder.
    static var installedCopy: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        return [URL(fileURLWithPath: "/Applications", isDirectory: true), home]
            .map { $0.appendingPathComponent(appName) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Call once at launch. Asks only when running from a disk image with no
    /// installed copy; on Install, copies the app, opens the copy and quits
    /// this one. Returns true if the app is about to quit.
    @discardableResult
    static func offerIfNeeded() -> Bool {
        guard isRunningFromDiskImage, installedCopy == nil else { return false }
        let folder = destinationFolder
        let alert = NSAlert()
        alert.messageText = "Install TalkSift in your Applications folder?"
        alert.informativeText =
            "TalkSift is running from its disk image. Installing copies it to \(folder.path), where it stays after the disk image is ejected and can keep itself up to date."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        do {
            let installed = try install(to: folder)
            relaunch(from: installed)
            return true
        } catch {
            let failure = NSAlert()
            failure.alertStyle = .warning
            failure.messageText = "TalkSift could not be installed"
            failure.informativeText = "\(error.localizedDescription)\n\nYou can drag TalkSift to the Applications folder yourself."
            failure.runModal()
            return false
        }
    }

    static func install(to folder: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(appName)
        try files.copyItem(at: Bundle.main.bundleURL, to: destination)
        // The copy carries the download's quarantine mark; without this macOS
        // would ask about it a second time.
        let strip = Process()
        strip.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        strip.arguments = ["-dr", "com.apple.quarantine", destination.path]
        strip.standardError = FileHandle.nullDevice
        try? strip.run()
        strip.waitUntilExit()
        return destination
    }

    /// Opens the installed copy and quits this one.
    static func relaunch(from app: URL) {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-n", app.path]
        try? open.run()
        open.waitUntilExit()
        NSApp.terminate(nil)
    }
}
