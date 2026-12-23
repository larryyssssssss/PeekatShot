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

    private lazy var peekatStatusIcon: NSImage = makePeekatStatusBarIcon()

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = peekatStatusIcon
            button.toolTip = L10n.t("PeekatShot — Capture, Pin, Translate & Ask AI", zh: "PeekatShot — 截屏、贴图、翻译与 AI 助手")
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// 绘制 PeekatShot 专属无边框菜单栏单色模板图标（对称直立探头猫鼬剪影 + 贴顶小耳 + 桌面沿平切，填充率 ~30%，与系统图标视觉分量齐平）
    private func makePeekatStatusBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setStrokeColor(NSColor.black.cgColor)

            // 1. 对称「桌面沿」短横线（y = 2.4，留白上下对称）
            let ledgeY: CGFloat = 2.4
            ctx.setLineWidth(1.4)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: 1.8, y: ledgeY))
            ctx.addLine(to: CGPoint(x: 16.2, y: ledgeY))
            ctx.strokePath()

            // 2. 在桌面沿之上平切，确保底部绝不戳穿底线且左右完全对称
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: ledgeY + 0.35, width: 18, height: 18 - ledgeY))

            // 贴顶两侧小耳（高于眼线，典型猫鼬轮廓而非低垂猴耳）
            ctx.fillEllipse(in: CGRect(x: 3.3, y: 11.1, width: 2.3, height: 2.6))
            ctx.fillEllipse(in: CGRect(x: 12.4, y: 11.1, width: 2.3, height: 2.6))

            // 窄颈 + 柔和鹅蛋头剪影（总宽 ~10.6pt，轻盈不发黑）
            let silhouette = CGMutablePath()
            silhouette.move(to: CGPoint(x: 5.5, y: ledgeY))
            silhouette.addCurve(
                to: CGPoint(x: 4.1, y: 10.6),
                control1: CGPoint(x: 5.3, y: 5.6),
                control2: CGPoint(x: 3.9, y: 8.0)
            )
            silhouette.addCurve(
                to: CGPoint(x: 9.0, y: 15.6),
                control1: CGPoint(x: 4.3, y: 13.7),
                control2: CGPoint(x: 6.3, y: 15.6)
            )
            silhouette.addCurve(
                to: CGPoint(x: 13.9, y: 10.6),
                control1: CGPoint(x: 11.7, y: 15.6),
                control2: CGPoint(x: 13.7, y: 13.7)
            )
            silhouette.addCurve(
                to: CGPoint(x: 12.5, y: ledgeY),
                control1: CGPoint(x: 14.1, y: 8.0),
                control2: CGPoint(x: 12.7, y: 5.6)
            )
            silhouette.closeSubpath()
            ctx.addPath(silhouette)
            ctx.fillPath()

            // 两枚干净克制的纯镂空圆眼（1.9pt，间距自然，去掉易糊嘴洞）
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: CGRect(x: 6.0, y: 9.7, width: 1.95, height: 2.05))
            ctx.fillEllipse(in: CGRect(x: 10.05, y: 9.7, width: 1.95, height: 2.05))

            ctx.restoreGState()
            return true
        }
        img.isTemplate = true
        return img
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        statusItem.button?.toolTip = L10n.t("PeekatShot — Capture, Pin, Translate & Ask AI", zh: "PeekatShot — 截屏、贴图、翻译与 AI 助手")

        let hotKeys = AppSettings.shared.hotKeys

        // 若开启无痕模式，在顶部醒目提示，点击可直接退出无痕
        if CapturePrivacy.enabled {
            let banner = makeMenuItem(
                title: L10n.t("Private Mode On · Click to Exit", zh: "无痕模式已开启 · 点击退出"),
                shortcutHint: nil,
                symbol: "eye.slash.fill",
                action: #selector(togglePrivacy)
            )
            banner.state = .on
            menu.addItem(banner)
            menu.addItem(.separator())
        }

        // 1. 核心高频动作
        menu.addItem(makeMenuItem(
            title: L10n.t("Capture Screen", zh: "开始截屏"),
            shortcutHint: hotKeys[.capture]?.displayString,
            symbol: "viewfinder",
            action: #selector(actionStartCapture)
        ))

        menu.addItem(makeMenuItem(
            title: L10n.t("Pin Clipboard", zh: "剪贴板贴图"),
            shortcutHint: hotKeys[.pinClipboard]?.displayString,
            symbol: "pin.fill",
            action: #selector(actionPinClipboard)
        ))

        // 2. 动态贴图控制区（仅桌面有贴图时才显示）
        let pinCount = PinManager.shared.activePinCount
        if pinCount > 0 {
            menu.addItem(.separator())

            let toggleTitle = PinManager.shared.allPinsHidden
                ? L10n.t("Show All Pins (\(pinCount))", zh: "恢复显示全部贴图（\(pinCount)）")
                : L10n.t("Hide All Pins (\(pinCount))", zh: "隐藏全部贴图（\(pinCount)）")
            menu.addItem(makeMenuItem(
                title: toggleTitle,
                shortcutHint: hotKeys[.toggleAllPins]?.displayString,
                symbol: PinManager.shared.allPinsHidden ? "eye" : "eye.slash",
                action: #selector(actionToggleAllPins)
            ))

            if PinManager.shared.hasClickThroughPins {
                menu.addItem(makeMenuItem(
                    title: L10n.t("Disable Click-Through", zh: "解除全部贴图鼠标穿透"),
                    shortcutHint: nil,
                    symbol: "cursorarrow.rays",
                    action: #selector(actionDisableClickThrough)
                ))
            }

            menu.addItem(makeMenuItem(
                title: L10n.t("Close All Pins", zh: "关闭全部贴图"),
                shortcutHint: nil,
                symbol: "xmark.circle",
                action: #selector(actionCloseAllPins)
            ))
        }

        menu.addItem(.separator())

        // 3. 高频记录与文件夹
        let historyCount = HistoryManager.shared.items.count
        let recentTitle = historyCount > 0
            ? L10n.t("Recent Captures (\(historyCount))…", zh: "最近截图（\(historyCount)）…")
            : L10n.t("Recent Captures…", zh: "最近截图…")
        menu.addItem(makeMenuItem(
            title: recentTitle,
            shortcutHint: hotKeys[.recentHistory]?.displayString,
            symbol: "clock.arrow.circlepath",
            action: #selector(recent)
        ))

        menu.addItem(makeMenuItem(
            title: L10n.t("Open Screenshots Folder", zh: "打开截图文件夹"),
            shortcutHint: nil,
            symbol: "folder",
            action: #selector(actionOpenScreenshotsFolder)
        ))

        let aiCount = AIChatSessionStore.shared.sessions.count
        if aiCount > 0 {
            menu.addItem(makeMenuItem(
                title: L10n.t("AI Vision Sessions (\(aiCount))…", zh: "AI 识图会话（\(aiCount)）…"),
                shortcutHint: nil,
                symbol: "sparkles",
                action: #selector(actionShowAIChatHistory)
            ))
        }

        // 低频实用工具收纳进「更多工具」二级菜单
        let toolsMenu = NSMenu()
        let delayMenu = NSMenu()
        delayMenu.addItem(makeMenuItem(title: L10n.t("Capture in 3s", zh: "3 秒后截屏"), shortcutHint: nil, symbol: "timer", action: #selector(actionDelayCapture3)))
        delayMenu.addItem(makeMenuItem(title: L10n.t("Capture in 5s", zh: "5 秒后截屏"), shortcutHint: nil, symbol: "timer", action: #selector(actionDelayCapture5)))
        let delayItem = NSMenuItem(title: L10n.t("Delayed Capture", zh: "延时截屏"), action: nil, keyEquivalent: "")
        if let img = NSImage(systemSymbolName: "timer", accessibilityDescription: "Delayed Capture") {
            img.isTemplate = true
            delayItem.image = img
        }
        delayItem.submenu = delayMenu
        toolsMenu.addItem(delayItem)

        toolsMenu.addItem(makeMenuItem(title: L10n.t("Edit Image…", zh: "打开图片编辑…"), shortcutHint: nil, symbol: "photo", action: #selector(editImage)))
        toolsMenu.addItem(makeMenuItem(title: L10n.t("Edit Clipboard Image", zh: "编辑剪贴板图片"), shortcutHint: nil, symbol: "doc.on.clipboard", action: #selector(editClipboard)))
        toolsMenu.addItem(makeMenuItem(title: L10n.t("Combine Images & Collage…", zh: "连续截图与拼图…"), shortcutHint: nil, symbol: "rectangle.split.2x1", action: #selector(collage)))
        if aiCount == 0 {
            toolsMenu.addItem(makeMenuItem(title: L10n.t("AI Vision Sessions…", zh: "AI 识图会话…"), shortcutHint: nil, symbol: "sparkles", action: #selector(actionShowAIChatHistory)))
        }
        toolsMenu.addItem(.separator())

        let desktopHidden = DesktopIconsService.shared.areIconsHidden
        toolsMenu.addItem(makeMenuItem(
            title: desktopHidden ? L10n.t("Show Desktop Icons", zh: "恢复显示桌面图标") : L10n.t("Hide Desktop Icons", zh: "一键隐藏桌面图标"),
            shortcutHint: nil,
            symbol: desktopHidden ? "eye" : "eye.slash",
            action: #selector(actionToggleDesktopIcons)
        ))
        let privacy = makeMenuItem(title: L10n.t("Private Mode (No History)", zh: "无痕模式 · 不留历史"), shortcutHint: nil, symbol: "eye.slash", action: #selector(togglePrivacy))
        privacy.state = CapturePrivacy.enabled ? .on : .off
        toolsMenu.addItem(privacy)

        toolsMenu.addItem(.separator())
        toolsMenu.addItem(makeMenuItem(title: L10n.t("Onboarding Guide…", zh: "新手引导…"), shortcutHint: nil, symbol: "questionmark.circle", action: #selector(actionShowOnboarding)))
        toolsMenu.addItem(makeMenuItem(title: L10n.t("Check for Updates…", zh: "检查更新…"), shortcutHint: nil, symbol: "arrow.down.circle", action: #selector(actionCheckForUpdates)))

        let toolsItem = NSMenuItem(title: L10n.t("More Tools", zh: "更多工具"), action: nil, keyEquivalent: "")
        if let img = NSImage(systemSymbolName: "wrench.and.screwdriver", accessibilityDescription: "More Tools") {
            img.isTemplate = true
            toolsItem.image = img
        }
        toolsItem.submenu = toolsMenu
        menu.addItem(toolsItem)

        menu.addItem(.separator())

        // 4. 设置与退出（使用原生 keyEquivalent 右对齐）
        let settingsItem = NSMenuItem(title: L10n.t("Settings…", zh: "偏好设置…"), action: #selector(actionShowSettings), keyEquivalent: ",")
        settingsItem.target = self
        if let img = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings") {
            img.isTemplate = true
            settingsItem.image = img
        }
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: L10n.t("Quit PeekatShot", zh: "退出 PeekatShot"), action: #selector(actionQuit), keyEquivalent: "q")
        quitItem.target = self
        if let img = NSImage(systemSymbolName: "power", accessibilityDescription: "Quit") {
            img.isTemplate = true
            quitItem.image = img
        }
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
        if CapturePrivacy.enabled {
            let privacyImg = NSImage(systemSymbolName: "eye.slash.fill", accessibilityDescription: "PeekatShot Private Mode")
            privacyImg?.isTemplate = true
            statusItem.button?.image = privacyImg
        } else {
            statusItem.button?.image = peekatStatusIcon
        }
        ToastHUD.shared.show(
            CapturePrivacy.enabled
                ? L10n.t("Private Mode On · Captures won't be saved to history", zh: "无痕已开启 · 不保存历史，剪贴板与云请求仍有效")
                : L10n.t("Private Mode Off", zh: "无痕已关闭")
        )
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
