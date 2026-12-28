import AppKit

@main
struct VoiceInboxApp {
    @MainActor static func main() {
        let support = URL.applicationSupportDirectory.appendingPathComponent("VoiceInbox")
        let engine = LocalTranscriber(
            support: support,
            script: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/transcribe.py"))
        let queue = TranscriptionQueue(support: support) { try engine.recognize($0, subtitles: $1) }
        let app = NSApplication.shared
        let delegate = AppDelegate(queue: queue)
        app.delegate = delegate
        queue.retry(in: nil)
        withExtendedLifetime(delegate) { app.run() }
    }
}
