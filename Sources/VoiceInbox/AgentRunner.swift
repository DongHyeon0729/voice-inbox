import Foundation

struct AgentRunner {
    enum Failure: LocalizedError {
        case invalidModel, unavailable, noReply, timedOut

        var errorDescription: String? {
            switch self {
            case .invalidModel:
                return String(localized: "Check the AI model name.")
            case .unavailable:
                return String(localized: "Could not start the AI. Check its installation and free disk space.")
            case .noReply:
                return String(localized: "No AI reply. Check your sign-in, model, and effort.")
            case .timedOut:
                return String(localized: "The AI timed out. Try again later.")
            }
        }
    }

    static func run(
        _ settings: AgentSettings, transcript: Data, executable: URL, timeout: TimeInterval = 600,
        codexConfig: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/config.toml")
    ) throws -> Data {
        guard !settings.model.hasPrefix("-"), !settings.model.contains(where: \.isNewline),
              !settings.model.contains("\0") else { throw Failure.invalidModel }
        guard let text = String(data: transcript, encoding: .utf8),
              !text.allSatisfy(\.isWhitespace) else { throw Failure.noReply }

        var input = transcript
        var arguments: [String]
        switch settings.provider {
        case .codex:
            arguments = [
                "exec", "--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only",
                "--ignore-user-config", "--ignore-rules", "--disable", "shell_tool", "--disable", "apps",
                "--disable", "plugins", "--disable", "browser_use", "--disable", "multi_agent",
                "--disable", "view_image", "--disable", "image_generation", "--disable", "computer_use",
                "--disable", "hooks", "--disable", "goals", "-c", #"web_search="disabled""#,
            ]
            arguments += try AgentCLI.codexStoreArguments(config: codexConfig)
        case .claude:
            arguments = [
                "--print", "--safe-mode", "--no-session-persistence", "--tools", "", "--strict-mcp-config",
                "--disable-slash-commands", "--permission-mode", "dontAsk",
            ]
        case .grok:
            arguments = [
                "-p", "--verbatim", "--deny", "*", "--permission-mode", "dontAsk", "--no-memory",
                "--disable-web-search", "--no-subagents", "--sandbox", "strict",
            ]
        case .antigravity:
            arguments = [
                "--input-format", "stream-json", "--output-format", "stream-json", "--no-server",
                "--mode", "plan", "--sandbox", "--disable-slash-commands",
                "--settings", #"{"toolPermission":"strict"}"#,
            ]
            input = try JSONSerialization.data(withJSONObject: ["event": "user", "message": ["content": text]])
            input.append(10)
        }
        if !settings.model.isEmpty { arguments += ["--model", settings.model] }
        if let effort = settings.effort {
            arguments += settings.provider == .codex
                ? ["-c", "model_reasoning_effort=\"\(effort.rawValue)\""]
                : ["--effort", effort.rawValue]
        }
        if settings.provider == .codex { arguments.append("-") }
        let (status, output) = try execute(executable, arguments: arguments, input: input, timeout: timeout)
        guard status == 0 else { throw Failure.noReply }
        let reply = settings.provider == .antigravity ? try antigravityReply(output) : output
        guard let answer = String(data: reply, encoding: .utf8), !answer.allSatisfy(\.isWhitespace) else {
            throw Failure.noReply
        }
        return reply
    }

    private static func antigravityReply(_ output: Data) throws -> Data {
        struct Event: Decodable {
            struct Result: Decodable {
                let status, response: String
            }
            let event: String
            let result: Result
        }
        guard let last = output.split(separator: 10).last,
              let event = try? JSONDecoder().decode(Event.self, from: last),
              event.event == "result", event.result.status == "SUCCESS" else { throw Failure.noReply }
        return Data(event.result.response.utf8)
    }

    static func execute(
        _ executable: URL, arguments: [String], input: Data? = nil, timeout: TimeInterval
    ) throws -> (status: Int32, output: Data) {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fs = FileManager.default
        do {
            try fs.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fs.removeItem(at: folder) }

            func stream(_ name: String) throws -> FileHandle {
                let file = folder.appendingPathComponent(name)
                try Data().write(to: file, options: .withoutOverwriting)
                let handle = try FileHandle(forUpdating: file)
                try fs.removeItem(at: file)
                return handle
            }

            let stdin = try input.map { data in
                let handle = try stream("in")
                try handle.write(contentsOf: data)
                try handle.seek(toOffset: 0)
                return handle
            }
            let stdout = try stream("out")
            defer {
                try? stdin?.close()
                try? stdout.close()
            }
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = AgentCLI.environment(for: executable)
            process.currentDirectoryURL = folder
            process.standardInput = stdin ?? FileHandle.nullDevice
            process.standardOutput = stdout
            process.standardError = FileHandle.nullDevice

            let finished = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in finished.signal() }
            try process.run()
            guard finished.wait(timeout: .now() + timeout) == .success else {
                if process.isRunning {
                    let pid = process.processIdentifier
                    kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
                }
                throw Failure.timedOut
            }
            try stdout.seek(toOffset: 0)
            return (process.terminationStatus, try stdout.readToEnd() ?? Data())
        } catch let error as Failure {
            throw error
        } catch {
            throw Failure.unavailable
        }
    }
}
