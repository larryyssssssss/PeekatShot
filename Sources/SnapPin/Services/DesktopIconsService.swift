import SnapPinCore
import Foundation
import AppKit

/// 一键隐藏 / 恢复 macOS 桌面图标服务（CleanShot X 招牌能力）
/// 通过标准 Finder 偏好设置 `com.apple.finder CreateDesktop` 实现，无侵入、可随时一键恢复
@MainActor
final class DesktopIconsService: ObservableObject {
    static let shared = DesktopIconsService()

    @Published private(set) var areIconsHidden: Bool = false

    private init() {
        refreshState()
    }

    func refreshState() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        task.arguments = ["read", "com.apple.finder", "CreateDesktop"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            areIconsHidden = (output == "0" || output == "false")
        } catch {
            areIconsHidden = false
        }
    }

    func toggle() {
        setIconsHidden(!areIconsHidden)
    }

    func setIconsHidden(_ hidden: Bool) {
        let boolArg = hidden ? "false" : "true"
        runCommand("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", boolArg])
        runCommand("/usr/bin/killall", ["Finder"])
        areIconsHidden = hidden
        ToastHUD.shared.show(
            hidden ? L10n.t("Desktop icons hidden. Restore them from the menu bar.", zh: "已隐藏桌面图标（可随时在菜单栏恢复）") : L10n.t("Desktop icons restored", zh: "已恢复显示桌面图标"),
            symbol: hidden ? "eye.slash.fill" : "eye.fill",
            accent: hidden ? .systemBlue : .systemGreen
        )
    }

    private func runCommand(_ path: String, _ args: [String]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        task.standardOutput = Pipe()
        task.standardError = Pipe()
        try? task.run()
        task.waitUntilExit()
    }
}
