// Global shortcuts through Carbon's hot keys: no accessibility permission needed.
import Carbon.HIToolbox

@MainActor
final class Hotkeys {
    static let shared = Hotkeys()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: OSType(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let key = id.id
            DispatchQueue.main.async { MainActor.assumeIsolated { Hotkeys.shared.fire(key) } }
            return noErr
        }, 1, &kind, nil, nil)
        for (id, key) in [(1, kVK_ANSI_O), (2, kVK_ANSI_R), (3, kVK_ANSI_P)] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | cmdKey),
                                EventHotKeyID(signature: 0x4E564D54, id: UInt32(id)), GetApplicationEventTarget(), 0, &ref)
        }
    }

    private func fire(_ id: UInt32) {
        switch id {
        case 1: Monitor.shared.overlay.toggle()
        case 2: Monitor.shared.toggleLog()
        default: Profiles.shared.next()
        }
    }
}
