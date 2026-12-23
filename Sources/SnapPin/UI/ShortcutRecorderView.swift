import Foundation
import AppKit
import SwiftUI
import SnapPinCore

/// 原生 macOS 交互式快捷键录制控件：
/// - 点击进入录制态（期间自动暂停已有 Carbon 全局热键触发）
/// - 支持 F1~F19 单键，或 ⌘/⌥/⌃/⇧ 组合键
/// - Esc 取消录制，退格键清除绑定
struct ShortcutRecorderView: View {
    let action: HotKeyAction
    @ObservedObject var settings: AppSettings

    @State private var isRecording = false
    @State private var eventMonitor: Any?
    @State private var hintMessage: String?

    private var currentCombo: KeyCombo? {
        settings.hotKeys[action]
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 6) {
                Button {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isRecording {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 7, height: 7)
                            Text(L10n.t("Press a shortcut…", zh: "请按下快捷键..."))
                                .font(.system(size: 12.5, weight: .medium))
                        } else if let combo = currentCombo {
                            Text(combo.displayString)
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        } else {
                            Text(L10n.t("Unassigned · Click to record", zh: "未设置（点击录制）"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(minWidth: 144, minHeight: 26)
                    .padding(.horizontal, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(isRecording ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(isRecording ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: isRecording ? 1.5 : 1)
                    )
                }
                .buttonStyle(.plain)

                if currentCombo != nil && !isRecording {
                    Button {
                        settings.setHotKey(nil, for: action)
                        hintMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("Clear this shortcut", zh: "清除该快捷键"))
                }
            }

            if let hint = hintMessage {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        hintMessage = nil
        isRecording = true

        // 录制期间暂时反注册全局热键，防止按到已占用热键直接触发功能
        HotKeyManager.shared.unregisterAll()

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window = NSApp.keyWindow] event in
            guard let window, event.window === window else { return event }
            let keyCode = UInt32(event.keyCode)
            let mods = HotKeyManager.carbonModifiers(from: event.modifierFlags)

            // Esc 退出录制
            if event.isPlainEscape {
                if !event.isARepeat { stopRecording() }
                return nil
            }

            // Delete / Backspace 清空快捷键
            if (keyCode == 51 || keyCode == 117) && mods == 0 {
                settings.setHotKey(nil, for: action)
                stopRecording()
                return nil
            }

            let combo = KeyCombo(keyCode: keyCode, carbonModifiers: mods)
            guard combo.isValidGlobalShortcut else {
                hintMessage = L10n.t("Use ⌘, ⌥, ⌃, or ⇧ with a key, or press F1–F19.", zh: "普通按键请搭配 ⌘ / ⌥ / ⌃ / ⇧，或单按 F1-F19")
                return nil
            }

            settings.setHotKey(combo, for: action)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if isRecording {
            isRecording = false
            HotKeyManager.shared.syncHotKeys(settings.hotKeys)
        }
    }
}
