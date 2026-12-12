import Foundation
@testable import HootCore
import XCTest

/// The Claude provider against stubbed HTTP (the shapes from the API reference), and the service
/// that picks a provider and reads the key once.
final class ClaudeCommitMessageProviderTests: XCTestCase {
    private let prompt = CommitMessagePrompt(
        instructions: "Write it.",
        prompt: "Files in this commit:\n- modified a.txt",
        secretCount: 0,
        summarizedCount: 0
    )

    private func provider(_ handler: @escaping (URLRequest) -> StubURLProtocol.Reply) -> ClaudeCommitMessageProvider {
        ClaudeCommitMessageProvider(apiKey: "sk-ant-test", session: StubURLProtocol.session(handler), retryDelay: .zero)
    }

    private func reply(subject: String, body: String, stopReason: String = "end_turn") -> StubURLProtocol.Reply {
        let message = try? JSONSerialization.data(withJSONObject: ["subject": subject, "body": body])
        let text = String(data: message ?? Data(), encoding: .utf8) ?? ""
        let json: [String: Any] = [
            "type": "message",
            "stop_reason": stopReason,
            "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        return StubURLProtocol.Reply(body: String(data: data, encoding: .utf8) ?? "")
    }

    private func assertThrows(
        _ expected: CommitMessageError,
        _ reply: StubURLProtocol.Reply,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await provider { _ in reply }.suggest(prompt)
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error, expected, file: file, line: line)
        }
    }

    func testRequestShape() async throws {
        let suggestion = try await provider { _ in self.reply(subject: "Update a.txt", body: "") }.suggest(prompt)
        XCTAssertEqual(suggestion.message, "Update a.txt")

        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(request.url, ClaudeCommitMessageProvider.endpoint)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-ant-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "server-side-fallback-2026-07-01")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "claude-opus-5-5")
        XCTAssertEqual(body["system"] as? String, "Write it.")
        XCTAssertEqual(body["fallbacks"] as? String, "default")
        XCTAssertNil(body["thinking"], "thinking is always on for this model; effort controls it")
        XCTAssertNil(body["temperature"])
        let output = try XCTUnwrap(body["output_config"] as? [String: Any])
        XCTAssertEqual(output["effort"] as? String, "low")
        let format = try XCTUnwrap(output["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["role"] as? String, "user")
        XCTAssertEqual(messages.first?["content"] as? String, prompt.prompt)
    }

    func testErrorsByStatus() async {
        await assertThrows(
            .keyRejected,
            StubURLProtocol.Reply(status: 401, body: #"{"type":"error","error":{"type":"authentication_error"}}"#)
        )
        await assertThrows(.rateLimited, StubURLProtocol.Reply(status: 429))
        await assertThrows(.tooLarge, StubURLProtocol.Reply(status: 413))
        await assertThrows(.serviceBusy, StubURLProtocol.Reply(status: 529))
        await assertThrows(
            .unexpected("max_tokens: too big"),
            StubURLProtocol.Reply(
                status: 400,
                body: #"{"type":"error","error":{"type":"invalid_request_error","message":"max_tokens: too big"}}"#
            )
        )
        await assertThrows(
            .network(URLError(.notConnectedToInternet).localizedDescription),
            StubURLProtocol.Reply(error: URLError(.notConnectedToInternet))
        )
        await assertThrows(.refused, reply(subject: "", body: "", stopReason: "refusal"))
        await assertThrows(.unexpected("The reply had an empty subject."), reply(subject: "  ", body: ""))
    }

    /// An overloaded answer is tried once more, as the SDKs do.
    func testOverloadedIsRetriedOnce() async throws {
        var calls = 0
        let suggestion = try await provider { _ in
            calls += 1
            return calls == 1 ? StubURLProtocol.Reply(status: 529) : self.reply(subject: "Fix it", body: "Because.")
        }.suggest(prompt)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(suggestion.message, "Fix it\n\nBecause.")
    }

    func testKeyTestListsOneModel() async throws {
        try await provider { _ in StubURLProtocol.Reply(body: #"{"data":[]}"#) }.testKey()
        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(request.url, ClaudeCommitMessageProvider.modelsEndpoint)
        XCTAssertEqual(request.httpMethod, "GET")
    }
}

/// Counts reads, to check the Keychain is read once.
private final class CountingTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private var readCount = 0

    init(_ token: String?) {
        self.token = token
    }

    var reads: Int {
        lock.withLock { readCount }
    }

    func token(forHost _: String) -> String? {
        lock.withLock {
            readCount += 1
            return token
        }
    }

    func save(_ token: String, forHost _: String) throws {
        lock.withLock { self.token = token }
    }

    func remove(forHost _: String) {
        lock.withLock { token = nil }
    }

    func hasToken(forHost _: String) -> Bool {
        lock.withLock { token != nil }
    }
}

private struct FixedProvider: CommitMessageProvider {
    let name: String
    var byteBudget: Int {
        100
    }

    func suggest(_: CommitMessagePrompt) async throws(CommitMessageError) -> CommitMessageSuggestion {
        CommitMessageSuggestion(subject: name, body: "")
    }
}

@MainActor
final class CommitMessageServiceTests: XCTestCase {
    private let prompt = CommitMessagePrompt(instructions: "", prompt: "", secretCount: 0, summarizedCount: 0)

    private func service(_ kind: CommitMessageProviderKind, keys: TokenStore) -> CommitMessageService {
        CommitMessageService(
            kind: kind,
            keys: keys,
            onDevice: FixedProvider(name: "on device"),
            makeClaude: { FixedProvider(name: "claude \($0)") },
            testClaudeKey: { key throws(CommitMessageError) in
                if key != "good" {
                    throw .keyRejected
                }
            }
        )
    }

    func testTheKeyIsReadOnceAndOnlyForClaude() async throws {
        let keys = CountingTokenStore("good")
        let service = service(.onDevice, keys: keys)
        XCTAssertTrue(service.hasKey)
        _ = try await service.provider()
        XCTAssertEqual(keys.reads, 0, "on this Mac never reads the key")

        service.kind = .claude
        // Two asked at once share one read.
        let first = Task { try await service.provider() }
        let second = Task { try await service.provider() }
        let one = try await first.value.suggest(prompt)
        let two = try await second.value.suggest(prompt)
        XCTAssertEqual(one.subject, "claude good")
        XCTAssertEqual(two.subject, "claude good")
        _ = try await service.provider()
        XCTAssertEqual(keys.reads, 1)
    }

    func testNoKeyIsRememberedToo() async {
        let keys = CountingTokenStore(nil)
        let service = service(.claude, keys: keys)
        for _ in 0 ..< 2 {
            do {
                _ = try await service.provider()
                XCTFail("expected noKey")
            } catch {
                XCTAssertEqual(error, .noKey)
            }
        }
        XCTAssertEqual(keys.reads, 1)
    }

    func testSavingAndRemovingTheKey() async throws {
        let keys = CountingTokenStore(nil)
        let service = service(.claude, keys: keys)
        try service.saveKey("  good\n")
        XCTAssertTrue(service.hasKey)
        let suggestion = try await service.provider().suggest(prompt)
        XCTAssertEqual(suggestion.subject, "claude good")
        XCTAssertEqual(keys.reads, 0, "a key just saved isn't read back")

        try await service.testKey()
        do {
            try await service.testKey("typo")
            XCTFail("expected keyRejected")
        } catch {
            XCTAssertEqual(error, .keyRejected)
        }

        service.removeKey()
        XCTAssertFalse(service.hasKey)
        do {
            _ = try await service.provider()
            XCTFail("expected noKey")
        } catch {
            XCTAssertEqual(error, .noKey)
        }
    }

    func testOffHasNoProvider() async {
        let service = service(.off, keys: CountingTokenStore("good"))
        do {
            _ = try await service.provider()
            XCTFail("expected unavailable")
        } catch {
            XCTAssertEqual(error, .unavailable(.notSupported))
        }
    }

    func testDefaultIsOnThisMacWhereAppleIntelligenceCanRun() {
        XCTAssertEqual(CommitMessageService.defaultKind(onDeviceUnavailability: nil), .onDevice)
        XCTAssertEqual(CommitMessageService.defaultKind(onDeviceUnavailability: .appleIntelligenceOff), .onDevice)
        XCTAssertEqual(CommitMessageService.defaultKind(onDeviceUnavailability: .modelNotReady), .onDevice)
        XCTAssertEqual(CommitMessageService.defaultKind(onDeviceUnavailability: .notSupported), .off)
    }
}
