import AVFoundation
import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, AVAudioRecorderDelegate {
    private enum Capture {
        case idle
        case interrupted
        case requestingPermission
        case recording(AVAudioRecorder)
    }

    let menu = NSMenu()
    private lazy var statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let queue: TranscriptionQueue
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

    init(queue: TranscriptionQueue) {
        self.queue = queue
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        shortcut = RecordShortcut { [weak self] in self?.toggleRecording() }
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        queue.onChange = { [weak self] in
            guard let self else { return }
            if quitting && queue.remaining == 0 {
                NSApp.reply(toApplicationShouldTerminate: true)
            } else {
                refresh()
            }
        }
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
        guard queue.remaining > 0 else { return .terminateNow }
        quitting = true
        refresh()
        return .terminateLater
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
            audio = try queue.begin(in: folder, subtitles: subtitles)
        } catch {
            result = .failed("녹음 파일을 만들 수 없습니다. 저장 공간을 확인하세요.")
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
                queue.enqueue(audio)
            }
            result = .failed("녹음을 시작할 수 없습니다. 마이크 연결을 확인하세요.")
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
        queue.enqueue(recorder.url)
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
            label = "녹음 중" + elapsed
        case .requestingPermission:
            symbol = "mic.badge.plus"
            label = "마이크 접근 허용 대기 중"
        case .interrupted:
            symbol = "exclamationmark.triangle"
            label = "녹음이 중단되었습니다. 마이크 연결을 확인하세요."
        case .idle:
            let permission = AVCaptureDevice.authorizationStatus(for: .audio)
            if queue.remaining > 0 {
                symbol = "hourglass"
                label = "한국어로 변환 중"
            } else if permission == .denied || permission == .restricted {
                symbol = "mic.slash"
                label = "마이크 접근 권한 필요"
            } else if case .failed(let problem) = result {
                symbol = "exclamationmark.triangle"
                label = problem
            } else if case .saved = result, confirmation != nil {
                symbol = "checkmark.circle"
                label = "메모 저장 완료"
            } else if case .noSpeech = result {
                symbol = "waveform.slash"
                label = "음성을 인식하지 못해 녹음을 보관했습니다."
            } else if queue.hasFailures || shortcut == nil {
                symbol = "exclamationmark.triangle"
                label = queue.hasFailures ? "저장하지 못한 녹음 있음" : "단축키 등록 실패"
            } else {
                symbol = "waveform"
                label = "말메모"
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
            add("변환을 마치면 종료합니다.")
            return
        }

        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        let record: NSMenuItem
        switch capture {
        case .idle, .interrupted:
            record = add("녹음 시작", #selector(toggleRecording))
            if permission == .notDetermined {
                add("마이크 접근 허용…", #selector(authorize))
            } else if permission != .authorized {
                record.isEnabled = false
                add("마이크 권한 설정 열기…", #selector(openPermissions))
            }
        case .recording:
            record = add("녹음 중지 및 저장", #selector(toggleRecording))
        case .requestingPermission:
            record = add("마이크 접근 허용 대기 중")
        }
        if shortcut == nil {
            add("단축키 ⌃⌥R을 등록할 수 없습니다.")
        } else {
            record.badge = NSMenuItemBadge(string: "⌃⌥R")
        }

        if case .interrupted = capture {
            add("녹음이 중단되었습니다. 마이크 연결을 확인하세요.")
        }
        if queue.remaining > 0 { add("한국어로 변환 중 (\(queue.remaining)건)") }
        switch result {
        case .saved(let file):
            if FileManager.default.fileExists(atPath: file.path) {
                add("최근 메모 보기", #selector(revealSaved)).toolTip = file.path
            }
        case .failed(let message): add(message)
        case .noSpeech: add("음성을 인식하지 못했습니다.")
        case nil: break
        }
        if queue.hasFailures || queue.hasUnrecognizedAudio {
            menu.addItem(.separator())
            add("보관한 녹음 폴더 열기", #selector(openPending))
            if queue.hasFailures {
                add("저장에 실패한 녹음 모두 현재 폴더에 저장", #selector(retry))
            }
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: (folder.path as NSString).abbreviatingWithTildeInPath))
        add("저장 폴더 열기", #selector(openFolder))
        let change = add("저장 폴더 변경…", #selector(chooseFolder))
        let srt = add("SRT 자막도 저장", #selector(toggleSubtitles))
        srt.state = subtitles ? .on : .off
        if case .recording = capture {
            change.isEnabled = false
            srt.isEnabled = false
        }

        menu.addItem(.separator())
        let login = SMAppService.mainApp.status
        let title = login == .requiresApproval ? "로그인 항목 설정 열기…" : "로그인 시 자동 실행"
        add(title, #selector(toggleLogin)).state = login == .enabled ? .on : .off
        add("말메모 종료", #selector(quit))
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
            result = .failed("저장 폴더를 열 수 없습니다. 다른 폴더를 선택하세요.")
            refresh()
        }
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "선택"
        panel.message = "한국어 메모를 저장할 폴더를 선택하세요."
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

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            result = .failed("로그인 항목을 변경할 수 없습니다.")
        }
        refresh()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
