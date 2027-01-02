import Foundation
import Testing
@testable import VoiceInbox

struct AgentCLITests {
    @Test(arguments: AgentProvider.allCases)
    func signInAndStatusUseTheSameCommand(provider: AgentProvider) throws {
        let home = URL.temporaryDirectory.appending(path: "Mac's Home \(UUID())")
        defer { try? FileManager.default.removeItem(at: home) }
        let bin = home.appending(path: ".local/bin")
        let fs = FileManager.default
        try fs.createDirectory(at: bin, withIntermediateDirectories: true)
        let program = bin.appending(path: provider.command)
        let script = #"""
        #!/bin/sh
        set -eu
        dir="${0%/*}"
        case "${0##*/} $*" in
            "codex login"|"claude auth login"|"agy login"|"grok login")
                touch "$dir/session" ;;
            "codex login status"|"claude auth status"|"agy login --status")
                test -f "$dir/session" ;;
            "grok whoami --format json")
                if test -f "$dir/session"; then
                    echo '{"isAuthenticated":true}'
                else
                    echo '{"isAuthenticated":false}'
                fi ;;
            *) exit 2 ;;
        esac
        """#
        try Data(script.utf8).write(to: program)
        try fs.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let cli = try #require(AgentCLI.executable(for: provider, home: home))
        #expect(cli == program)
        #expect(AgentCLI.connection(provider, executable: nil) == .missing)
        #expect(AgentCLI.connection(provider, executable: cli) == .signedOut)
        let file = home.appending(path: "sign-in.command")
        try Data(AgentCLI.loginScript(for: provider, executable: cli).utf8).write(to: file)
        let result = try AgentRunner.execute(URL(filePath: "/bin/sh"), arguments: [file.path], timeout: 5)
        #expect(result.status == 0)
        #expect(!fs.fileExists(atPath: file.path))
        #expect(AgentCLI.connection(provider, executable: cli) == .connected)
    }

    @Test func grokDoesNotImportHooksFromOtherAgents() {
        let environment = AgentCLI.environment(for: URL(filePath: "/usr/local/bin/grok"))
        #expect(environment["GROK_CLAUDE_HOOKS_ENABLED"] == "false")
        #expect(environment["GROK_CURSOR_HOOKS_ENABLED"] == "false")
    }

    @Test func listsModelIDsWithoutHeadingsOrDuplicates() {
        let list = """
        Available models:
          * gemini-3.8-flash-high Gemini 3.8 Flash (High)
          grok-4.7 (default)
          grok-4.7
          --flag
        """
        #expect(AgentCLI.modelIDs(in: list) == ["gemini-3.8-flash-high", "grok-4.7"])
    }
}
