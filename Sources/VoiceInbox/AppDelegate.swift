import AVFoundation
import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, AVAudioRecorderDelegate {
    private enum Capture {
        case idle
        case interrupted
        case requestingPermission
        case recording(AVAudioRecorder)
    }

    let menu = NSMenu()
    private lazy var statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let queue: TranscriptionQueue
    private let delivery: AgentDelivery
    private var preferences = AgentPreferences.load()
    private var settingsWindow: NSWindow?
    private var shortcut: RecordShortcut?
    private var capture = Capture.idle
    private var timer: Timer?
    private var currentSymbol: String?
    private var result: Conversion?
    private var confirmation: Task<Void, Never>?
    private var quitting = false

    private var folder: URL {
        get {
            UserDefaults.standard.url(forKey: "folder")
                ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "inbox")
        }
        set { UserDefaults.standard.set(newValue, forKey: "folder") }
    }

    private var subtitles: Bool {
        get { UserDefaults.standard.bool(forKey: "subtitles") }
        set { UserDefaults.standard.set(newValue, forKey: "subtitles") }
    }

    private var language: SpokenLanguage {
        get {
            UserDefaults.standard.string(forKey: "language").flatMap(SpokenLanguage.init)
                ?? .preferred(among: Locale.preferredLanguages)
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "language") }
    }

    init(queue: TranscriptionQueue, delivery: AgentDelivery) {
        self.queue = queue
        self.delivery = delivery
        super.init()
        queue.onTranscript = { [weak delivery] settings, transcript, memo in
            delivery?.enqueue(settings, transcript: transcript, memo: memo)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        shortcut = RecordShortcut { [weak self] in self?.toggleRecording() }
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        queue.onChange = { [weak self] in self?.workChanged() }
        delivery.onChange = { [weak self] in self?.workChanged() }
        queue.onFinish = { [weak self] result in
            guard let self else { return }
            self.result = result
            confirmation?.cancel()
            confirmation = nil
            if case .saved = result {
                confirmation = Task {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    self.confirmation = nil
                    self.updateButton()
                }
            }
            refresh()
        }
        queue.restore()
        refresh()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { statusItem.button?.performClick(nil) }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        stopRecording()
        guard queue.remaining + delivery.remaining > 0 else {
            return confirmQuit() ? .terminateNow : .terminateCancel
        }
        quitting = true
        refresh()
        return .terminateLater
    }

    private func workChanged() {
        if quitting && queue.remaining == 0 && delivery.remaining == 0 {
            quitting = false
            NSApp.reply(toApplicationShouldTerminate: confirmQuit())
        }
        refresh()
    }

    private func confirmQuit() -> Bool {
        guard delivery.failure != nil else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Quit with unfinished AI requests?")
        alert.informativeText = String(localized: "Your memos are saved. Quitting clears failed requests and any unsaved AI replies.")
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Quit Voice Inbox"))
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc private func toggleRecording() {
        guard !quitting else { return }
        switch capture {
        case .recording:
            stopRecording()
        case .requestingPermission:
            break
        case .idle, .interrupted:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: startRecording()
            case .notDetermined: requestAccess(record: true)
            default: refresh()
            }
        }
    }

    @objc private func authorize() {
        requestAccess(record: false)
    }

    private func requestAccess(record: Bool) {
        switch capture {
        case .idle, .interrupted: break
        case .requestingPermission, .recording: return
        }
        capture = .requestingPermission
        refresh()
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            capture = .idle
            if granted && record && !quitting { startRecording() } else { refresh() }
        }
    }

    private func startRecording() {
        let audio: URL
        do {
            audio = try queue.begin(in: folder, subtitles: subtitles, language: language, agent: preferences.active)
        } catch {
            result = .failed(String(localized: "Could not create the recording. Check your free disk space."))
            refresh()
            return
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        guard let recorder = try? AVAudioRecorder(url: audio, settings: settings),
            recorder.record()
        else {
            if !FileManager.default.fileExists(atPath: audio.path)
                || (try? AVAudioFile(forReading: audio).length) == 0
            {
                queue.cancelEmpty(audio)
            } else {
                queue.enqueue(audio, interrupted: true)
            }
            result = .failed(String(localized: "Could not start recording. Check your microphone."))
            refresh()
            return
        }
        recorder.delegate = self
        capture = .recording(recorder)
        result = nil
        let clock = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, case .recording(let active) = self.capture else { return }
                if active.isRecording { self.updateButton() } else { self.stopRecording(interrupted: true) }
            }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
        refresh()
    }

    private func stopRecording(interrupted: Bool = false) {
        guard case .recording(let recorder) = capture else { return }
        capture = interrupted ? .interrupted : .idle
        timer?.invalidate()
        timer = nil
        recorder.delegate = nil
        recorder.stop()
        queue.enqueue(recorder.url, interrupted: interrupted)
        refresh()
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        handleInterruption(recorder.url)
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        handleInterruption(recorder.url)
    }

    private nonisolated func handleInterruption(_ audio: URL) {
        Task { @MainActor in
            guard case .recording(let recorder) = capture, recorder.url == audio else { return }
            stopRecording(interrupted: true)
        }
    }

    private func refresh() {
        updateButton()
        menuNeedsUpdate(menu)
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let symbol: String
        let label: String
        var elapsed = ""
        switch capture {
        case .recording(let recorder):
            symbol = "record.circle"
            let seconds = Int(recorder.currentTime)
            elapsed = String(format: " %02d:%02d", seconds / 60, seconds % 60)
            label = String(localized: "Recording") + elapsed
        case .requestingPermission:
            symbol = "mic.badge.plus"
            label = String(localized: "Waiting for Microphone Access")
        case .interrupted:
            symbol = "exclamationmark.triangle"
            label = String(localized: "Recording was interrupted. Check your microphone.")
        case .idle:
            let permission = AVCaptureDevice.authorizationStatus(for: .audio)
            if queue.remaining > 0 {
                symbol = "hourglass"
                label = String(localized: "Transcribing")
            } else if permission == .denied || permission == .restricted {
                symbol = "mic.slash"
                label = String(localized: "Microphone access needed")
            } else if case .failed(let problem) = result {
                symbol = "exclamationmark.triangle"
                label = problem
            } else if let current = delivery.current {
                symbol = "ellipsis.message"
                label = String(localized: "Waiting for AI Reply") + " · " + current.provider.name
            } else if let failure = delivery.failure {
                symbol = "exclamationmark.triangle"
                label = failure
            } else if case .saved = result, confirmation != nil {
                symbol = "checkmark.circle"
                label = String(localized: "Memo saved")
            } else if case .noSpeech = result {
                symbol = "waveform.slash"
                label = String(localized: "No speech was recognized. The recording was kept.")
            } else if queue.hasFailures || shortcut == nil {
                symbol = "exclamationmark.triangle"
                label = queue.hasFailures ? String(localized: "Some recordings are not saved") : String(localized: "Shortcut not available")
            } else {
                symbol = "waveform"
                label = String(localized: "Voice Inbox")
            }
        }
        if symbol != currentSymbol {
            if currentSymbol != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let transition = CATransition()
                transition.duration = 0.12
                button.layer?.add(transition, forKey: "capture")
            }
            currentSymbol = symbol
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.image =
                elapsed.isEmpty ? image : image?.withSymbolConfiguration(.init(paletteColors: [.systemRed]))
            button.imagePosition = elapsed.isEmpty ? .imageOnly : .imageLeading
        }
        button.title = elapsed
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, _ action: Selector? = nil) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = action != nil
            return item
        }
        if quitting {
            add(String(localized: "Quitting when all tasks finish."))
            return
        }

        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        let record: NSMenuItem
        switch capture {
        case .idle, .interrupted:
            record = add(String(localized: "Start Recording"), #selector(toggleRecording))
            if permission == .notDetermined {
                add(String(localized: "Allow Microphone Access…"), #selector(authorize))
            } else if permission != .authorized {
                record.isEnabled = false
                add(String(localized: "Open Microphone Settings…"), #selector(openPermissions))
            }
        case .recording:
            record = add(String(localized: "Stop and Save Recording"), #selector(toggleRecording))
        case .requestingPermission:
            record = add(String(localized: "Waiting for Microphone Access"))
        }
        if shortcut == nil {
            add(String(localized: "The shortcut ⌃⌥R is not available."))
        } else {
            record.badge = NSMenuItemBadge(string: "⌃⌥R")
        }

        if case .interrupted = capture {
            add(String(localized: "Recording was interrupted. Check your microphone."))
        }
        if queue.remaining > 0 { add(String(localized: "Transcribing (\(queue.remaining))")) }
        switch result {
        case .saved(let file):
            if FileManager.default.fileExists(atPath: file.path) {
                add(String(localized: "Show Last Memo"), #selector(revealSaved)).toolTip = file.path
            }
        case .failed(let message): add(message)
        case .noSpeech: add(String(localized: "No speech was recognized."))
        case nil: break
        }
        if queue.hasFailures || queue.hasUnrecognizedAudio {
            menu.addItem(.separator())
            add(String(localized: "Open Kept Recordings"), #selector(openPending))
            if queue.hasFailures {
                add(String(localized: "Save All Failed Recordings to the Current Folder"), #selector(retry))
            }
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: (folder.path as NSString).abbreviatingWithTildeInPath))
        add(String(localized: "Open Memo Folder"), #selector(openFolder))
        let change = add(String(localized: "Change Memo Folder…"), #selector(chooseFolder))
        let srt = add(String(localized: "Also Save SRT Subtitles"), #selector(toggleSubtitles))
        srt.state = subtitles ? .on : .off
        srt.isEnabled = settingsWindow == nil
        let spoken = menu.addItem(withTitle: String(localized: "Spoken Language"), action: nil, keyEquivalent: "")
        spoken.submenu = languageMenu()
        if case .recording = capture {
            change.isEnabled = false
            srt.isEnabled = false
            spoken.isEnabled = false
        }

        menu.addItem(.separator())
        let settings = add(String(localized: "Send to AI…"), #selector(openAgentSettings))
        settings.badge = NSMenuItemBadge(string: preferences.active?.provider.name ?? String(localized: "Off"))
        if let current = delivery.current {
            add(String(localized: "Waiting for AI Reply") + " · " + current.provider.name)
        }
        if let file = delivery.lastReply, FileManager.default.fileExists(atPath: file.path) {
            add(String(localized: "Show Last AI Reply"), #selector(revealReply)).toolTip = file.path
        }
        if let problem = delivery.failure, let failed = delivery.failedSettings, let memo = delivery.failedMemo {
            menu.addItem(.sectionHeader(title: memo.lastPathComponent))
            add(problem)
            let retry: String
            if delivery.hasUnsavedReply {
                retry = String(localized: "Retry Saving Reply")
            } else if let updated = preferences.active, updated.provider == failed.provider, updated != failed {
                retry = String(localized: "Retry with New Settings") + " · " + failed.provider.name
            } else {
                retry = String(localized: "Send Again") + " · " + failed.provider.name
            }
            add(retry, #selector(retryDelivery)).toolTip = memo.path
            add(delivery.hasUnsavedReply ? String(localized: "Discard Reply…") : String(localized: "Dismiss Failure"),
                #selector(dismissFailure))
        }

        menu.addItem(.separator())
        let login = SMAppService.mainApp.status
        let title = login == .requiresApproval ? String(localized: "Open Login Items Settings…") : String(localized: "Open at Login")
        add(title, #selector(toggleLogin)).state = login == .enabled ? .on : .off
        add(String(localized: "Quit Voice Inbox"), #selector(quit))
    }

    private func languageMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let current = language
        func add(_ title: String, _ choice: SpokenLanguage) {
            let item = menu.addItem(withTitle: title, action: #selector(chooseLanguage), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.state = choice == current ? .on : .off
        }
        add(String(localized: "Detect Automatically"), .automatic)
        menu.addItem(.separator())
        let interface = Locale(identifier: Bundle.main.preferredLocalizations[0])
        SpokenLanguage.allCases.filter { $0 != .automatic }
            .map { (name: interface.localizedString(forLanguageCode: $0.rawValue) ?? $0.rawValue, choice: $0) }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
            .forEach { add($0.name, $0.choice) }
        return menu
    }

    @objc private func chooseLanguage(_ item: NSMenuItem) {
        guard let code = item.representedObject as? String, let choice = SpokenLanguage(rawValue: code) else { return }
        language = choice
        refresh()
    }

    @objc private func openPermissions() {
        if let settings = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        {
            NSWorkspace.shared.open(settings)
        }
    }

    @objc private func openPending() {
        NSWorkspace.shared.open(queue.pendingFolder)
    }

    @objc private func retry() {
        result = nil
        queue.retry(in: folder)
        refresh()
    }

    @objc private func revealSaved() {
        if case .saved(let file) = result {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
    }

    @objc private func openFolder() {
        if !NSWorkspace.shared.open(folder) {
            result = .failed(String(localized: "Could not open the memo folder. Choose another folder."))
            refresh()
        }
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose a folder for your memos.")
        NSApp.activate()
        if panel.runModal() == .OK, let chosen = panel.url {
            folder = chosen
            refresh()
        }
    }

    @objc private func toggleSubtitles() {
        subtitles.toggle()
        refresh()
    }

    @objc private func openAgentSettings() {
        if settingsWindow?.isVisible != true {
            let view = AgentSettingsView(preferences: preferences, subtitles: subtitles) { [weak self] selection in
                guard let self else { return }
                if let selection {
                    if let old = preferences.active, old.provider != selection.active?.provider {
                        queue.cancelPendingSends()
                        delivery.cancelPendingSends()
                    }
                    preferences = selection
                    selection.save()
                }
                settingsWindow?.close()
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable]
            window.title = String(localized: "Send to AI")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        settingsWindow = nil
        refresh()
    }

    @objc private func revealReply() {
        if let file = delivery.lastReply { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }

    @objc private func retryDelivery() { delivery.retry(using: preferences.active) }

    @objc private func dismissFailure() {
        if delivery.hasUnsavedReply {
            let alert = NSAlert()
            alert.messageText = String(localized: "Discard the unsaved AI reply?")
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.addButton(withTitle: String(localized: "Discard Reply"))
            NSApp.activate()
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        delivery.dismissFailure()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            result = .failed(String(localized: "Could not change the login item."))
        }
        refresh()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
