import Foundation

/// Writes a commit message from a prompt (Phase 23): Apple's on-device model, or Claude with the
/// user's own key. Only ever runs when the user presses Suggest Message.
public protocol CommitMessageProvider: Sendable {
    /// How many bytes of diff the prompt may carry; the rest of the files go as line counts.
    var byteBudget: Int { get }
    func suggest(_ prompt: CommitMessagePrompt) async throws(CommitMessageError) -> CommitMessageSuggestion
}

/// Settings → Commit Messages: who writes suggestions.
public enum CommitMessageProviderKind: String, Sendable, CaseIterable, Codable {
    /// Apple's on-device model (macOS 26 with Apple Intelligence). Nothing leaves the Mac.
    case onDevice
    /// Claude, with the user's API key. The selected files' diffs are sent to Anthropic.
    case claude
    case off

    public var title: String {
        switch self {
        case .onDevice: "On This Mac"
        case .claude: "Claude"
        case .off: "Off"
        }
    }
}

/// Why Apple's on-device model can't be used right now.
public enum OnDeviceUnavailability: Sendable, Equatable {
    /// Before macOS 26, or a Mac that can't run Apple Intelligence. Won't change.
    case notSupported
    case appleIntelligenceOff
    /// Still downloading, or otherwise not ready yet.
    case modelNotReady
}

public enum CommitMessageError: Error, Sendable, Equatable {
    case unavailable(OnDeviceUnavailability)
    case noKey
    case keyRejected
    case rateLimited
    /// The service is overloaded or had a problem of its own.
    case serviceBusy
    case network(String)
    case tooLarge
    /// Every selected file looks like a secret.
    case nothingToSend
    /// The model declined to write one.
    case refused
    case cancelled
    case unexpected(String)
}

// MARK: - Claude

/// Claude through the Messages API with the user's key, over `URLSession` (no new dependencies).
public struct ClaudeCommitMessageProvider: CommitMessageProvider {
    public static let model = "claude-opus-5-5"
    public static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let modelsEndpoint = URL(string: "https://api.anthropic.com/v1/models?limit=1")!
    static let apiVersion = "2026-10-21"
    /// A request a safety classifier declines is run again on Anthropic's choice of model.
    static let fallbackBeta = "server-side-fallback-2026-07-01"

    let apiKey: String
    let session: URLSession
    let retryDelay: Duration

    public init(
        apiKey: String,
        session: URLSession = ClaudeCommitMessageProvider.defaultSession,
        retryDelay: Duration = .seconds(1)
    ) {
        self.apiKey = apiKey
        self.session = session
        self.retryDelay = retryDelay
    }

    public static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.httpAdditionalHeaders = ["User-Agent": "Hoot"]
        return URLSession(configuration: configuration)
    }()

    /// About 60,000 tokens of diff: plenty for a commit, and a bounded cost.
    public var byteBudget: Int {
        200_000
    }

    public func suggest(_ prompt: CommitMessagePrompt) async throws(CommitMessageError) -> CommitMessageSuggestion {
        let request = makeRequest(prompt)
        var (data, response) = try await send(request)
        // Overloaded or a server error: one more try, as the SDKs do.
        if [500, 502, 503, 504, 529].contains(response.statusCode) {
            try? await Task.sleep(for: retryDelay)
            (data, response) = try await send(request)
        }
        try Self.check(response, data)
        return try Self.parse(data)
    }

    /// Checks a key without spending tokens: lists one model.
    public func testKey() async throws(CommitMessageError) {
        var request = URLRequest(url: Self.modelsEndpoint)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (data, response) = try await send(request)
        try Self.check(response, data)
    }

    private var headers: [String: String] {
        ["x-api-key": apiKey, "anthropic-version": Self.apiVersion, "content-type": "application/json"]
    }

    func makeRequest(_ prompt: CommitMessagePrompt) -> URLRequest {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.setValue(Self.fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        let schema: [String: Any] = [
            "type": "object",
            "properties": [
                "subject": ["type": "string", "description": "At most 72 characters, imperative mood"],
                "body": ["type": "string", "description": "Empty when the subject says enough"],
            ],
            "required": ["subject", "body"],
            "additionalProperties": false,
        ]
        let body: [String: Any] = [
            "model": Self.model,
            "max_tokens": 16000,
            "system": prompt.instructions,
            "messages": [["role": "user", "content": prompt.prompt]],
            // A commit message is a small task: low effort keeps it quick.
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]],
            "fallbacks": "default",
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    private func send(_ request: URLRequest) async throws(CommitMessageError) -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw CommitMessageError.unexpected("No HTTP response") }
            return (data, http)
        } catch let error as CommitMessageError {
            throw error
        } catch is CancellationError {
            throw .cancelled
        } catch let error as URLError {
            throw error.code == .cancelled ? .cancelled : .network(error.localizedDescription)
        } catch {
            throw .network(error.localizedDescription)
        }
    }

    static func check(_ response: HTTPURLResponse, _ data: Data) throws(CommitMessageError) {
        switch response.statusCode {
        case 200 ..< 300: return
        case 401, 403: throw .keyRejected
        case 413: throw .tooLarge
        case 429: throw .rateLimited
        case 500 ..< 600: throw .serviceBusy
        default:
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = (json?["error"] as? [String: Any])?["message"] as? String
            throw .unexpected(message ?? "HTTP \(response.statusCode)")
        }
    }

    static func parse(_ data: Data) throws(CommitMessageError) -> CommitMessageSuggestion {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw .unexpected("The response wasn’t JSON.")
        }
        if json["stop_reason"] as? String == "refusal" {
            throw .refused
        }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let subject = message["subject"] as? String
        else {
            throw .unexpected(
                json["stop_reason"] as? String == "max_tokens" ? "The reply was cut off." :
                    "The reply had no message."
            )
        }
        let suggestion = CommitMessageSuggestion(subject: subject, body: message["body"] as? String ?? "")
        guard !suggestion.subject.isEmpty else { throw .unexpected("The reply had an empty subject.") }
        return suggestion
    }
}
