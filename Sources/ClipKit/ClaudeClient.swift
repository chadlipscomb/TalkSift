import Foundation

public enum ClaudeError: LocalizedError {
    case http(status: Int, message: String)
    case refused(String)
    case truncated
    case stream(String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .http(let status, let message):
            switch status {
            case 401: return "The Anthropic API key was rejected."
            case 429: return "The Anthropic API rate limit was hit. Try again in a minute."
            default: return "Anthropic API error \(status): \(message)"
            }
        case .refused(let why): return "Claude declined this request\(why.isEmpty ? "." : ": \(why)")"
        case .truncated: return "Claude's answer was cut off before it finished."
        case .stream(let message): return "Anthropic API error: \(message)"
        case .emptyResponse: return "Claude returned an empty answer."
        }
    }

    var isRetryable: Bool {
        switch self {
        case .http(let status, _): return status == 429 || status >= 500
        case .stream(let message): return message.localizedCaseInsensitiveContains("overloaded")
        default: return false
        }
    }
}

/// Minimal Messages API client: one streamed request that returns JSON matching
/// a schema. Swift has no official Anthropic SDK, so this is raw HTTP.
public struct ClaudeClient: Sendable {
    public struct Model: Sendable, Equatable {
        public var id: String
        /// Whether the API can re-run a declined request on another model.
        var serverFallback: Bool

        /// Reads the whole recording once to divide it up: worth the stronger model.
        public static let thorough = Model(id: "claude-opus-5-5", serverFallback: true)
        /// Answers questions while the user waits: fast and cheap.
        public static let fast = Model(id: "claude-haiku-5-5", serverFallback: false)
    }

    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2026-10-21"
    /// Lets the API re-run a request on another model if a safety classifier
    /// declines it, instead of failing the whole analysis.
    static let fallbackBeta = "server-side-fallback-2026-07-01"

    static let modelsEndpoint = URL(string: "https://api.anthropic.com/v1/models?limit=1")!

    let apiKey: String

    public init(apiKey: String) {
        self.apiKey = apiKey
    }

    /// Asks the API something that costs nothing, to find out whether the
    /// key is accepted. Throws what the API said when it is not.
    public func verify() async throws {
        var request = URLRequest(url: Self.modelsEndpoint)
        request.timeoutInterval = 20
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ClaudeError.http(status: status, message: Self.errorMessage(in: data)) }
    }

    /// Sends one user message and returns the model's JSON text.
    ///
    /// `context` is a long document (the transcript) placed after the
    /// instructions and marked for caching, so follow-up questions about the
    /// same recording are billed and answered faster.
    public func json(
        model: Model = .thorough, effort: String = "medium", system: String, context: String? = nil, user: String,
        schema: [String: Any], maxTokens: Int = 32_000
    ) async throws -> Data {
        var blocks: [[String: Any]] = [["type": "text", "text": system]]
        if let context {
            blocks.append(["type": "text", "text": context, "cache_control": ["type": "ephemeral"]])
        }
        var body: [String: Any] = [
            "model": model.id,
            "max_tokens": maxTokens,
            "stream": true,
            "system": blocks,
            "messages": [["role": "user", "content": user]],
            "output_config": [
                "effort": effort,
                "format": ["type": "json_schema", "schema": schema],
            ],
        ]
        if model.serverFallback { body["fallbacks"] = "default" }
        let payload = try JSONSerialization.data(withJSONObject: body)

        var attempt = 0
        while true {
            do {
                return try await send(payload, fallback: model.serverFallback)
            } catch let error as ClaudeError where error.isRetryable && attempt < 2 {
                attempt += 1
                try await Task.sleep(for: .seconds(attempt == 1 ? 3 : 10))
            } catch let error as URLError where attempt < 2 && error.code != .cancelled {
                attempt += 1
                try await Task.sleep(for: .seconds(attempt == 1 ? 3 : 10))
            }
        }
    }

    private func send(_ payload: Data, fallback: Bool) async throws -> Data {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        if fallback { request.setValue(Self.fallbackBeta, forHTTPHeaderField: "anthropic-beta") }

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var raw = Data()
            for try await byte in bytes { raw.append(byte) }
            throw ClaudeError.http(status: status, message: Self.errorMessage(in: raw))
        }

        var text = ""
        var stopReason: String?
        var refusal = ""

        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let event = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                let type = event["type"] as? String
            else { continue }

            switch type {
            case "content_block_start":
                // A fallback block marks the point where another model took over;
                // anything the declining model wrote before it is not the answer.
                if let block = event["content_block"] as? [String: Any], block["type"] as? String == "fallback" {
                    text = ""
                }
            case "content_block_delta":
                if let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                    let piece = delta["text"] as? String
                {
                    text += piece
                }
            case "message_delta":
                if let delta = event["delta"] as? [String: Any] {
                    if let reason = delta["stop_reason"] as? String { stopReason = reason }
                    if let details = delta["stop_details"] as? [String: Any] {
                        refusal = (details["explanation"] as? String) ?? (details["category"] as? String) ?? ""
                    }
                }
            case "error":
                let error = event["error"] as? [String: Any]
                throw ClaudeError.stream((error?["message"] as? String) ?? (error?["type"] as? String) ?? "unknown")
            default:
                break
            }
        }

        switch stopReason {
        case "refusal": throw ClaudeError.refused(refusal)
        case "max_tokens": throw ClaudeError.truncated
        default: break
        }
        guard !text.isEmpty else { throw ClaudeError.emptyResponse }
        return Data(text.utf8)
    }

    static func errorMessage(in data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any], let message = error["message"] as? String
        {
            return message
        }
        return String(decoding: data.prefix(300), as: UTF8.self)
    }
}
