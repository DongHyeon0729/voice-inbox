import Foundation
import Testing
@testable import VoiceInbox

@MainActor
struct QueueTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func makeQueue(_ root: URL) -> TranscriptionQueue {
        TranscriptionQueue(support: root) { input, recording in
            let work = input.deletingLastPathComponent()
            let data = try Data(contentsOf: input)
            if data.isEmpty { return false }
            try data.write(to: work.appendingPathComponent("result.txt"))
            try Data(recording.language.rawValue.utf8).write(to: root.appendingPathComponent("heard"))
            if recording.subtitles {
                try Data("cue".utf8).write(to: work.appendingPathComponent("result.srt"))
            }
            return true
        }
    }

    private func drain(_ queue: TranscriptionQueue) async throws {
        for _ in 0..<500 {
            if queue.remaining == 0 { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Conversion did not complete")
    }

    @Test func recordingsAreNamedInTheTimeZoneOfTheMac() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let usual = NSTimeZone.default
        NSTimeZone.default = try #require(TimeZone(secondsFromGMT: -11 * 3600))
        defer { NSTimeZone.default = usual }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH"
        let before = formatter.string(from: Date())
        let audio = try makeQueue(root).begin(in: root, subtitles: false, language: .english)
        let after = formatter.string(from: Date())
        let name = audio.deletingLastPathComponent().lastPathComponent
        #expect(name.hasPrefix(before) || name.hasPrefix(after))
    }

    @Test(arguments: [
        (["ko-KR", "en-KR"], SpokenLanguage.korean), (["zh-Hant-TW"], .chinese), (["pt-BR"], .portuguese),
        (["en-US"], .english), (["hi-IN", "en-IN"], .automatic), (["kok-IN"], .automatic), ([], .automatic),
    ])
    func theSpokenLanguageStartsAsTheFirstLanguageOfTheMac(_ languages: [String], expected: SpokenLanguage) {
        #expect(SpokenLanguage.preferred(among: languages) == expected)
    }

    @Test func aRetriedRecordingKeepsItsLanguage() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = makeQueue(root)
        let folder = root.appendingPathComponent("missing")
        let audio = try queue.begin(in: folder, subtitles: false, language: .german)
        try Data("Hallo".utf8).write(to: audio)
        queue.enqueue(audio)
        try await drain(queue)
        #expect(queue.hasFailures)
        try FileManager.default.removeItem(at: root.appendingPathComponent("heard"))
        queue.retry(in: root)
        try await drain(queue)
        #expect(!queue.hasFailures)
        #expect(try String(contentsOf: root.appendingPathComponent("heard")) == "de")
    }

    @Test func aRecordingLeftByVersionOneIsTranscribedAsKorean() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = makeQueue(root)
        let work = queue.pendingFolder.appendingPathComponent("old")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let job = #"{"name":"old","folder":"\#(root.absoluteString)","subtitles":false}"#
        try Data(job.utf8).write(to: work.appendingPathComponent("job.json"))
        try Data("memo".utf8).write(to: work.appendingPathComponent("audio.wav"))
        queue.restore()
        try await drain(queue)
        #expect(!queue.hasFailures)
        #expect(try String(contentsOf: root.appendingPathComponent("heard")) == "ko")
    }

    @Test func testQueuedRecordingsKeepTheirOwnFolderAndSubtitleChoice() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = makeQueue(root)
        let other = root.appendingPathComponent("second folder")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        let one = try queue.begin(in: root, subtitles: false, language: .english)
        try Data("first".utf8).write(to: one)
        queue.enqueue(one)
        let two = try queue.begin(in: other, subtitles: true, language: .english)
        try Data("second".utf8).write(to: two)
        queue.enqueue(two)
        try await drain(queue)
        let texts = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".txt") }
        #expect(texts.count == 1)
        let first = root.appendingPathComponent(try #require(texts.first))
        #expect(try String(contentsOf: first) == "first")
        #expect(!FileManager.default.fileExists(atPath: first.deletingPathExtension().appendingPathExtension("srt").path))
        let files = try FileManager.default.contentsOfDirectory(atPath: other.path)
        #expect(files.count == 2)
        let second = other.appendingPathComponent(try #require(files.first { $0.hasSuffix(".txt") }))
        #expect(try String(contentsOf: second) == "second")
        #expect(try String(contentsOf: second.deletingPathExtension().appendingPathExtension("srt")) == "cue")
        #expect(try FileManager.default.contentsOfDirectory(atPath: queue.pendingFolder.path) == [])
    }

    @Test func testRestartAndRetryAfterFolderDisappearsLeaveActiveRecordingAlone() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("temporary")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let audio = try makeQueue(root).begin(in: folder, subtitles: false, language: .english)
        try Data("resume".utf8).write(to: audio)
        try FileManager.default.removeItem(at: folder)
        let queue = makeQueue(root)
        queue.restore()
        try await drain(queue)
        #expect(queue.hasFailures)
        #expect(FileManager.default.fileExists(atPath: audio.path))
        let active = try queue.begin(in: root, subtitles: false, language: .english)
        try Data("recording".utf8).write(to: active)
        queue.retry(in: root)
        try await drain(queue)
        #expect(!queue.hasFailures)
        #expect(!FileManager.default.fileExists(atPath: audio.path))
        #expect(try String(contentsOf: active) == "recording")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        let text = try #require(files.first { $0.hasSuffix(".txt") })
        #expect(try String(contentsOf: root.appendingPathComponent(text)) == "resume")
    }

    @Test func testNoSpeechIsKeptWithoutRetryingAtEveryLaunch() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = makeQueue(root)
        let audio = try queue.begin(in: root, subtitles: true, language: .english)
        try Data().write(to: audio)
        queue.enqueue(audio)
        try await drain(queue)
        #expect(!queue.hasFailures)
        let kept = queue.pendingFolder.appendingPathComponent(audio.deletingLastPathComponent().lastPathComponent + ".wav")
        #expect(FileManager.default.fileExists(atPath: kept.path))
        let nextLaunch = makeQueue(root)
        nextLaunch.restore()
        #expect(nextLaunch.hasUnrecognizedAudio)
        #expect(nextLaunch.remaining == 0)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(!files.contains { $0.hasSuffix(".txt") })
    }

    @Test func brokenLinkAtTranscriptPathDoesNotLeaveASubtitle() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = makeQueue(root)
        let audio = try queue.begin(in: root, subtitles: true, language: .english)
        let base = root.appendingPathComponent(audio.deletingLastPathComponent().lastPathComponent)
        let link = base.appendingPathExtension("txt")
        let fs = FileManager.default
        try fs.createSymbolicLink(atPath: link.path, withDestinationPath: "missing")
        try Data("recording".utf8).write(to: audio)
        queue.enqueue(audio)
        try await drain(queue)
        #expect(queue.hasFailures)
        #expect(try fs.destinationOfSymbolicLink(atPath: link.path) == "missing")
        #expect(!fs.fileExists(atPath: base.appendingPathExtension("srt").path))
        #expect(try String(contentsOf: audio) == "recording")
    }

    @Test(arguments: [("txt", false), ("txt", true), ("srt", true)])
    func conflictPreservesExistingFileAndHoldsOutputsUntilRetry(_ ext: String, subtitles: Bool) async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = makeQueue(root)
        let audio = try queue.begin(in: root, subtitles: subtitles, language: .english)
        let base = root.appendingPathComponent(audio.deletingLastPathComponent().lastPathComponent)
        let conflict = base.appendingPathExtension(ext)
        let other = base.appendingPathExtension(ext == "txt" ? "srt" : "txt")
        try Data("prior content".utf8).write(to: conflict)
        try Data("new memo".utf8).write(to: audio)
        queue.enqueue(audio)
        try await drain(queue)
        #expect(queue.hasFailures)
        #expect(try String(contentsOf: conflict) == "prior content")
        #expect(!FileManager.default.fileExists(atPath: other.path))
        #expect(try String(contentsOf: audio) == "new memo")
        try FileManager.default.removeItem(at: conflict)
        queue.retry(in: root)
        try await drain(queue)
        #expect(try String(contentsOf: base.appendingPathExtension("txt")) == "new memo")
        if subtitles {
            #expect(try String(contentsOf: base.appendingPathExtension("srt")) == "cue")
        }
        #expect(!queue.hasFailures)
    }

    @Test func sendsOnlyNewCompletedRecordingsWithTheirOriginalAgentAndFormat() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = makeQueue(root)
        let first = AgentSettings(provider: .claude, model: "sonnet", effort: .high)
        let second = AgentSettings(provider: .codex, model: "", effort: nil)
        let text = Data("  first line\r\nsecond line\n".utf8)
        var sent: [(AgentSettings, Data, URL)] = []
        queue.onTranscript = { settings, data, memo in
            #expect(FileManager.default.fileExists(atPath: memo.path))
            sent.append((settings, data, memo))
        }
        let one = try queue.begin(in: root, subtitles: false, language: .english, agent: first)
        try text.write(to: one)
        queue.enqueue(one)
        queue.enqueue(one)
        let two = try queue.begin(in: root, subtitles: true, language: .english, agent: second)
        try Data("another memo".utf8).write(to: two)
        queue.enqueue(two)
        let local = try queue.begin(in: root, subtitles: false, language: .english)
        try Data("private".utf8).write(to: local)
        queue.enqueue(local)
        let interrupted = try queue.begin(in: root, subtitles: false, language: .english, agent: first)
        try Data("incomplete".utf8).write(to: interrupted)
        queue.enqueue(interrupted, interrupted: true)
        let silent = try queue.begin(in: root, subtitles: false, language: .english, agent: first)
        try Data().write(to: silent)
        queue.enqueue(silent)
        try await drain(queue)
        #expect(!queue.hasFailures)
        #expect(sent.map { $0.0 } == [first, second])
        #expect(sent.map { $0.1 } == [text, Data("cue".utf8)])
        #expect(sent.map { $0.2.pathExtension } == ["txt", "txt"])
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(files.filter { $0.hasSuffix(".txt") }.count == 4)
    }

    @Test func turningOffDeliveryStillSavesARecordingInProgress() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = makeQueue(root)
        queue.onTranscript = { _, _, _ in Issue.record("Sent a canceled transcript") }
        let agent = AgentSettings(provider: .claude, model: "", effort: nil)
        let audio = try queue.begin(in: root, subtitles: false, language: .english, agent: agent)
        try Data("private".utf8).write(to: audio)
        queue.cancelPendingSends()
        queue.enqueue(audio)
        try await drain(queue)
        let memo = root.appending(path: audio.deletingLastPathComponent().lastPathComponent + ".txt")
        #expect(try String(contentsOf: memo) == "private")
    }

    @Test func sendAfterLocalSaveRetryButNeverOnRestore() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = makeQueue(root)
        let settings = AgentSettings(provider: .grok, model: "", effort: .low)
        let missing = root.appendingPathComponent("missing")
        var sent: [Data] = []
        queue.onTranscript = { _, text, _ in sent.append(text) }
        let one = try queue.begin(in: missing, subtitles: false, language: .english, agent: settings)
        try Data("first".utf8).write(to: one)
        queue.enqueue(one)
        try await drain(queue)
        #expect(queue.hasFailures)
        #expect(sent.isEmpty)
        queue.retry(in: root)
        try await drain(queue)
        #expect(sent == [Data("first".utf8)])
        let two = try queue.begin(in: root, subtitles: false, language: .english, agent: settings)
        try Data("later".utf8).write(to: two)
        let restored = makeQueue(root)
        restored.onTranscript = { _, _, _ in Issue.record("Sent a restored recording") }
        restored.restore()
        try await drain(restored)
        #expect(!restored.hasFailures)
        #expect(!FileManager.default.fileExists(atPath: two.path))
    }
}
