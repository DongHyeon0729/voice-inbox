import SwiftUI

extension AgentEffort {
    var title: String {
        switch self {
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        case .xhigh: return String(localized: "Extra High")
        case .max: return String(localized: "Maximum")
        }
    }
}

struct AgentSettingsView: View {
    @State var preferences: AgentPreferences
    let subtitles: Bool
    let finish: (AgentPreferences?) -> Void

    @State private var connection = AgentCLI.Connection.checking
    @State private var models: [String] = []
    @State private var checkID = UUID()
    @State private var editingModel = false
    @State private var loginFailed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var provider: AgentProvider { preferences.provider }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker(String(localized: "Agent"), selection: $preferences.provider) {
                        ForEach(AgentProvider.allCases, id: \.self) { agent in
                            Text(agent.name).tag(agent)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    account
                }
                Section {
                    Picker(String(localized: "Model"), selection: chosenModel) {
                        Text(String(localized: "Default")).tag(Optional(""))
                        ForEach(modelChoices, id: \.self) { model in
                            Text(model).tag(Optional(model))
                        }
                        Text(String(localized: "Enter Model ID…")).tag(String?.none)
                    }
                    if editingModel {
                        TextField(String(localized: "Model ID"), text: $preferences.model)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                    }
                    if invalidModel && !preferences.model.isEmpty {
                        Text(String(localized: "Check the AI model name."))
                    }
                    Picker(String(localized: "Reasoning Effort"), selection: $preferences.effort) {
                        Text(String(localized: "Default")).tag(AgentEffort?.none)
                        ForEach(preferences.supportedEfforts, id: \.self) { effort in
                            Text(effort.title).tag(Optional(effort))
                        }
                    }
                    .disabled(preferences.supportedEfforts.isEmpty)
                }
                Section {
                    Toggle(String(localized: "Send New Recordings as Text"), isOn: $preferences.enabled)
                        .toggleStyle(.switch)
                        .disabled(!preferences.enabled && connection != .connected)
                } footer: {
                    Text(notice)
                        .font(.callout)
                        .foregroundStyle(Color(nsColor: .labelColor))
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button(String(localized: "Cancel")) { finish(nil) }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Done")) { finish(preferences) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(preferences.enabled && (connection != .connected || invalidModel))
            }
            .padding(14)
        }
        .frame(width: 450, height: 408)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: connection)
        .onChange(of: provider) {
            editingModel = false
            preferences.enabled = false
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .task(id: checkID) { await checkConnection() }
    }

    private var modelChoices: [String] {
        if !editingModel && !preferences.model.isEmpty && !models.contains(preferences.model) {
            return [preferences.model] + models
        }
        return models
    }

    private var chosenModel: Binding<String?> {
        Binding {
            editingModel ? nil : preferences.model
        } set: { choice in
            editingModel = choice == nil
            if let choice { preferences.model = choice }
        }
    }

    private var invalidModel: Bool {
        let model = preferences.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return (editingModel && model.isEmpty) || model.hasPrefix("-")
    }

    private var notice: String {
        let contents = subtitles
            ? String(localized: "After each recording, the agent receives the full SRT subtitles with timestamps.")
            : String(localized: "After each recording, the agent receives the full memo text.")
        var text = contents + " " + String(localized: "Replies are saved in the memo folder. Your plan’s usage limits and charges apply.")
        if provider == .antigravity || provider == .grok {
            text += " " + String(localized: "The agent may keep a copy in its history and share text with your configured integrations.")
        }
        return text
    }

    @ViewBuilder
    private var account: some View {
        HStack {
            switch connection {
            case .checking:
                ProgressView().controlSize(.small)
                Text(String(localized: "Checking sign-in…"))
                Spacer()
            case .missing:
                Text(String(localized: "CLI not installed"))
                Spacer()
                Link(String(localized: "Installation Guide"), destination: provider.installation)
            case .connected:
                Label(String(localized: "Signed in"), systemImage: "checkmark.circle.fill")
                Spacer()
            case .signedOut, .unavailable:
                Text(connection == .signedOut
                     ? String(localized: "Signed out")
                     : String(localized: "Could not check sign-in."))
                Spacer()
                Button(String(localized: "Sign In via Terminal…")) { signIn() }
            }
            Button { refresh() } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(connection == .checking)
            .help(String(localized: "Check Again"))
            .accessibilityLabel(String(localized: "Check Again"))
        }
        if loginFailed {
            Text(String(localized: "Could not open Terminal. Try again."))
        }
    }

    private func refresh() {
        loginFailed = false
        connection = .checking
        models = []
        checkID = UUID()
    }

    private func checkConnection() async {
        let target = provider
        let executable = AgentCLI.executable(for: target)
        let status = await Task.detached {
            AgentCLI.connection(target, executable: executable)
        }.value
        guard !Task.isCancelled, target == provider else { return }
        connection = status
        if status == .connected, let executable {
            let choices = await Task.detached { AgentCLI.models(for: target, executable: executable) }.value
            guard !Task.isCancelled, target == provider else { return }
            models = choices
        }
    }

    private func signIn() {
        let target = provider
        guard let executable = AgentCLI.executable(for: target) else { refresh(); return }
        Task {
            do {
                try await AgentCLI.signIn(to: target, executable: executable)
            } catch {
                if provider == target { loginFailed = true }
            }
        }
    }
}
