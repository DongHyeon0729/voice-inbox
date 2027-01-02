import AppKit

enum AgentCLI {
    static func environment(for executable: URL) -> [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let bin = executable.deletingLastPathComponent().path
        var environment = [
            "HOME": home,
            "PATH": "\(bin):\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8"
        ]
        if executable.lastPathComponent == AgentProvider.grok.command {
            environment["GROK_CLAUDE_HOOKS_ENABLED"] = "false"
            environment["GROK_CURSOR_HOOKS_ENABLED"] = "false"
        }
        return environment
    }

    static func codexStoreArguments(config: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: config.path) else { return [] }
        let python = URL.applicationSupportDirectory.appending(path: "VoiceInbox/runtime/bin/python")
        let readStore = """
        import sys, tomllib
        with open(sys.argv[1], "rb") as config:
            store = tomllib.load(config).get("cli_auth_credentials_store", "")
        if store not in ("", "file", "keyring", "auto", "ephemeral"):
            sys.exit(1)
        sys.stdout.write(store)
        """
        let result = try AgentRunner.execute(python, arguments: ["-I", "-c", readStore, config.path], timeout: 5)
        guard result.status == 0 else { throw AgentRunner.Failure.unavailable }
        guard !result.output.isEmpty else { return [] }
        let store = String(decoding: result.output, as: UTF8.self)
        return ["-c", "cli_auth_credentials_store=\"\(store)\""]
    }
}

extension AgentProvider {
    var installation: URL {
        switch self {
        case .codex: return URL(string: "https://developers.openai.com/codex/cli/")!
        case .claude: return URL(string: "https://code.claude.com/docs/en/quickstart")!
        case .antigravity: return URL(string: "https://antigravity.google/docs/getting-started/?tab=cli")!
        case .grok: return URL(string: "https://docs.grok.com/build/overview")!
        }
    }

    var loginArguments: [String] {
        self == .claude ? ["auth", "login"] : ["login"]
    }

    var statusArguments: [String] {
        switch self {
        case .codex: return ["login", "status"]
        case .claude: return ["auth", "status"]
        case .antigravity: return ["login", "--status"]
        case .grok: return ["whoami", "--format", "json"]
        }
    }
}

extension AgentCLI {
    enum Connection: Equatable {
        case checking, missing, signedOut, connected, unavailable
    }

    static func executable(for provider: AgentProvider, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let fs = FileManager.default
        let node = home.appending(path: ".nvm/versions/node")
        let versions = (try? fs.contentsOfDirectory(atPath: node.path)) ?? []
        let nodeBins = versions.filter { $0.hasPrefix("v") }.sorted {
            $0.compare($1, options: .numeric) == .orderedDescending
        }.map { node.appending(path: $0 + "/bin") }
        let bins = [
            home.appending(path: ".local/bin"), URL(filePath: "/opt/homebrew/bin"),
            URL(filePath: "/usr/local/bin"), home.appending(path: ".npm-global/bin"),
            home.appending(path: ".volta/bin"), home.appending(path: ".bun/bin"),
        ] + nodeBins
        return bins.lazy.map { $0.appending(path: provider.command) }.first {
            var directory: ObjCBool = false
            return fs.fileExists(atPath: $0.path, isDirectory: &directory)
                && !directory.boolValue && fs.isExecutableFile(atPath: $0.path)
        }
    }

    static func connection(_ provider: AgentProvider, executable: URL?) -> Connection {
        guard let executable else { return .missing }
        guard let result = try? AgentRunner.execute(executable, arguments: provider.statusArguments, timeout: 12)
        else { return .unavailable }
        if result.status == 1 { return .signedOut }
        guard result.status == 0 else { return .unavailable }
        if provider == .grok {
            struct Status: Decodable { let isAuthenticated: Bool }
            guard let status = try? JSONDecoder().decode(Status.self, from: result.output) else { return .unavailable }
            if !status.isAuthenticated { return .signedOut }
        }
        return .connected
    }

    static func models(for provider: AgentProvider, executable: URL) -> [String] {
        switch provider {
        case .codex:
            struct Catalog: Decodable {
                struct Model: Decodable { let slug, visibility: String }
                let models: [Model]
            }
            let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/models_cache.json")
            guard let data = try? Data(contentsOf: file),
                  let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { return [] }
            return catalog.models.filter { $0.visibility == "list" }.map(\.slug)
        case .claude:
            return ["sonnet", "opus", "haiku"]
        case .antigravity, .grok:
            guard let list = try? AgentRunner.execute(executable, arguments: ["models"], timeout: 12),
                  list.status == 0 else { return [] }
            return modelIDs(in: String(decoding: list.output, as: UTF8.self))
        }
    }

    static func modelIDs(in list: String) -> [String] {
        var models: [String] = []
        for line in list.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard let id = words.first(where: { !["*", "-", "•"].contains($0) }),
                  id.contains("-"), id.first?.isLetter == true,
                  id.allSatisfy({ $0.isLetter || $0.isNumber || "-._/".contains($0) }),
                  !models.contains(String(id)) else { continue }
            models.append(String(id))
        }
        return models
    }
}

extension AgentCLI {
    static func loginScript(for provider: AgentProvider, executable: URL) -> String {
        func quote(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let environment = environment(for: executable).map { quote($0.key + "=" + $0.value) }
        let command = environment + [quote(executable.path)] + provider.loginArguments
        return """
        #!/bin/sh
        /bin/rm -f -- "$0"
        cd "$HOME" || exit 1
        exec /usr/bin/env -i TERM=xterm-256color \(command.joined(separator: " "))
        """
    }

    @MainActor
    static func signIn(to provider: AgentProvider, executable: URL) async throws {
        let script = loginScript(for: provider, executable: executable)
        let file = URL.temporaryDirectory.appending(path: "\(provider.command)-\(UUID()).command")
        try Data(script.utf8).write(to: file, options: .withoutOverwriting)
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            let terminal = URL(filePath: "/System/Applications/Utilities/Terminal.app")
            try await NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: .init())
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }
}
