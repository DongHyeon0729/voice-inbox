import AppKit

@main
struct VoiceInboxApp {
    @MainActor static func main() {
        let support = URL.applicationSupportDirectory.appendingPathComponent("VoiceInbox")
        let engine = LocalTranscriber(
            support: support,
            script: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/transcribe.py"))
        let queue = TranscriptionQueue(support: support) { try engine.recognize($0, $1) }
        let delivery = AgentDelivery { settings, transcript in
            guard let executable = AgentCLI.executable(for: settings.provider) else {
                throw AgentRunner.Failure.unavailable
            }
            return try AgentRunner.run(settings, transcript: transcript, executable: executable)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate(queue: queue, delivery: delivery)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
