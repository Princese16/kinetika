import KinetikaCore
import AppKit
import Carbon.HIToolbox

enum Hotkey: String, CaseIterable {
    case optionShiftSpace, ctrlShiftSpace, optionSpace, cmdShiftSpace, ctrlSpace

    var label: String {
        switch self {
        case .optionShiftSpace: L("⌥⇧ Space")
        case .ctrlShiftSpace: L("⌃⇧ Space")
        case .optionSpace: L("⌥ Space")
        case .cmdShiftSpace: L("⌘⇧ Space")
        case .ctrlSpace: L("⌃ Space")
        }
    }
    var modifiers: Int {
        switch self {
        case .optionShiftSpace: optionKey | shiftKey
        case .ctrlShiftSpace: controlKey | shiftKey
        case .optionSpace: optionKey
        case .cmdShiftSpace: cmdKey | shiftKey
        case .ctrlSpace: controlKey
        }
    }
    var warning: String? {
        switch self {
        case .ctrlSpace: L("The Mac uses this key to switch the keyboard language. If it doesn't work, turn that off: System Settings → Keyboard → Keyboard Shortcuts → Input Sources.")
        case .optionSpace: L("The ChatGPT or Claude app may use this key too.")
        default: nil
        }
    }
}

@MainActor final class HotkeyCenter {
    static let shared = HotkeyCenter()
    var action: () -> Void = {}
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func register(_ h: Hotkey) -> Bool {
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                Task { @MainActor in HotkeyCenter.shared.action() }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        let id = EventHotKeyID(signature: OSType(0x4B4E544B), id: 1)
        return RegisterEventHotKey(UInt32(kVK_Space), UInt32(h.modifiers), id, GetApplicationEventTarget(), 0, &ref) == noErr
    }
}
