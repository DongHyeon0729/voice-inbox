import Foundation

@MainActor
final class AgentDelivery {
    typealias Run = @Sendable (AgentSettings, Data) throws -> Data

    private enum Step {
        case send(Data)
        case saveReply(Data)
    }

    private struct Job {
        let settings: AgentSettings
        let memo: URL
        var step: Step

        var reply: URL { memo.deletingPathExtension().appendingPathExtension("ai.md") }
    }

    private typealias Failure = (job: Job, message: String)

    private let run: Run
    private var waiting: [Job] = []
    private var failures: [Failure] = []

    var onChange: (() -> Void)?
    private(set) var lastReply: URL?
    var remaining: Int { waiting.count }
    var current: AgentSettings? { waiting.first?.settings }
    var failure: String? { failures.first?.message }
    var failedSettings: AgentSettings? { failures.first?.job.settings }
    var failedMemo: URL? { failures.first?.job.memo }
    var hasUnsavedReply: Bool {
        if case .saveReply = failures.first?.job.step { return true }
        return false
    }

    init(run: @escaping Run) {
        self.run = run
    }

    func enqueue(_ settings: AgentSettings, transcript: Data, memo: URL) {
        guard !waiting.contains(where: { $0.memo == memo }),
              !failures.contains(where: { $0.job.memo == memo }) else { return }
        schedule(Job(settings: settings, memo: memo, step: .send(transcript)))
    }

    func cancelPendingSends() {
        guard waiting.count > 1 else { return }
        for index in waiting.indices.dropFirst().reversed() {
            if case .send = waiting[index].step { waiting.remove(at: index) }
        }
        onChange?()
    }

    func retry(using updated: AgentSettings? = nil) {
        guard !failures.isEmpty else { return }
        let job = failures.removeFirst().job
        if case .send = job.step, let updated, updated.provider == job.settings.provider {
            schedule(Job(settings: updated, memo: job.memo, step: job.step))
        } else {
            schedule(job)
        }
    }

    func dismissFailure() {
        guard !failures.isEmpty else { return }
        failures.removeFirst()
        onChange?()
    }

    private func schedule(_ job: Job) {
        waiting.append(job)
        if waiting.count == 1 { processNext() }
        onChange?()
    }

    private func processNext() {
        guard let job = waiting.first else { return }
        let run = self.run
        Task {
            let failure = await Task.detached(priority: .utility) {
                Self.deliver(job, using: run)
            }.value
            waiting.removeFirst()
            if let failure {
                failures.append(failure)
            } else {
                lastReply = job.reply
            }
            processNext()
            onChange?()
        }
    }

    private nonisolated static func deliver(_ job: Job, using run: Run) -> Failure? {
        let reply: Data
        switch job.step {
        case .send(let transcript):
            do {
                reply = try run(job.settings, transcript)
            } catch {
                return (job, error.localizedDescription)
            }
        case .saveReply(let data):
            reply = data
        }

        let temporary = job.memo.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        do {
            try reply.write(to: temporary, options: .withoutOverwriting)
            defer { unlink(temporary.path) }
            try FileManager.default.moveItem(at: temporary, to: job.reply)
            return nil
        } catch {
            var retry = job
            retry.step = .saveReply(reply)
            if (error as? CocoaError)?.code == .fileWriteFileExists {
                return (retry, String(localized: "An AI reply with the same name exists. Move it and try again."))
            }
            return (retry, String(localized: "Could not save the AI reply. Check the memo folder and try again."))
        }
    }
}
