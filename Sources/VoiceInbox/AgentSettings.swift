import Foundation

enum AgentProvider: String, CaseIterable, Codable, Sendable {
    case codex, claude, antigravity, grok

    var command: String {
        self == .antigravity ? "agy" : rawValue
    }

    var name: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .grok: return "Grok Build"
        }
    }
}

enum AgentEffort: String, Codable, Sendable {
    case low, medium, high, xhigh, max
}

struct AgentSettings: Codable, Equatable, Sendable {
    let provider: AgentProvider
    let model: String
    let effort: AgentEffort?
}

struct AgentPreferences: Codable, Equatable {
    var enabled = false
    var provider: AgentProvider = .codex
    private var models: [AgentProvider: String] = [:]
    private var efforts: [AgentProvider: AgentEffort] = [:]

    var supportedEfforts: [AgentEffort] {
        if provider == .antigravity && model.localizedCaseInsensitiveContains("orchestrator") { return [] }
        if provider == .grok { return [.low, .medium, .high, .xhigh] }
        return [.low, .medium, .high, .xhigh, .max]
    }

    var model: String {
        get { models[provider] ?? "" }
        set {
            if model != newValue { efforts[provider] = nil }
            models[provider] = newValue
        }
    }

    var effort: AgentEffort? {
        get {
            guard let value = efforts[provider], supportedEfforts.contains(value) else { return nil }
            return value
        }
        set { efforts[provider] = newValue }
    }

    var active: AgentSettings? {
        guard enabled else { return nil }
        return AgentSettings(provider: provider, model: model.trimmingCharacters(in: .whitespacesAndNewlines), effort: effort)
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: "agentSettings"),
              let preferences = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return preferences
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: "agentSettings")
    }
}
