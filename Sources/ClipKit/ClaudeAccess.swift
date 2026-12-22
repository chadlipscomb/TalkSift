import Foundation
import Security

/// How the app reaches Claude, in order of preference: an API key in the
/// environment, a key saved in the app's own Keychain item, then a secrets
/// manager's wrapper command.
///
/// It is always an API key. A Claude subscription sign-in is not one of the
/// ways: Anthropic does not allow other developers' apps to run their
/// requests through a person's Claude plan.
public enum ClaudeAccess: Sendable, Equatable {
    case environment(String)
    case keychain(String)
    /// The key stays inside a secrets manager: the request runs in a helper
    /// process that the manager's wrapper command launches with
    /// `ANTHROPIC_API_KEY` in its environment. The command is the tool and
    /// its arguments, up to where the program to run would go.
    case wrapper(command: [String])
    case none

    public static func resolve() -> ClaudeAccess {
        if let key = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !key.isEmpty {
            return .environment(key)
        }
        if let key = KeychainStore.read(), !key.isEmpty {
            return .keychain(key)
        }
        // Only when one has been set:
        // defaults write <bundle id> keyWrapper "/path/to/secrets-tool run --"
        if let command = wrapperCommand() { return .wrapper(command: command) }
        return .none
    }

    public var summary: String {
        switch self {
        case .environment: return "Using ANTHROPIC_API_KEY from the environment."
        case .keychain: return "Using the API key saved here."
        case .wrapper(let command):
            return "Using a key from “\(URL(fileURLWithPath: command[0]).lastPathComponent)”."
        case .none: return "Not connected. Conversations are split on pauses, and questions are off, until an API key is added."
        }
    }

    /// The wrapper command from the `keyWrapper` setting, split on spaces,
    /// if its first word is a program that exists.
    static func wrapperCommand(_ setting: String? = UserDefaults.standard.string(forKey: "keyWrapper")) -> [String]? {
        let words = (setting ?? "").split(separator: " ").map(String.init)
        guard let tool = words.first, FileManager.default.isExecutableFile(atPath: tool) else { return nil }
        return words
    }
}

/// The app's own Keychain item, for people who paste a key into Settings.
public enum KeychainStore {
    /// A test copy of the app (a bundle identifier ending in ".test") keeps
    /// its key apart, so trying things out never touches the real one.
    static var service: String {
        (Bundle.main.bundleIdentifier ?? "").hasSuffix(".test") ? "TalkSift (test)" : "TalkSift"
    }
    static let account = "anthropic-api-key"

    public static func read() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the key, or removes the item when `key` is empty.
    public static func write(_ key: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !key.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// The two things the app asks Claude. Each runs in this process when the key
/// is already here, or in the wrapper-launched helper when it is not.
public enum Assistant {
    public enum AssistantError: LocalizedError {
        case noKey
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .noKey: return Self.noKeyMessage
            case .failed(let why): return why
            }
        }

        static let noKeyMessage = "Claude is not connected. Add an API key in Settings."

        /// Whether a reason saved with a recording says there was no key at
        /// the time, in this version's words or an earlier one's.
        public static func saysNoKey(_ reason: String?) -> Bool {
            reason == noKeyMessage || reason == "No Anthropic API key is set up."
        }
    }

    /// Divides the transcript into conversations.
    public static func conversations(utterances: [Utterance], limits: LengthLimits) async throws -> ConversationFinder.Result {
        let output = try await run(HelperMode.Input(utterances: utterances, limits: limits))
        guard let result = output.result else { throw AssistantError.failed(output.error ?? "Conversation finding failed.") }
        return result
    }

    /// Finds the stretches of the recording that answer `question`.
    public static func ask(_ question: String, about project: Project) async throws -> Search {
        let output = try await run(
            HelperMode.Input(utterances: project.utterances, question: question, speakerNames: project.speakerNames))
        guard let search = output.search else { throw AssistantError.failed(output.error ?? "The question could not be answered.") }
        return search
    }

    /// Finds the clips that stand best on their own, best first.
    public static func shortlist(_ request: MomentFinder.ShortlistRequest, for project: Project) async throws -> Search {
        let output = try await run(
            HelperMode.Input(utterances: project.utterances, speakerNames: project.speakerNames, shortlist: request))
        guard let search = output.search else { throw AssistantError.failed(output.error ?? "The shortlist could not be made.") }
        return search
    }

    private static func run(_ input: HelperMode.Input) async throws -> HelperMode.Output {
        switch ClaudeAccess.resolve() {
        case .environment(let key), .keychain(let key):
            return try await HelperMode.perform(input, client: ClaudeClient(apiKey: key))
        case .wrapper(let command):
            return try await HelperMode.launch(input, wrapper: command)
        case .none:
            throw AssistantError.noKey
        }
    }
}

/// Runs a Claude request in a child copy of this executable, launched by
/// a secrets manager so the API key is injected there and never held by the app itself.
public enum HelperMode {
    static let flag = "--claude-task"

    /// A question makes it an Ask and a shortlist request makes it the
    /// shortlist; otherwise it is conversation finding.
    struct Input: Codable {
        var utterances: [Utterance]
        var limits: LengthLimits?
        var question: String?
        var speakerNames: [String: String]?
        var shortlist: MomentFinder.ShortlistRequest?
    }

    struct Output: Codable {
        var result: ConversationFinder.Result?
        var search: Search?
        var error: String?
    }

    static func perform(_ input: Input, client: ClaudeClient) async throws -> Output {
        if let request = input.shortlist {
            let search = try await MomentFinder.shortlist(
                request, utterances: input.utterances, speakerNames: input.speakerNames ?? [:], client: client)
            return Output(search: search)
        }
        if let question = input.question {
            let search = try await MomentFinder.find(
                question: question, utterances: input.utterances, speakerNames: input.speakerNames ?? [:], client: client)
            return Output(search: search)
        }
        let result = try await ConversationFinder.find(
            utterances: input.utterances, client: client, limits: input.limits ?? .none)
        return Output(result: result)
    }

    /// Call first thing in `main`. If this process was launched as the helper,
    /// does the work and exits; otherwise returns immediately.
    public static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 2 < args.count else { return }
        let inputURL = URL(fileURLWithPath: args[i + 1])
        let outputURL = URL(fileURLWithPath: args[i + 2])

        let done = DispatchSemaphore(value: 0)
        var out = Output()
        Task.detached {
            do {
                guard let key = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !key.isEmpty else {
                    throw ClaudeError.http(status: 401, message: "no key in the helper's environment")
                }
                let input = try JSONDecoder().decode(Input.self, from: Data(contentsOf: inputURL))
                out = try await perform(input, client: ClaudeClient(apiKey: key))
            } catch {
                out.error = error.localizedDescription
            }
            done.signal()
        }
        done.wait()
        try? JSONEncoder().encode(out).write(to: outputURL)
        exit(out.error == nil ? 0 : 1)
    }

    static func launch(_ input: Input, wrapper: [String]) async throws -> Output {
        guard let executable = Bundle.main.executableURL else {
            throw Assistant.AssistantError.failed("Cannot locate the app executable.")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("talksift-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let inputURL = dir.appendingPathComponent("input.json")
        let outputURL = dir.appendingPathComponent("output.json")
        try JSONEncoder().encode(input).write(to: inputURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: wrapper[0])
        process.arguments = Array(wrapper.dropFirst()) + [executable.path, flag, inputURL.path, outputURL.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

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

        if let data = try? Data(contentsOf: outputURL), let out = try? JSONDecoder().decode(Output.self, from: data) {
            if let error = out.error { throw Assistant.AssistantError.failed(error) }
            return out
        }
        // No result file: the wrapper itself refused or failed before the helper ran.
        let log = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        throw Assistant.AssistantError.failed(log.isEmpty ? "The key wrapper exited with status \(status)." : log)
    }
}
