import Foundation
import AppKit
import Combine
import SnapPinCore

/// SnapPin 应用委托：负责菜单栏常驻、全局快捷键路由与窗口协调
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var statusItem: NSStatusItem!
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 纯菜单栏常驻形态，不在 Dock 显示图标
        NSApp.setActivationPolicy(.accessory)

        setupMainMenu()
        setupStatusItem()
        setupHotKeyCallbacks()

        AppSettings.shared.$appLanguage
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.setupMainMenu() }
            .store(in: &cancellables)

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
        let fileMenu = NSMenu(title: L10n.t("File", zh: "文件"))
        fileMenu.addItem(withTitle: L10n.t("Close Window", zh: "关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.t("Edit", zh: "编辑"))
        editMenu.addItem(withTitle: L10n.t("Undo", zh: "撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: L10n.t("Redo", zh: "重做"), action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.t("Cut", zh: "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.t("Copy", zh: "复制"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.t("Paste", zh: "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.t("Select All", zh: "全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Status Bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.toolTip = L10n.t("PeekatShot — Capture, Pin, Translate & Ask AI", zh: "PeekatShot — 截屏、贴图、翻译与 AI 助手")
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        AppSettings.shared.$menuBarIcon
            .removeDuplicates()
            .sink { [weak self] icon in self?.updateStatusIcon(icon) }
            .store(in: &cancellables)
    }

    private func updateStatusIcon(_ icon: MenuBarIcon) {
        statusItem.button?.image = icon.image(privateMode: CapturePrivacy.enabled)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        statusItem.button?.toolTip = L10n.t("PeekatShot — Capture, Pin, Translate & Ask AI", zh: "PeekatShot — 截屏、贴图、翻译与 AI 助手")

        let hotKeys = AppSettings.shared.hotKeys.filter { HotKeyManager.shared.registrationErrors[$0.key] == nil }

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

        let restore = makeMenuItem(
            title: L10n.t("Restore Closed Pin", zh: "恢复刚关闭的贴图"),
            shortcutHint: nil, symbol: "arrow.uturn.backward",
            action: #selector(actionRestoreClosedPin)
        )
        restore.isEnabled = PinManager.shared.canRestoreClosedPin
        menu.addItem(restore)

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
            title: L10n.t("Screenshot History…", zh: "截图历史管理…"),
            shortcutHint: nil,
            symbol: "photo.stack",
            action: #selector(actionShowHistory)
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
            case .ocrCapture:    CaptureCoordinator.shared.startCapture(mode: .directOCR)
            case .manageHistory: self.actionShowHistory()
            case .restoreClosedPin:
                if !PinManager.shared.restoreLastClosedPin() {
                    ToastHUD.shared.show(L10n.t("No recently closed pin to restore", zh: "暂无可恢复的已关闭贴图"))
                }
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
        updateStatusIcon(AppSettings.shared.menuBarIcon)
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

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(actionRestoreClosedPin) || PinManager.shared.canRestoreClosedPin
    }

    @objc private func actionRestoreClosedPin() {
        PinManager.shared.restoreLastClosedPin()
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
