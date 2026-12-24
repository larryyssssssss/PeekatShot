import Foundation
import Carbon
import AppKit
import Combine
import SnapPinCore

/// 基于 Carbon RegisterEventHotKey 的全局快捷键注册管理器
/// 与 AppSettings.shared.hotKeys 自动同步，并报告注册失败。
@MainActor
final class HotKeyManager: ObservableObject {
    static let shared = HotKeyManager()

    @Published private(set) var registrationErrors: [HotKeyAction: String] = [:]

    var onActionTriggered: ((HotKeyAction) -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [HotKeyAction: EventHotKeyRef] = [:]
    private var cancellables: Set<AnyCancellable> = []

    /// Carbon 签名：'SNPN'
    private let signature: OSType = 0x534E504E

    private init() {
        installCarbonHandler()
        AppSettings.shared.$hotKeys
            .sink { [weak self] mapping in
                self?.syncHotKeys(mapping)
            }
            .store(in: &cancellables)
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        registrationErrors.removeAll()
    }

    func syncHotKeys(_ mapping: [HotKeyAction: KeyCombo]) {
        unregisterAll()
        for (action, combo) in mapping {
            guard combo.isValidGlobalShortcut else { continue }
            var hotKeyRef: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: signature, id: action.numericID)
            // Prevent two Carbon handlers from firing for the default capture key.
            let options = action == .capture && combo == .defaultCapture ? OptionBits(kEventHotKeyExclusive) : 0
            let status = RegisterEventHotKey(
                combo.keyCode,
                combo.carbonModifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                options,
                &hotKeyRef
            )
            if status == noErr, let ref = hotKeyRef {
                hotKeyRefs[action] = ref
            } else {
                registrationErrors[action] = L10n.t("Shortcut \(combo.displayString) may already be in use (error \(status))", zh: "快捷键 \(combo.displayString) 可能已被其他应用占用（错误码 \(status)）")
            }
        }
    }

    private func installCarbonHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard err == noErr else { return err }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            if let action = HotKeyAction.allCases.first(where: { $0.numericID == hotKeyID.id }) {
                DispatchQueue.main.async {
                    manager.onActionTriggered?(action)
                }
                return noErr
            }
            return OSStatus(eventNotHandledErr)
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
    }

    /// 将 AppKit 的 NSEvent.ModifierFlags 转换为 Carbon 修饰键位掩码
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= KeyCombo.cmdMask }
        if flags.contains(.shift)   { result |= KeyCombo.shiftMask }
        if flags.contains(.option)  { result |= KeyCombo.optionMask }
        if flags.contains(.control) { result |= KeyCombo.controlMask }
        return result
    }
}
