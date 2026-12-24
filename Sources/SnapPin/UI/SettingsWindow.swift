import Foundation
import AppKit
import SwiftUI
import ServiceManagement
import SnapPinCore
#if canImport(Translation)
import Translation
#endif

/// 偏好设置窗口控制器
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: NSWindow?

    private init() {}

    func show(initialTab: SettingsTab = .shortcuts) {
        PermissionService.shared.refresh()

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsRootView(initialTab: initialTab).tint(SnapPinTheme.accent))
        let win = EscapeWindow(contentViewController: hosting)
        win.title = L10n.t("PeekatShot Settings", zh: "PeekatShot 偏好设置")
        win.styleMask = [.titled, .closable, .miniaturizable]
        win.setContentSize(NSSize(width: 780, height: 560))
        win.isReleasedWhenClosed = false
        SnapPinTheme.configureWindow(win)
        win.center()
        window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}

enum SettingsTab: Hashable {
    case general
    case shortcuts
    case capture
    case providers
    case translation
    case aiChat
    case pin
    case permissions
}

private struct SettingsRootView: View {
    @State private var selectedTab: SettingsTab
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var hotKeyManager = HotKeyManager.shared
    @ObservedObject private var permissionService = PermissionService.shared

    init(initialTab: SettingsTab) {
        self._selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            GeneralSettingsTab(settings: settings)
                .tabItem { Label(L10n.t("General", zh: "常规"), systemImage: "gearshape") }
                .tag(SettingsTab.general)

            ShortcutsSettingsTab(settings: settings, hotKeyManager: hotKeyManager)
                .tabItem { Label(L10n.t("Shortcuts", zh: "快捷键"), systemImage: "keyboard") }
                .tag(SettingsTab.shortcuts)

            CaptureSettingsTab(settings: settings)
                .tabItem { Label(L10n.t("Capture", zh: "截屏与取色"), systemImage: "camera.viewfinder") }
                .tag(SettingsTab.capture)

            AIProvidersSettingsTab(
                settings: settings,
                onJumpToTranslation: { selectedTab = .translation },
                onJumpToAIChat: { selectedTab = .aiChat }
            )
                .tabItem { Label(L10n.t("AI Models", zh: "AI 模型库"), systemImage: "cpu") }
                .tag(SettingsTab.providers)

            TranslationSettingsTab(settings: settings, onJumpToProviders: { selectedTab = .providers })
                .tabItem { Label(L10n.t("Translate", zh: "翻译"), systemImage: "globe") }
                .tag(SettingsTab.translation)

            AIChatSettingsTab(settings: settings, onJumpToProviders: { selectedTab = .providers })
                .tabItem { Label(L10n.t("AI Chat", zh: "AI 对话"), systemImage: "sparkles") }
                .tag(SettingsTab.aiChat)

            PinSettingsTab(settings: settings)
                .tabItem { Label(L10n.t("Pin", zh: "贴图"), systemImage: "pin") }
                .tag(SettingsTab.pin)

            PermissionsSettingsTab(permissionService: permissionService)
                .tabItem { Label(L10n.t("Permissions", zh: "权限状态"), systemImage: "lock.shield") }
                .tag(SettingsTab.permissions)
        }
        .id(settings.appLanguage.rawValue)
        .padding(14)
        .frame(width: 760, height: 545)
    }
}

// MARK: - Tab 1: General

private struct GeneralSettingsTab: View {
    @ObservedObject var settings: AppSettings
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var loginStatusMessage: String?
    @State private var keepEditableProjects: Bool = EditableCapture.enabled

    var body: some View {
        Form {
            Section(L10n.t("Appearance & Updates", zh: "外观与更新")) {
                Picker(L10n.t("Interface Language", zh: "界面语言"), selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                Picker(L10n.t("Menu Bar Icon", zh: "菜单栏图标"), selection: $settings.menuBarIcon) {
                    ForEach(MenuBarIcon.allCases, id: \.self) { icon in
                        Image(nsImage: icon.image())
                            .accessibilityLabel(icon.title)
                            .help(icon.title)
                            .tag(icon)
                    }
                }
                .pickerStyle(.segmented)
                .help(settings.menuBarIcon.title)
                HStack {
                    let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.4"
                    Text(L10n.t("Software Updates (v\(ver))", zh: "版本更新（v\(ver)）"))
                    Spacer()
                    Button(L10n.t("Check for Updates…", zh: "检查更新…")) {
                        UpdateCheckerService.shared.checkForUpdates(interactive: true)
                    }
                }
            }

            Section(L10n.t("Startup & Feedback", zh: "启动与反馈")) {
                Toggle(L10n.t("Launch PeekatShot at macOS login", zh: "登录 macOS 时自动启动 PeekatShot"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        updateLaunchAtLogin(enabled)
                    }
                if let msg = loginStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle(L10n.t("Play subtle sound on copy, pin, or save", zh: "截屏复制、贴图或保存时播放提示音"), isOn: $settings.playFeedbackSound)
                VStack(alignment: .leading, spacing: 2) {
                    Toggle(L10n.t("Show Quick Access floating preview after capture", zh: "截屏后显示快捷预览悬浮卡片"), isOn: $settings.showQuickAccessOverlay)
                    Text(L10n.t("Drag directly into Slack, WeChat, Feishu, or browsers within 5s. Multiple captures stack automatically.", zh: "5 秒内可直接拖进微信、飞书、浏览器或点击置顶；连续截图自动依次堆叠。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if settings.showQuickAccessOverlay {
                    Picker(L10n.t("Floating Preview Position", zh: "悬浮卡片位置"), selection: $settings.quickAccessCorner) {
                        ForEach(QuickAccessCorner.allCases) { corner in
                            Text(corner.displayName).tag(corner)
                        }
                    }
                }
            }

            Section(L10n.t("Save & Export", zh: "保存与导出")) {
                HStack {
                    Text(L10n.t("Default Save Folder", zh: "默认保存目录"))
                    Spacer()
                    Text((settings.defaultSaveDirectory as NSString).abbreviatingWithTildeInPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 250, alignment: .trailing)
                    Button(L10n.t("Choose…", zh: "选择…")) {
                        pickSaveDirectory()
                    }
                }

                Picker(L10n.t("Default Image Format", zh: "默认图片格式"), selection: $settings.defaultSaveFormat) {
                    ForEach(ImageSaveFormat.allCases, id: \.self) { fmt in
                        Text(fmt.displayName).tag(fmt)
                    }
                }

                if settings.defaultSaveFormat == .jpeg {
                    HStack {
                        Text(L10n.t("JPEG Quality", zh: "JPEG 压缩质量"))
                        Slider(value: $settings.jpegQuality, in: 0.5...1.0, step: 0.05)
                        Text("\(Int((settings.jpegQuality * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 38, alignment: .trailing)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Toggle(L10n.t("Keep editable capture projects", zh: "保留可编辑工程"), isOn: $keepEditableProjects)
                        .onChange(of: keepEditableProjects) { _, enabled in
                            EditableCapture.enabled = enabled
                        }
                    Text(L10n.t("Stores original base image alongside annotations for re-editing later.", zh: "同时保留底图与标注层，便于后续二次修改。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(L10n.t("Capture History", zh: "截图历史")) {
                Picker(L10n.t("Maximum Local History Items", zh: "本地历史最大保留条数"), selection: $settings.maxHistoryCount) {
                    Text(L10n.t("20 items", zh: "20 条")).tag(20)
                    Text(L10n.t("50 items", zh: "50 条")).tag(50)
                    Text(L10n.t("100 items", zh: "100 条")).tag(100)
                    Text(L10n.t("200 items", zh: "200 条")).tag(200)
                }
                .onChange(of: settings.maxHistoryCount) { _, _ in
                    HistoryManager.shared.pruneIfNeeded()
                }
                Toggle(isOn: $settings.autoIndexHistoryOCR) {
                    Text(L10n.t("Auto-index new captures for search", zh: "自动为新截图建立本地搜索索引"))
                    Text(L10n.t("Text recognition runs offline on this Mac. Private captures are never indexed.",
                                zh: "仅在本机离线识别文字，无痕截图不会建立索引。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            keepEditableProjects = EditableCapture.enabled
        }
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
                loginStatusMessage = L10n.t("Registered as a macOS login item.", zh: "已注册为开机登录项。")
            } else {
                try SMAppService.mainApp.unregister()
                loginStatusMessage = L10n.t("Removed from macOS login items.", zh: "已取消开机自启。")
            }
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            loginStatusMessage = L10n.t(
                "Move PeekatShot.app into Applications to enable launch at login (\(error.localizedDescription)).",
                zh: "开机自启需将 PeekatShot.app 放入「应用程序」文件夹后生效（\(error.localizedDescription)）。"
            )
        }
    }

    private func pickSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: settings.defaultSaveDirectory)
        if panel.runModal() == .OK, let url = panel.url {
            settings.defaultSaveDirectory = url.path
        }
    }
}

// MARK: - Tab 2: Shortcuts

private struct ShortcutsSettingsTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var hotKeyManager: HotKeyManager

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("Global Shortcuts", zh: "自定义全局快捷键"))
                        .font(.headline)
                    Text(L10n.t("Start Capture defaults to \(KeyCombo.defaultCapture.displayString) on a fresh install. Click a field to record a shortcut. Press Esc to cancel or Delete to clear it.",
                                zh: "首次安装默认用 \(KeyCombo.defaultCapture.displayString) 开始截屏。点击按键框录制，按 Esc 取消，按退格键清空。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.t("Clear All", zh: "全部清空")) {
                    for action in HotKeyAction.allCases {
                        settings.setHotKey(nil, for: action)
                    }
                }
                .disabled(settings.hotKeys.isEmpty)
            }

            List {
                ForEach(HotKeyAction.allCases) { action in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(action.title)
                                    .font(.system(size: 13.5, weight: .medium))
                                Text(action.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            ShortcutRecorderView(action: action, settings: settings)
                        }

                        if let err = hotKeyManager.registrationErrors[action] {
                            Label(err, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.inset)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Text(L10n.t("During capture, use 1–8 for tools, C to copy a color, Shift to change its format, Tab to target a window or control, T to pin, O for OCR, ⌘Z to undo, or Return to finish.", zh: "提示：截屏界面内部固定支持 1-8 切换工具、C 取色、Shift 切色值格式、Tab 切窗口/控件、T 贴图、O 识字、⌘Z 撤销、Enter 完成。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Tab 3: Capture & OCR

private struct CaptureSettingsTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section(L10n.t("Selection and Snapping", zh: "智能吸附与取景")) {
                Toggle(L10n.t("Snap to window edges", zh: "启用窗口边界自动吸附"), isOn: $settings.enableWindowSnapping)
                Toggle(L10n.t("Snap to controls when hovering (requires Accessibility)", zh: "悬停时自动吸附控件（需要辅助功能权限）"), isOn: $settings.enableElementSnapping)
                Text(L10n.t("Hover to select larger regions. Press Tab for finer targets, ⇧Tab for larger ones, or ⌘A for the screen.", zh: "悬停优先吸附较大区域。Tab 细选，⇧Tab 切到更大区域，⌘A 选择整屏。"))
                    .foregroundStyle(.secondary)
                Toggle(L10n.t("Include the pointer in captures", zh: "截屏画面包含鼠标指针"), isOn: $settings.includeCursorInCapture)
            }

            Section(L10n.t("Pixel Magnifier and Color Picker", zh: "像素放大镜与取色器")) {
                Picker(L10n.t("Default color format", zh: "默认显示与复制的颜色格式"), selection: $settings.defaultColorFormat) {
                    ForEach(ColorFormat.allCases, id: \.self) { fmt in
                        Text(fmt.displayName).tag(fmt)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section(L10n.t("Offline OCR (Apple Vision)", zh: "本地离线 OCR（Vision 引擎）")) {
                Toggle(L10n.t("Automatically copy recognized text", zh: "OCR 识别完成后自动复制全部文本到剪贴板"), isOn: $settings.autoCopyOCRResult)
            }

            Section(L10n.t("Automatic Privacy Redaction", zh: "一键隐私自动打码规则")) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("\(settings.enabledSensitiveCategories.count) detection categories enabled", zh: "已启用 \(settings.enabledSensitiveCategories.count) 类敏感信息检测"))
                            .font(.system(size: 13, weight: .medium))
                        Text(L10n.t("Detect endpoint URLs, API keys, websites, passwords, phone numbers, names, addresses, IDs, and custom terms.", zh: "支持 AI Base URL、API Key、网址、密码、手机、姓名、地址、证件及自定义词"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.t("Configure Redaction…", zh: "配置打码规则...")) {
                        PrivacyRedactionConfigWindowController.shared.present(isFirstTime: false)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tab 4: Pin

private struct PinSettingsTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section(L10n.t("Pinned Window Behavior", zh: "贴图浮窗行为")) {
                Toggle(L10n.t("Show a shadow on new pins", zh: "新贴图默认显示窗口阴影"), isOn: $settings.pinDefaultShadow)

                Picker(L10n.t("Double-click a pinned window to", zh: "双击贴图窗口时"), selection: $settings.pinDoubleClickAction) {
                    ForEach(PinDoubleClickAction.allCases, id: \.self) { action in
                        Text(action.displayName).tag(action)
                    }
                }
            }

            Section(L10n.t("Pinned Window Shortcuts", zh: "贴图常用操作速查")) {
                LabeledContent(L10n.t("Scroll wheel", zh: "鼠标滚轮"), value: L10n.t("Zoom (10%–800%)", zh: "自由缩放贴图（10% ~ 800%）"))
                LabeledContent(L10n.t("⌥ or ⌃ + Scroll, or +/-", zh: "⌥ / ⌃ + 滚轮，或 +/-"), value: L10n.t("Change opacity (15%–100%)", zh: "实时调节贴图透明度（15% ~ 100%）"))
                LabeledContent("R / H / V / 1", value: L10n.t("Rotate 90° / Flip horizontally / Flip vertically / Reset zoom", zh: "旋转 90° / 水平翻转 / 垂直翻转 / 恢复 100%"))
                LabeledContent("O / ⌘C / ⌘S / Esc", value: L10n.t("OCR / Copy / Save / Close Pin", zh: "离线 OCR / 复制 / 保存 / 关闭贴图"))
                LabeledContent(L10n.t("Pin from Clipboard", zh: "剪贴板贴图"), value: L10n.t("Pin an image, a #HEX color swatch, or a text note", zh: "自动识别图片、#HEX 色值（生成色卡）或纯文本（生成便签）"))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tab 5: Permissions

private struct PermissionsSettingsTab: View {
    @ObservedObject var permissionService: PermissionService

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("macOS Privacy Permissions", zh: "系统隐私权限检查"))
                .font(.headline)

            // 拖拽直授卡片（类似流星 / Snipaste 便捷拖拽授权）
            HStack(spacing: 14) {
                DraggableAppBundleIconView()
                    .frame(width: 52, height: 52)
                    .padding(6)
                    .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(SnapPinTheme.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                    .help(L10n.t("Drag the PeekatShot icon into the list in System Settings", zh: "按住并拖动 PeekatShot 图标到右侧系统设置列表中"))

                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.t("Drag this app icon into the list in System Settings", zh: "按住左侧图标，直接拖入系统设置列表即可秒速授权"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(L10n.t("Open the relevant settings below, drag in the icon, and turn on permission.", zh: "无需手动翻找「应用程序」目录：先点下方「去授权 / 打开设置」，再将图标拖进列表并勾选开关。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(12)
            .background(SnapPinTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(SnapPinTheme.accent.opacity(0.22), lineWidth: 1))

            PermissionCardRow(
                title: L10n.t("Screen Recording (Required)", zh: "屏幕录制（必需）"),
                description: L10n.t("Capture screen pixels, sample colors, and detect window boundaries.", zh: "用于 ScreenCaptureKit 高清抓取屏幕像素、取色与识别窗口矩形。"),
                granted: permissionService.hasScreenRecordingPermission,
                onRequest: {
                    permissionService.requestScreenRecordingPermission()
                    permissionService.openScreenRecordingSettings()
                },
                onOpenSettings: {
                    permissionService.openScreenRecordingSettings()
                }
            )

            PermissionCardRow(
                title: L10n.t("Accessibility (Optional for Element Snapping)", zh: "辅助功能（可选，用于控件级吸附）"),
                description: L10n.t("Detect buttons, sidebars, and other elements when hovering during capture.", zh: "开启后截屏悬停时可自动识别窗口内的单个按钮、侧边栏、卡片等子元素。"),
                granted: permissionService.hasAccessibilityPermission,
                onRequest: {
                    permissionService.requestAccessibilityPermission()
                },
                onOpenSettings: {
                    permissionService.openAccessibilitySettings()
                }
            )

            HStack {
                Button(L10n.t("Open the Setup Guide", zh: "重新打开新手引导向导")) {
                    OnboardingWindowController.shared.show()
                }
                Spacer()
                Button {
                    permissionService.refresh()
                } label: {
                    Label(L10n.t("Refresh Permissions", zh: "刷新权限状态"), systemImage: "arrow.clockwise")
                }
            }

            Spacer()
        }
        .onAppear {
            permissionService.refresh()
        }
    }
}

private struct PermissionCardRow: View {
    let title: String
    let description: String
    let granted: Bool
    let onRequest: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(granted ? .green : .orange)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(granted ? L10n.t("Granted", zh: "已授权") : L10n.t("Not Granted", zh: "未授权"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((granted ? Color.green : Color.orange).opacity(0.16), in: Capsule())
                        .foregroundStyle(granted ? .green : .orange)
                }
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !granted {
                Button(L10n.t("Grant Permission", zh: "去授权")) {
                    onRequest()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button(L10n.t("Open Settings", zh: "打开设置")) {
                    onOpenSettings()
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
