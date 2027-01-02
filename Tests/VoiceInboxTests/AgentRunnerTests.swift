import Foundation
import Testing
@testable import VoiceInbox

struct AgentRunnerTests {
    private func executable(_ script: String) throws -> URL {
        let folder = URL.temporaryDirectory.appendingPathComponent("Test \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let path = folder.appendingPathComponent("fake agent")
        let body = """
            #!/bin/sh
            set -eu
            out="${0%/*}"
            pwd > "$out/work"
            printf '%s\\n' "$@" > "$out/args"
            \(script)
            """
        try Data(body.utf8).write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        return path
    }

    @Test(arguments: AgentProvider.allCases)
    func sendsOneLongPromptAndReturnsOnlyTheReply(provider: AgentProvider) throws {
        let agent = try executable(#"""
            cat > "$out/input"
            echo 'sensitive diagnostics' >&2
            if [ -e "$out/antigravity" ]; then
                echo '{"event":"step_update"}'
                printf '%s\n' '{"event":"result","result":{"status":"SUCCESS","response":"Feedback\n"}}'
            else
                echo Feedback
            fi
            """#)
        let folder = agent.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        if provider == .antigravity { try Data().write(to: folder.appendingPathComponent("antigravity")) }
        let cue = "1\n00:00:01,230 --> 00:00:03,900\n\u{C758}\u{ACAC} \"$HOME\" 'a' & \u{1F600}\n\n"
        let text = String(repeating: cue, count: 9_000)
        let settings = AgentSettings(provider: provider, model: "My Model (High)", effort: .high)
        let reply = try AgentRunner.run(settings, transcript: Data(text.utf8), executable: agent)
        #expect(reply == Data("Feedback\n".utf8))
        let input = try Data(contentsOf: folder.appendingPathComponent("input"))
        if provider == .antigravity {
            #expect(input.split(separator: 10).count == 1)
            let event = try #require(try JSONSerialization.jsonObject(with: input) as? [String: Any])
            #expect(event["event"] as? String == "user")
            let message = try #require(event["message"] as? [String: String])
            #expect(message["content"] == text)
        } else {
            #expect(input == Data(text.utf8))
        }
        let args = try String(contentsOf: folder.appendingPathComponent("args")).components(separatedBy: "\n")
        #expect(!args.contains { $0.contains("\u{C758}\u{ACAC}") })
        func option(_ key: String) -> String? { args.drop(while: { $0 != key }).dropFirst().first }
        #expect(option("--model") == "My Model (High)")
        if provider == .codex {
            #expect(args.contains(#"model_reasoning_effort="high""#))
            #expect(option("--sandbox") == "read-only")
        } else {
            #expect(option("--effort") == "high")
        }
        switch provider {
        case .codex:
            #expect(args.contains("--ignore-user-config"))
            let disabled = zip(args, args.dropFirst()).filter { $0.0 == "--disable" }.map { $0.1 }
            #expect(disabled.contains("view_image"))
            #expect(disabled.contains("image_generation"))
            #expect(disabled.contains("computer_use"))
        case .claude: #expect(option("--tools") == "")
        case .antigravity: #expect(option("--settings") == #"{"toolPermission":"strict"}"#)
        case .grok: #expect(option("--deny") == "*")
        }
        let work = try String(contentsOf: folder.appendingPathComponent("work")).trimmingCharacters(in: .newlines)
        #expect(!FileManager.default.fileExists(atPath: work))
    }

    @Test func preservesOnlyTheCodexCredentialStoreAndRefusesMalformedConfig() throws {
        let agent = try executable("cat")
        let folder = agent.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = folder.appending(path: "config.toml")
        let profile = AgentSettings(provider: .codex, model: "", effort: nil)
        let text = Data("Test message".utf8)
        try Data("cli_auth_credentials_store = 'keyring' # preferred\nmodel_provider = 'other'".utf8).write(to: config)
        let reply = try AgentRunner.run(profile, transcript: text, executable: agent, codexConfig: config)
        #expect(reply == text)
        let args = try String(contentsOf: folder.appending(path: "args"))
        #expect(args.contains(#"cli_auth_credentials_store="keyring""#))
        #expect(!args.contains("other"))
        try Data("cli_auth_credentials_store =".utf8).write(to: config)
        #expect(throws: AgentRunner.Failure.unavailable) {
            try AgentRunner.run(profile, transcript: text, executable: agent, codexConfig: config)
        }
    }

    @Test func omitsDefaultsAndHandlesLargeOutputs() throws {
        let agent = try executable(#"""
            if grep -E 'model|effort' "$out/args"; then exit 9; fi
            head -c 200000 /dev/zero >&2
            cat
            """#)
        defer { try? FileManager.default.removeItem(at: agent.deletingLastPathComponent()) }
        let prompt = Data(repeating: 65, count: 200_000)
        let settings = AgentSettings(provider: .claude, model: "", effort: nil)
        #expect(try AgentRunner.run(settings, transcript: prompt, executable: agent) == prompt)
    }

    @Test(arguments: [
        (AgentProvider.codex, "echo private >&2; echo secret; exit 1"),
        (.claude, "echo '  '"),
        (.antigravity, #"echo '{"event":"result","result":{"status":"ERROR","response":"secret"}}'"#),
        (.antigravity, "echo malformed"),
    ])
    func rejectsFailuresAndEmptyOrIncompleteReplies(provider: AgentProvider, script: String) throws {
        let agent = try executable(script)
        defer { try? FileManager.default.removeItem(at: agent.deletingLastPathComponent()) }
        let settings = AgentSettings(provider: provider, model: "", effort: nil)
        #expect(throws: AgentRunner.Failure.noReply) {
            try AgentRunner.run(settings, transcript: Data("Question".utf8), executable: agent)
        }
    }

    @Test func checksSignInWithoutSendingData() throws {
        let agent = try executable(#"""
            if read -r line; then exit 2; fi
            echo 'sign in' >&2
            echo '{}'
            exit 1
            """#)
        defer { try? FileManager.default.removeItem(at: agent.deletingLastPathComponent()) }
        let result = try AgentRunner.execute(agent, arguments: ["auth", "status"], timeout: 5)
        #expect(result.status == 1)
        #expect(result.output == Data("{}\n".utf8))
    }

    @Test func ignoresBlankTranscripts() throws {
        let settings = AgentSettings(provider: .codex, model: "", effort: nil)
        #expect(throws: AgentRunner.Failure.noReply) {
            try AgentRunner.run(settings, transcript: Data(" \n".utf8), executable: URL(filePath: "/nonexistent"))
        }
    }

    @Test func doesNotRunAFlagAsAModel() throws {
        let settings = AgentSettings(provider: .grok, model: "--always-approve", effort: nil)
        #expect(throws: AgentRunner.Failure.invalidModel) {
            try AgentRunner.run(settings, transcript: Data("Question".utf8), executable: URL(filePath: "/nonexistent"))
        }
    }

    @Test func stopsAnUnresponsiveCommand() throws {
        let agent = try executable("trap '' TERM\nsleep 20")
        defer { try? FileManager.default.removeItem(at: agent.deletingLastPathComponent()) }
        let settings = AgentSettings(provider: .codex, model: "", effort: nil)
        #expect(throws: AgentRunner.Failure.timedOut) {
            try AgentRunner.run(settings, transcript: Data("Question".utf8), executable: agent, timeout: 0.3)
        }
    }
}
