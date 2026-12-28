import Carbon.HIToolbox

@MainActor
final class RecordShortcut {
    private static let key = EventHotKeyID(signature: 0x564D_454D, id: 1)
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var held = false
    private let toggle: () -> Void

    init?(toggle: @escaping () -> Void) {
        self.toggle = toggle
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let target = GetApplicationEventTarget()
        let result = InstallEventHandler(
            target,
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                return MainActor.assumeIsolated {
                    var key = EventHotKeyID()
                    guard
                        GetEventParameter(
                            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                            nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                        key.signature == RecordShortcut.key.signature, key.id == RecordShortcut.key.id
                    else { return OSStatus(eventNotHandledErr) }
                    let shortcut = Unmanaged<RecordShortcut>.fromOpaque(context).takeUnretainedValue()
                    let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                    let shouldToggle = pressed && !shortcut.held
                    shortcut.held = pressed
                    if shouldToggle { shortcut.toggle() }
                    return noErr
                }
            },
            events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return nil }
        guard
            RegisterEventHotKey(
                UInt32(kVK_ANSI_R), UInt32(controlKey | optionKey), RecordShortcut.key, target,
                OptionBits(kEventHotKeyExclusive), &registration) == noErr
        else { return nil }
    }

    isolated deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }
}
