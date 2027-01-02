import Foundation
import Testing
@testable import VoiceInbox

@MainActor
final class AgentDeliveryTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let settings = AgentSettings(provider: .codex, model: "custom", effort: .high)
    private let transcript = Data("original transcript".utf8)

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func drain(_ delivery: AgentDelivery) async throws {
        for _ in 0..<500 {
            if delivery.remaining == 0 { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Agent did not finish")
    }

    @Test func retryUsesTheOriginalAgentAndTranscriptAndDoesNotBlockLaterMemos() async throws {
        let first = root.appendingPathComponent("one.txt")
        let second = root.appendingPathComponent("two.txt")
        let other = AgentSettings(provider: .antigravity, model: "", effort: nil)
        let online = root.appendingPathComponent("online")
        let delivery = AgentDelivery { settings, text in
            if settings != other && !FileManager.default.fileExists(atPath: online.path) {
                throw CocoaError(.executableNotLoadable)
            }
            return Data(settings.model.utf8) + text
        }
        try transcript.write(to: first)
        delivery.enqueue(settings, transcript: transcript, memo: first)
        delivery.enqueue(other, transcript: Data("second".utf8), memo: second)
        #expect(delivery.current == settings)
        #expect(delivery.remaining == 2)
        try await drain(delivery)
        #expect(delivery.current == nil)
        #expect(delivery.failure != nil)
        #expect(delivery.failedSettings == settings)
        #expect(delivery.failedMemo == first)
        #expect(!delivery.hasUnsavedReply)
        #expect(try Data(contentsOf: first) == transcript)
        #expect(try String(contentsOf: root.appendingPathComponent("two.ai.md")) == "second")
        try Data("edited".utf8).write(to: first)
        try Data().write(to: online)
        delivery.retry()
        delivery.retry()
        #expect(delivery.remaining == 1)
        try await drain(delivery)
        #expect(delivery.failure == nil)
        #expect(delivery.lastReply == root.appendingPathComponent("one.ai.md"))
        #expect(try String(contentsOf: #require(delivery.lastReply)) == "customoriginal transcript")
        #expect(try String(contentsOf: first) == "edited")
    }

    @Test func retrySavesTheReceivedReplyWithoutRunningTheAgentAgain() async throws {
        let memo = root.appendingPathComponent("memo.txt")
        let reply = root.appendingPathComponent("memo.ai.md")
        let ran = root.appendingPathComponent("ran")
        let delivery = AgentDelivery { _, _ in
            try Data().write(to: ran, options: .withoutOverwriting)
            try Data("existing".utf8).write(to: reply)
            return Data("answer".utf8)
        }
        delivery.enqueue(settings, transcript: transcript, memo: memo)
        try await drain(delivery)
        #expect(delivery.failure != nil)
        #expect(delivery.hasUnsavedReply)
        #expect(delivery.lastReply == nil)
        #expect(try String(contentsOf: reply) == "existing")
        try FileManager.default.removeItem(at: reply)
        delivery.retry()
        try await drain(delivery)
        #expect(delivery.failure == nil)
        #expect(delivery.lastReply == reply)
        #expect(try String(contentsOf: reply) == "answer")
    }

    @Test func disablingDeliveryCancelsQueuedTranscriptsButKeepsTheCurrentReply() async throws {
        let delivery = AgentDelivery { _, text in text }
        for name in ["first", "second", "third"] {
            delivery.enqueue(settings, transcript: transcript, memo: root.appending(path: name + ".txt"))
        }
        delivery.cancelPendingSends()
        try await drain(delivery)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["first.ai.md"])
    }

    @Test func retryCanCorrectTheModelButCannotRedirectAMemo() async throws {
        let delivery = AgentDelivery { settings, text in
            guard settings.model == "corrected" else { throw AgentRunner.Failure.noReply }
            return text
        }
        let memo = root.appending(path: "memo.txt")
        delivery.enqueue(settings, transcript: transcript, memo: memo)
        try await drain(delivery)
        delivery.retry(using: AgentSettings(provider: .grok, model: "corrected", effort: nil))
        try await drain(delivery)
        #expect(delivery.failedSettings == settings)
        delivery.retry(using: AgentSettings(provider: settings.provider, model: "corrected", effort: nil))
        try await drain(delivery)
        #expect(try Data(contentsOf: root.appending(path: "memo.ai.md")) == transcript)
    }

    @Test func dismissOnlyClearsTheOldestFailure() async throws {
        let first = root.appendingPathComponent("one.txt")
        let second = root.appendingPathComponent("two.txt")
        let delivery = AgentDelivery { _, _ in throw CocoaError(.fileNoSuchFile) }
        delivery.enqueue(settings, transcript: transcript, memo: first)
        delivery.enqueue(settings, transcript: transcript, memo: second)
        try await drain(delivery)
        #expect(delivery.failedMemo == first)
        delivery.dismissFailure()
        #expect(delivery.failedMemo == second)
        delivery.dismissFailure()
        #expect(delivery.failure == nil)
        #expect(delivery.remaining == 0)
    }
}
