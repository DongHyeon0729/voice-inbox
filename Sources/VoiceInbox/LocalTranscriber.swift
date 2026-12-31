import Foundation

struct LocalTranscriber: Sendable {
    let support: URL
    let script: URL

    func recognize(_ audio: URL, _ recording: Recording) throws -> Bool {
        let process = Process()
        process.executableURL = support.appendingPathComponent("runtime/bin/python")
        process.arguments = ["-I", script.path, support.appendingPathComponent("model").path, audio.path,
            "--language", recording.language.rawValue]
            + (recording.subtitles ? ["--srt"] : [])
        process.environment = [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH": "/usr/bin:/bin",
            "LANG": "en_US.UTF-8",
            "HF_HUB_OFFLINE": "1",
            "HF_HUB_DISABLE_TELEMETRY": "1"
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let log = audio.deletingLastPathComponent().appendingPathComponent("conversion.log")
        try Data().write(to: log, options: .atomic)
        let errors = try FileHandle(forWritingTo: log)
        defer { try? errors.close() }
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        switch (process.terminationReason, process.terminationStatus) {
        case (.exit, 0): return true
        case (.exit, 3): return false
        default: throw CocoaError(.executableRuntimeMismatch)
        }
    }
}
