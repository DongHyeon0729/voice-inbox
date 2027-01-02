import Carbon.HIToolbox
import Foundation
import Testing
@testable import VoiceInbox

@MainActor
struct IntegrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHECK_HOTKEY"] != nil))
    func shortcutTogglesOnlyOncePerPress() throws {
        var toggles = 0
        let shortcut = try #require(RecordShortcut { toggles += 1 })
        defer { withExtendedLifetime(shortcut) {} }
        for kind in [kEventHotKeyPressed, kEventHotKeyPressed, kEventHotKeyReleased,
                     kEventHotKeyPressed, kEventHotKeyReleased] {
            var ref: EventRef?
            let status = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, 0, &ref)
            try #require(status == noErr)
            let event = try #require(ref)
            defer { ReleaseEvent(event) }
            var id = EventHotKeyID(signature: 0x564D_454D, id: 1)
            let set = SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                         EventParamType(typeEventHotKeyID), MemoryLayout.size(ofValue: id), &id)
            try #require(set == noErr)
            let sent = SendEventToEventTarget(event, GetApplicationEventTarget())
            try #require(sent == noErr)
        }
        #expect(toggles == 2)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SAMPLE_DIR"] != nil))
    func transcribeLocalRecordings() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["SAMPLE_DIR"])
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let script = try #require(ProcessInfo.processInfo.environment["SAMPLE_SCRIPT"])
        let engine = LocalTranscriber(
            support: URL.applicationSupportDirectory.appendingPathComponent("VoiceInbox"),
            script: URL(fileURLWithPath: script))
        let queue = TranscriptionQueue(support: folder) { try engine.recognize($0, $1) }
        let echo = folder.appendingPathComponent("echo-agent")
        try Data("#!/bin/sh\ncat\n".utf8).write(to: echo)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: echo.path)
        let delivery = AgentDelivery { settings, transcript in
            try AgentRunner.run(settings, transcript: transcript, executable: echo)
        }
        let delegate = AppDelegate(queue: queue, delivery: delivery)
        defer { withExtendedLifetime(delegate) {} }
        let agent = AgentSettings(provider: .codex, model: "test-model", effort: .high)
        for language in [SpokenLanguage.korean, .english, .japanese] {
            let sample = folder.appendingPathComponent(language.rawValue)
            let audio = try queue.begin(in: folder, subtitles: true, language: language, agent: agent)
            try FileManager.default.copyItem(at: sample.appendingPathExtension("wav"), to: audio)
            var saved: URL?
            queue.onFinish = { if case .saved(let file) = $0 { saved = file } }
            queue.enqueue(audio)
            for _ in 0..<1200 {
                if queue.remaining == 0 && delivery.remaining == 0 { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            let file = try #require(saved)
            let text = try String(contentsOf: file)
            let original = try String(contentsOf: sample.appendingPathExtension("txt"))
            let cues = try String(contentsOf: file.deletingPathExtension().appendingPathExtension("srt"))
            let reply = file.deletingPathExtension().appendingPathExtension("ai.md")
            #expect(delivery.lastReply == reply)
            #expect(try Data(contentsOf: reply) == Data(cues.utf8))
            print(file.path, text, cues, separator: "\n")
            #expect(text == original)
            // A long sentence takes more than one cue, so compare everything the cues say.
            let spoken = cues.components(separatedBy: "\n\n")
                .map { $0.split(separator: "\n").dropFirst(2).joined() }.joined()
            #expect(spoken.filter { !$0.isWhitespace } == original.filter { !$0.isWhitespace })
            #expect(cues.contains(" --> "))
            #expect(!FileManager.default.fileExists(atPath: audio.path))
        }
    }
}
