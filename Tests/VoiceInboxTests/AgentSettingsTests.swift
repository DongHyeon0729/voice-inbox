import Foundation
import Testing
@testable import VoiceInbox

struct AgentSettingsTests {
    @Test func onlyExplicitlyEnabledSettingsSendMemos() throws {
        let name = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }

        var preferences = AgentPreferences.load(from: store)
        #expect(preferences.active == nil)
        preferences.provider = .claude
        preferences.model = "sonnet"
        preferences.effort = .high
        preferences.enabled = true
        preferences.save(to: store)
        preferences = AgentPreferences.load(from: store)
        #expect(preferences.active == AgentSettings(provider: .claude, model: "sonnet", effort: .high))
        preferences.provider = .codex
        #expect(preferences.model.isEmpty)
        #expect(preferences.effort == nil)
        preferences.model = "test-model"
        preferences.provider = .claude
        preferences.enabled = false
        preferences.save(to: store)
        let disabled = AgentPreferences.load(from: store)
        #expect(disabled.active == nil)
        #expect(disabled.model == "sonnet")
        #expect(disabled.effort == .high)
        store.set(Data("invalid".utf8), forKey: "agentSettings")
        #expect(AgentPreferences.load(from: store).active == nil)
    }
}
