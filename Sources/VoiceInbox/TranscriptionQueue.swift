import Foundation

@MainActor
final class TranscriptionQueue {
    typealias Recognize = @Sendable (URL, Recording) throws -> Bool

    let pendingFolder: URL
    var onChange: (() -> Void)?
    var onFinish: ((Conversion) -> Void)?
    var onTranscript: ((AgentSettings, Data, URL) -> Void)?
    var remaining: Int { waiting.count }
    var hasFailures: Bool { !failures.isEmpty }
    var hasUnrecognizedAudio: Bool {
        let names = try? FileManager.default.contentsOfDirectory(atPath: pendingFolder.path)
        return names?.contains(where: { $0.hasSuffix(".wav") }) == true
    }

    private let recognize: Recognize
    private var waiting: [URL] = []
    private var failures: Set<URL> = []
    private var agents: [URL: AgentSettings] = [:]

    init(support: URL, recognize: @escaping Recognize) {
        pendingFolder = support.appendingPathComponent("Pending", isDirectory: true)
        self.recognize = recognize
    }

    func begin(in folder: URL, subtitles: Bool, language: SpokenLanguage, agent: AgentSettings? = nil) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        let name = formatter.string(from: Date()) + "_" + UUID().uuidString.prefix(8).lowercased()
        let info = Recording(name: name, folder: folder, subtitles: subtitles, language: language)
        let work = pendingFolder.appendingPathComponent(name, isDirectory: true)
        let fs = FileManager.default
        try fs.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(info).write(to: work.appendingPathComponent("job.json"), options: .atomic)
        let audio = work.appendingPathComponent("audio.wav")
        agents[audio] = agent
        return audio
    }

    func cancelEmpty(_ audio: URL) {
        agents[audio] = nil
        Self.cleanUp(audio.deletingLastPathComponent())
    }

    func cancelPendingSends() {
        agents.removeAll()
    }

    private nonisolated static func cleanUp(_ work: URL) {
        for name in ["audio.wav", "job.json", "conversion.log", "result.txt", "result.srt"] {
            unlink(work.appendingPathComponent(name).path)
        }
        rmdir(work.path)
    }

    func enqueue(_ audio: URL, interrupted: Bool = false) {
        if interrupted { agents[audio] = nil }
        guard !waiting.contains(audio) else { return }
        failures.remove(audio)
        waiting.append(audio)
        if waiting.count == 1 { processNext() }
        onChange?()
    }

    func restore() {
        let fs = FileManager.default
        guard fs.fileExists(atPath: pendingFolder.path) else { return }
        do {
            let jobs = try fs.contentsOfDirectory(
                at: pendingFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            for work in jobs.sorted(by: { $0.path < $1.path }) where work.hasDirectoryPath {
                let audio = work.appendingPathComponent("audio.wav")
                guard fs.fileExists(atPath: work.appendingPathComponent("job.json").path),
                      fs.fileExists(atPath: audio.path) else { continue }
                enqueue(audio)
            }
        } catch {
            onFinish?(.failed(String(localized: "Could not open the folder of kept recordings.")))
        }
    }

    func retry(in folder: URL) {
        for audio in failures.sorted(by: { $0.path < $1.path }) {
            do {
                let manifest = audio.deletingLastPathComponent().appendingPathComponent("job.json")
                let previous = try JSONDecoder().decode(Recording.self, from: Data(contentsOf: manifest))
                let info = Recording(
                    name: previous.name, folder: folder, subtitles: previous.subtitles,
                    language: previous.language)
                try JSONEncoder().encode(info).write(to: manifest, options: .atomic)
                enqueue(audio)
            } catch {
                onFinish?(.failed(String(localized: "Could not change where a kept recording is saved.")))
            }
        }
    }

    private func processNext() {
        guard let audio = waiting.first else { return }
        let recognize = self.recognize
        Task {
            let (result, transcript) = await Task.detached(priority: .utility) {
                var transcript: Data?
                let result = Self.convert(audio, using: recognize, transcript: &transcript)
                return (result, transcript)
            }.value
            waiting.removeFirst()
            if case .failed = result {
                failures.insert(audio)
            } else if let agent = agents.removeValue(forKey: audio), case .saved(let memo) = result, let transcript {
                onTranscript?(agent, transcript, memo)
            }
            onFinish?(result)
            onChange?()
            processNext()
        }
    }

    private nonisolated static func convert(
        _ audio: URL, using recognize: Recognize, transcript: inout Data?
    ) -> Conversion {
        let work = audio.deletingLastPathComponent()
        let fs = FileManager.default
        let info: Recording
        do {
            let data = try Data(contentsOf: work.appendingPathComponent("job.json"))
            info = try JSONDecoder().decode(Recording.self, from: data)
            guard info.name == work.lastPathComponent, info.folder.isFileURL else {
                return .failed(String(localized: "Could not read the details of the recording."))
            }
            guard try recognize(audio, info) else {
                let kept = work.deletingLastPathComponent().appendingPathComponent(info.name + ".wav")
                try fs.moveItem(at: audio, to: kept)
                cleanUp(work)
                return .noSpeech
            }
        } catch {
            return .failed(String(localized: "Could not transcribe. The recording was kept."))
        }
        do {
            let inbox = fs.homeDirectoryForCurrentUser.appendingPathComponent("inbox")
            if info.folder.standardizedFileURL.path == inbox.path {
                try fs.createDirectory(at: inbox, withIntermediateDirectories: true)
            }
            let base = info.folder.appendingPathComponent(info.name)
            var staged: [(temporary: URL, destination: URL)] = []
            defer {
                for file in staged { try? fs.removeItem(at: file.temporary) }
            }
            for ext in info.subtitles ? ["srt", "txt"] : ["txt"] {
                let source = work.appendingPathComponent("result." + ext)
                let destination = base.appendingPathExtension(ext)
                let data = try Data(contentsOf: source)
                guard !data.isEmpty else { return .failed(String(localized: "The transcript is empty.")) }
                if ext == (info.subtitles ? "srt" : "txt") { transcript = data }
                if let attributes = try? fs.attributesOfItem(atPath: destination.path) {
                    guard attributes[.type] as? FileAttributeType == .typeRegular,
                          try Data(contentsOf: destination) == data else {
                        return .failed(String(localized: "A file with the same name exists. Save to another folder."))
                    }
                    continue
                }
                let temp = info.folder.appendingPathComponent("." + UUID().uuidString)
                try data.write(to: temp, options: .withoutOverwriting)
                staged.append((temp, destination))
            }
            for file in staged {
                try fs.moveItem(at: file.temporary, to: file.destination)
            }
            cleanUp(work)
            return .saved(base.appendingPathExtension("txt"))
        } catch {
            return .failed(String(localized: "Could not save the memo. Check the memo folder and try again. The recording was kept."))
        }
    }
}
