import Foundation
import AppKit
import Combine
import SnapPinCore

/// SnapPin 应用委托：负责菜单栏常驻、全局快捷键路由与窗口协调
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 纯菜单栏常驻形态，不在 Dock 显示图标
        NSApp.setActivationPolicy(.accessory)

        setupMainMenu()
        setupStatusItem()
        setupHotKeyCallbacks()

        // 首次启动时弹出新手引导向导（含拖拽授权、快捷键录制、翻译与 AI 配置说明）
        OnboardingWindowController.shared.showIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        HistoryManager.shared.flush()
        HotKeyManager.shared.unregisterAll()
    }

    // MARK: - Main Menu (确保全应用 TextField / SecureField / TextEditor 正常响应 ⌘V/⌘C/⌘X/⌘A/⌘Z)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let prefsItem = NSMenuItem(title: L10n.t("Settings...", zh: "偏好设置..."), action: #selector(actionShowSettings), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.t("Quit PeekatShot", zh: "退出 PeekatShot"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Status Bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let icon = makePeekatStatusBarIcon()
            icon.isTemplate = true
            button.image = icon
            button.toolTip = L10n.t("PeekatShot — Capture, Pin, Translate & Ask AI", zh: "PeekatShot — 截屏、贴图、翻译与 AI 助手")
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// 绘制 PeekatShot 专属菜单栏单色模板图标（极简圆角取景框 + 贴底探头猫鼬剪影，去除微小噪点，与系统菜单栏图标保持同等视觉分量）
    private func makePeekatStatusBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            // 1. 统一外框：圆角取景框（视觉高度 15pt，与系统控制中心 / OpenAI 等菜单栏图标对齐）
            let frameRect = CGRect(x: 1.75, y: 1.75, width: 14.5, height: 14.5)
            let framePath = CGPath(roundedRect: frameRect, cornerWidth: 4.0, cornerHeight: 4.0, transform: nil)
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(1.65)
            ctx.addPath(framePath)
            ctx.strokePath()

            // 2. 在圆角框内部裁剪，让探头剪影与底边浑然一体（无悬空脖子）
            ctx.saveGState()
            ctx.addPath(framePath)
            ctx.clip()

            ctx.setFillColor(NSColor.black.cgColor)
            ctx.saveGState()
            ctx.translateBy(x: 9.0, y: 5.2)
            ctx.rotate(by: -0.07)

            // 左右圆润小耳（紧贴头侧）
            ctx.fillEllipse(in: CGRect(x: -5.2, y: 2.3, width: 2.6, height: 3.0))
            ctx.fillEllipse(in: CGRect(x: 2.6, y: 2.3, width: 2.6, height: 3.0))

            // 头身一体剪影（直接延伸到底边外，被 framePath 干净裁齐）
            let headPath = CGMutablePath()
            headPath.move(to: CGPoint(x: -4.4, y: -5.0))
            headPath.addCurve(
                to: CGPoint(x: 0.0, y: 6.1),
                control1: CGPoint(x: -4.8, y: 2.4),
                control2: CGPoint(x: -3.2, y: 6.1)
            )
            headPath.addCurve(
                to: CGPoint(x: 4.4, y: -5.0),
                control1: CGPoint(x: 3.2, y: 6.1),
                control2: CGPoint(x: 4.8, y: 2.4)
            )
            headPath.closeSubpath()
            ctx.addPath(headPath)
            ctx.fillPath()

            // 两枚干净利落的纯镂空大圆眼（18pt 下最清晰耐看，不糊成一团）
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: CGRect(x: -2.75, y: 1.55, width: 2.0, height: 2.2))
            ctx.fillEllipse(in: CGRect(x: 0.75, y: 1.55, width: 2.0, height: 2.2))

            ctx.restoreGState()
            ctx.restoreGState()

            return true
        }
        img.isTemplate = true
        return img
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let hotKeys = AppSettings.shared.hotKeys

        menu.addItem(makeMenuItem(
            title: L10n.t("Capture Screen", zh: "开始截屏"),
            shortcutHint: hotKeys[.capture]?.displayString,
            symbol: "viewfinder",
            action: #selector(actionStartCapture)
        ))

        let privacy = makeMenuItem(title: L10n.t("Private mode · no history", zh: "无痕模式 · 不留历史"), shortcutHint: nil, symbol: "eye.slash", action: #selector(togglePrivacy))
        privacy.state = CapturePrivacy.enabled ? .on : .off
        privacy.toolTip = "本次运行有效。剪贴板、主动保存和云端请求仍由你控制。"
        menu.addItem(privacy)
        let projects = makeMenuItem(title: L10n.t("Keep editable projects", zh: "保留可编辑工程（包含底图）"), shortcutHint: nil, symbol: "square.stack.3d.up", action: #selector(toggleProjects))
        projects.state = EditableCapture.enabled ? .on : .off
        projects.toolTip = "工程随历史清理。打码和更早的标注会固化，其他遮盖可移除，请用马赛克保护隐私。"
        menu.addItem(projects)
        menu.addItem(makeMenuItem(title: L10n.t("Edit image…", zh: "打开图片编辑…"), shortcutHint: nil, symbol: "photo", action: #selector(editImage)))
        menu.addItem(makeMenuItem(title: L10n.t("Edit clipboard image", zh: "编辑剪贴板图片"), shortcutHint: nil, symbol: "doc.on.clipboard", action: #selector(editClipboard)))
        menu.addItem(makeMenuItem(title: L10n.t("Recent captures", zh: "最近截图"), shortcutHint: hotKeys[.recentHistory]?.displayString, symbol: "clock", action: #selector(recent)))
        menu.addItem(makeMenuItem(title: L10n.t("Combine images…", zh: "连续截图与拼图…"), shortcutHint: nil, symbol: "rectangle.split.2x1", action: #selector(collage)))
        let delayMenu = NSMenu()
        delayMenu.addItem(makeMenuItem(title: L10n.t("Capture in 3s", zh: "3 秒后截屏"), shortcutHint: nil, symbol: "timer", action: #selector(actionDelayCapture3)))
        delayMenu.addItem(makeMenuItem(title: L10n.t("Capture in 5s", zh: "5 秒后截屏"), shortcutHint: nil, symbol: "timer", action: #selector(actionDelayCapture5)))
        let delayItem = NSMenuItem(title: L10n.t("Delayed Capture (Menus/Popups)", zh: "延时截屏（截右键菜单/弹窗）"), action: nil, keyEquivalent: "")
        if let img = NSImage(systemSymbolName: "timer", accessibilityDescription: "Delayed Capture") {
            img.isTemplate = true
            delayItem.image = img
        }
        delayItem.submenu = delayMenu
        menu.addItem(delayItem)

        menu.addItem(makeMenuItem(
            title: L10n.t("Pin Clipboard", zh: "剪贴板贴图"),
            shortcutHint: hotKeys[.pinClipboard]?.displayString,
            symbol: "pin.fill",
            action: #selector(actionPinClipboard)
        ))

        menu.addItem(.separator())

        let pinCount = PinManager.shared.activePinCount
        let toggleTitle = PinManager.shared.allPinsHidden
            ? L10n.t("Show All Pins (\(pinCount))", zh: "恢复显示全部贴图（\(pinCount)）")
            : L10n.t("Hide All Pins (\(pinCount))", zh: "隐藏全部贴图（\(pinCount)）")
        let toggleItem = makeMenuItem(
            title: toggleTitle,
            shortcutHint: hotKeys[.toggleAllPins]?.displayString,
            symbol: PinManager.shared.allPinsHidden ? "eye" : "eye.slash",
            action: #selector(actionToggleAllPins)
        )
        toggleItem.isEnabled = pinCount > 0
        menu.addItem(toggleItem)

        if PinManager.shared.hasClickThroughPins {
            menu.addItem(makeMenuItem(
                title: L10n.t("Disable Click-Through on All Pins", zh: "解除全部贴图鼠标穿透"),
                shortcutHint: nil,
                symbol: "cursorarrow.rays",
                action: #selector(actionDisableClickThrough)
            ))
        }

        let closeAllItem = makeMenuItem(
            title: L10n.t("Close All Pins", zh: "关闭全部贴图"),
            shortcutHint: nil,
            symbol: "xmark.circle",
            action: #selector(actionCloseAllPins)
        )
        closeAllItem.isEnabled = pinCount > 0
        menu.addItem(closeAllItem)

        menu.addItem(.separator())

        let aiCount = AIChatSessionStore.shared.sessions.count
        menu.addItem(makeMenuItem(
            title: L10n.t("AI Vision Sessions (\(aiCount))...", zh: "AI 识图会话清单（\(aiCount)）..."),
            shortcutHint: nil,
            symbol: "sparkles",
            action: #selector(actionShowAIChatHistory)
        ))

        let historyCount = HistoryManager.shared.items.count
        menu.addItem(makeMenuItem(
            title: L10n.t("Capture History (\(historyCount))...", zh: "截图历史回溯（\(historyCount)）..."),
            shortcutHint: nil,
            symbol: "clock.arrow.circlepath",
            action: #selector(actionShowHistory)
        ))
        menu.addItem(makeMenuItem(
            title: L10n.t("Open Screenshots Folder", zh: "打开自动截图文件夹 (Pictures/Screenshots)"),
            shortcutHint: nil,
            symbol: "folder",
            action: #selector(actionOpenScreenshotsFolder)
        ))

        let desktopHidden = DesktopIconsService.shared.areIconsHidden
        menu.addItem(makeMenuItem(
            title: desktopHidden ? L10n.t("Show Desktop Icons", zh: "恢复显示桌面图标") : L10n.t("Hide Desktop Icons", zh: "一键隐藏桌面图标"),
            shortcutHint: nil,
            symbol: desktopHidden ? "eye" : "eye.slash",
            action: #selector(actionToggleDesktopIcons)
        ))

        menu.addItem(makeMenuItem(
            title: L10n.t("Settings & Shortcuts...", zh: "偏好设置与快捷键..."),
            shortcutHint: "⌘,",
            symbol: "gearshape",
            action: #selector(actionShowSettings)
        ))
        menu.addItem(makeMenuItem(
            title: L10n.t("Onboarding & Setup Guide...", zh: "新手引导与权限/AI 配置说明..."),
            shortcutHint: nil,
            symbol: "questionmark.circle",
            action: #selector(actionShowOnboarding)
        ))
        menu.addItem(makeMenuItem(
            title: L10n.t("Check for Updates...", zh: "检查更新..."),
            shortcutHint: nil,
            symbol: "arrow.down.circle",
            action: #selector(actionCheckForUpdates)
        ))

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.t("Quit PeekatShot", zh: "退出 PeekatShot"), action: #selector(actionQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func makeMenuItem(title: String, shortcutHint: String?, symbol: String, action: Selector) -> NSMenuItem {
        let displayTitle = shortcutHint.map { "\(title)    \($0)" } ?? title
        let item = NSMenuItem(title: displayTitle, action: action, keyEquivalent: "")
        item.target = self
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            img.isTemplate = true
            item.image = img
        }
        return item
    }

    // MARK: - HotKey Routing

    private func setupHotKeyCallbacks() {
        HotKeyManager.shared.onActionTriggered = { [weak self] action in
            guard let self else { return }
            switch action {
            case .capture:       self.actionStartCapture()
            case .pinClipboard:  self.actionPinClipboard()
            case .recentHistory: RecentHistoryController.shared.toggle()
            case .toggleAllPins: self.actionToggleAllPins()
            }
        }
    }

    // MARK: - Menu Actions

    @objc private func togglePrivacy() {
        CapturePrivacy.enabled.toggle()
        AIChatWindowController.shared.dismiss()
        statusItem.button?.image = NSImage(systemSymbolName: CapturePrivacy.enabled ? "eye.slash.fill" : "camera.viewfinder", accessibilityDescription: "PeekatShot")
        ToastHUD.shared.show(CapturePrivacy.enabled ? "无痕已开启 · 不保存历史，剪贴板与云请求仍有效" : "无痕已关闭")
    }
    @objc private func toggleProjects() { EditableCapture.enabled.toggle() }
    @objc private func recent() { RecentHistoryController.shared.toggle() }
    @objc private func collage() { CollageController.shared.show() }
    @objc private func editImage() { ProjectEditor.choose() }
    @objc private func editClipboard() { ProjectEditor.clipboard() }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.isFileURL { ProjectEditor.open(url: url) }
    }

    @objc private func actionStartCapture() {
        CaptureCoordinator.shared.startCapture()
    }

    @objc private func actionDelayCapture3() {
        DelayedCaptureHUD.shared.startCountdown(seconds: 3) {
            CaptureCoordinator.shared.startCapture()
        }
    }

    @objc private func actionDelayCapture5() {
        DelayedCaptureHUD.shared.startCountdown(seconds: 5) {
            CaptureCoordinator.shared.startCapture()
        }
    }

    @objc private func actionPinClipboard() {
        PinManager.shared.pinFromClipboard()
    }

    @objc private func actionToggleAllPins() {
        PinManager.shared.toggleAllPinsVisibility()
    }

    @objc private func actionDisableClickThrough() {
        PinManager.shared.disableAllClickThrough()
    }

    @objc private func actionCloseAllPins() {
        PinManager.shared.closeAllPins()
    }

    @objc private func actionShowAIChatHistory() {
        AIChatWindowController.shared.showHistoryList()
    }

    @objc private func actionShowHistory() {
        HistoryWindowController.shared.show()
    }

    @objc private func actionOpenScreenshotsFolder() {
        NSWorkspace.shared.open(HistoryManager.shared.baseDirectory)
    }

    @objc private func actionToggleDesktopIcons() {
        DesktopIconsService.shared.toggle()
    }

    @objc private func actionShowOnboarding() {
        OnboardingWindowController.shared.show()
    }

    @objc private func actionCheckForUpdates() {
        UpdateCheckerService.shared.checkForUpdates(interactive: true)
    }

    @objc private func actionShowSettings() {
        SettingsWindowController.shared.show(initialTab: .shortcuts)
    }

    @objc private func actionQuit() {
        NSApp.terminate(nil)
    }
}
