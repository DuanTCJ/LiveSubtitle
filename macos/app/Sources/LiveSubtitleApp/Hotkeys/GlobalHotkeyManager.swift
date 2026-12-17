import Foundation
import Carbon

/// Native Carbon global hotkey manager (requires NO Accessibility permission on macOS).
final class GlobalHotkeyManager {
    enum Action: UInt32, CaseIterable {
        case startStop = 1
        case toggleMode = 2
        case toggleTranslate = 3
        case togglePassthru = 4
        case hideOverlay = 5
        case openManager = 6
    }

    var onAction: ((Action) -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [Action: EventHotKeyRef] = [:]
    private let signature: OSType = 0x4C535542 // 'LSUB'

    init() {
        installHandler()
    }

    deinit {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    @discardableResult
    func register(hotkeys: [Action: String]) -> [String] {
        unregisterAll()
        var conflicts: [String] = []

        for (action, combo) in hotkeys {
            guard let (keyCode, modifiers) = parseCombo(combo) else {
                conflicts.append("\(combo) (格式无效)")
                continue
            }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: signature, id: action.rawValue)
            let status = RegisterEventHotKey(
                keyCode,
                modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[action] = ref
            } else {
                conflicts.append("\(combo) (冲突/不可用)")
            }
        }
        return conflicts
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }

    private func installHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }
            let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if status == noErr, hotKeyID.signature == manager.signature,
               let action = Action(rawValue: hotKeyID.id) {
                DispatchQueue.main.async {
                    manager.onAction?(action)
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func parseCombo(_ combo: String) -> (UInt32, UInt32)? {
        let parts = combo
            .lowercased()
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let keyToken = parts.last else { return nil }

        var mods: UInt32 = 0
        for mod in parts.dropLast() {
            switch mod {
            case "cmd", "command", "super":
                mods |= UInt32(cmdKey)
            case "opt", "option", "alt":
                mods |= UInt32(optionKey)
            case "shift":
                mods |= UInt32(shiftKey)
            case "ctrl", "control":
                mods |= UInt32(controlKey)
            default:
                break
            }
        }

        guard let keyCode = keyCodeMap[keyToken] else { return nil }
        return (keyCode, mods)
    }

    private let keyCodeMap: [String: UInt32] = [
        "a": UInt32(kVK_ANSI_A), "b": UInt32(kVK_ANSI_B), "c": UInt32(kVK_ANSI_C),
        "d": UInt32(kVK_ANSI_D), "e": UInt32(kVK_ANSI_E), "f": UInt32(kVK_ANSI_F),
        "g": UInt32(kVK_ANSI_G), "h": UInt32(kVK_ANSI_H), "i": UInt32(kVK_ANSI_I),
        "j": UInt32(kVK_ANSI_J), "k": UInt32(kVK_ANSI_K), "l": UInt32(kVK_ANSI_L),
        "m": UInt32(kVK_ANSI_M), "n": UInt32(kVK_ANSI_N), "o": UInt32(kVK_ANSI_O),
        "p": UInt32(kVK_ANSI_P), "q": UInt32(kVK_ANSI_Q), "r": UInt32(kVK_ANSI_R),
        "s": UInt32(kVK_ANSI_S), "t": UInt32(kVK_ANSI_T), "u": UInt32(kVK_ANSI_U),
        "v": UInt32(kVK_ANSI_V), "w": UInt32(kVK_ANSI_W), "x": UInt32(kVK_ANSI_X),
        "y": UInt32(kVK_ANSI_Y), "z": UInt32(kVK_ANSI_Z),
        "0": UInt32(kVK_ANSI_0), "1": UInt32(kVK_ANSI_1), "2": UInt32(kVK_ANSI_2),
        "3": UInt32(kVK_ANSI_3), "4": UInt32(kVK_ANSI_4), "5": UInt32(kVK_ANSI_5),
        "6": UInt32(kVK_ANSI_6), "7": UInt32(kVK_ANSI_7), "8": UInt32(kVK_ANSI_8),
        "9": UInt32(kVK_ANSI_9),
        "space": UInt32(kVK_Space),
        "up": UInt32(kVK_UpArrow),
        "down": UInt32(kVK_DownArrow),
        "left": UInt32(kVK_LeftArrow),
        "right": UInt32(kVK_RightArrow),
    ]
}
