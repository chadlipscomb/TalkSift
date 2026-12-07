import Foundation

/// Signing in to Claude with a Claude Console account, through Anthropic's
/// own command-line tool `ant`. The tool does the browser sign-in and keeps
/// the tokens; this app only asks it for a fresh short-lived token when it
/// makes a request. Nothing is stored by the app.
///
/// Install the tool with `brew install anthropics/tap/ant`.
public enum ClaudeSignIn {
    public enum SignInError: LocalizedError {
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .failed(let why): return why
            }
        }
    }

    public static let installCommand = "brew install anthropics/tap/ant"
    /// The port the browser comes back to once the sign-in is approved.
    static let callbackPort = 8765

    /// Anthropic's `ant`, if it is installed. Apps started from the Finder do
    /// not get the shell's PATH, so the usual places are checked directly.
    /// Apache Ant, a Java build tool with the same name, is passed over.
    public static func tool() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/ant", "/usr/local/bin/ant", "\(home)/go/bin/ant", "\(home)/.local/bin/ant", "\(home)/bin/ant",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            let url = URL(fileURLWithPath: path)
            if let status = try? run(url, ["auth", "status"]), status.output.contains("Credentials") { return url }
        }
        return nil
    }

    /// Whether a sign-in is in place. Reads the tool's status report, which
    /// makes no request.
    public static func isSignedIn(tool: URL) -> Bool {
        guard let status = try? run(tool, ["auth", "status"]) else { return false }
        return statusShowsSignIn(status.output)
    }

    /// In the status report only the Credentials block counts: the blocks
    /// after it carry "(active)" rows even when nobody is signed in. A
    /// signed-in profile is the row "(active) * Profile (user_oauth)".
    static func statusShowsSignIn(_ report: String) -> Bool {
        var inCredentials = false
        for line in report.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Credentials") {
                inCredentials = true
                continue
            }
            guard inCredentials else { continue }
            // A line at the left margin that is not a bracketed note starts the next block.
            if !trimmed.isEmpty, line.first?.isWhitespace == false, !trimmed.hasPrefix("(") { break }
            if trimmed.contains("(active)"), trimmed.contains("Profile") { return true }
        }
        return false
    }

    /// A short-lived token for one request. The tool renews it when needed.
    public static func accessToken(tool: URL) throws -> String {
        let result = try run(tool, ["auth", "print-credentials", "--access-token"], mergeErrors: false)
        let token = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.status == 0, !token.isEmpty, !token.contains(where: \.isWhitespace) else {
            throw SignInError.failed("The Claude sign-in has run out. Sign in again in Settings.")
        }
        return token
    }

    /// Runs the browser sign-in. `open` is handed the page to show. Returns
    /// once the sign-in is approved; throws if it fails or times out (the
    /// tool gives up after five minutes).
    public static func signIn(tool: URL, open: @escaping @Sendable (URL) -> Void) async throws {
        let process = Process()
        process.executableURL = tool
        process.arguments = ["auth", "login", "--no-browser", "--callback-port", String(callbackPort)]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        // Left open and never written to, so the tool does not see the end of
        // input while it waits for the browser to come back.
        let input = Pipe()
        process.standardInput = input

        let log = Collected()
        output.fileHandleForReading.readabilityHandler = { handle in
            let text = String(decoding: handle.availableData, as: UTF8.self)
            guard !text.isEmpty else { return }
            if let url = log.append(text) { open(url) }
        }
        defer { output.fileHandleForReading.readabilityHandler = nil }

        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        _ = input
        guard status == 0 else {
            let last = log.text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "The sign-in did not finish."
            throw SignInError.failed(last)
        }
    }

    public static func signOut(tool: URL) {
        _ = try? run(tool, ["auth", "logout"])
    }

    /// The first web address in the tool's output: the page to approve on.
    static func firstLink(in text: String) -> URL? {
        for word in text.split(whereSeparator: \.isWhitespace) where word.hasPrefix("https://") {
            if let url = URL(string: String(word)) { return url }
        }
        return nil
    }

    private static func run(_ tool: URL, _ arguments: [String], mergeErrors: Bool = true) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = mergeErrors ? pipe : FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        // A key in the environment would outrank the sign-in; the app has
        // already looked there.
        var environment = ProcessInfo.processInfo.environment
        environment["ANTHROPIC_API_KEY"] = nil
        environment["ANTHROPIC_AUTH_TOKEN"] = nil
        process.environment = environment
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// The sign-in's output so far, and whether its link has been handed out.
    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = ""
        private var opened = false

        var text: String {
            lock.lock()
            defer { lock.unlock() }
            return buffer
        }

        /// Adds output; returns the link the first time one is complete.
        func append(_ more: String) -> URL? {
            lock.lock()
            defer { lock.unlock() }
            buffer += more
            // Only what is followed by a space or line end is known to be whole.
            guard !opened, let end = buffer.lastIndex(where: \.isWhitespace),
                let url = ClaudeSignIn.firstLink(in: String(buffer[..<end]))
            else { return nil }
            opened = true
            return url
        }
    }
}
