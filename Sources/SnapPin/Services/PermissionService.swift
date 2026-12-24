import SnapPinCore
import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

/// 管理 macOS 屏幕录制权限与辅助功能（控件级吸附）权限
@MainActor
final class PermissionService: ObservableObject {
    static let shared = PermissionService()

    @Published private(set) var hasScreenRecordingPermission: Bool = false
    @Published private(set) var hasAccessibilityPermission: Bool = false

    private init() {
        refresh()
    }

    func refresh() {
        hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
        hasAccessibilityPermission = AXIsProcessTrusted()
    }

    @discardableResult
    func requestScreenRecordingPermission() -> Bool {
        let granted = CGRequestScreenCaptureAccess()
        refresh()
        return granted
    }

    func requestAccessibilityPermission() {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.refresh()
        }
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 截屏前确保已拥有屏幕录制权限；若无权限则弹出友好引导
    func ensureScreenRecordingPermissionForCapture() -> Bool {
        refresh()
        if hasScreenRecordingPermission {
            return true
        }
        _ = CGRequestScreenCaptureAccess()
        refresh()
        if hasScreenRecordingPermission {
            return true
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.t("Screen Recording Permission Required", zh: "需要「屏幕录制」权限")
        alert.informativeText = L10n.t("PeekatShot needs Screen Recording access to capture pixels and detect window boundaries.\n\nEnable PeekatShot in System Settings → Privacy & Security → Screen Recording, then reopen the app.", zh: "PeekatShot 需要系统「屏幕录制」权限来抓取屏幕画面与窗口边界。\n\n请在「系统设置 → 隐私与安全性 → 屏幕录制」中勾选 PeekatShot（如刚开启，请重新启动应用生效）。")
        alert.addButton(withTitle: L10n.t("Open System Settings", zh: "打开系统设置"))
        alert.addButton(withTitle: L10n.t("Cancel", zh: "取消")).keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            openScreenRecordingSettings()
        }
        return false
    }
}
