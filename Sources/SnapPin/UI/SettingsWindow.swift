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
        let win = NSWindow(contentViewController: hosting)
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

    var body: some View {
        Form {
            Section(L10n.t("Language & Updates", zh: "语言与更新")) {
                Picker(L10n.t("Interface Language", zh: "界面语言"), selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                HStack {
                    Text(L10n.t("Software Updates", zh: "版本更新"))
                    Spacer()
                    Button(L10n.t("Check for Updates...", zh: "检查更新...")) {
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
                Toggle(L10n.t("Play subtle sound on copy, pin, or save", zh: "截屏复制/贴图/保存时播放轻柔提示音"), isOn: $settings.playFeedbackSound)
                Toggle(L10n.t("Show Quick Access floating preview card after capture", zh: "截屏复制后在左下角显示快捷拖拽卡片（可直接拖进微信/飞书/网页）"), isOn: $settings.showQuickAccessOverlay)
            }

            Section("保存与导出") {
                HStack {
                    Text("默认保存目录")
                    Spacer()
                    Text(settings.defaultSaveDirectory)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 250, alignment: .trailing)
                    Button("选择...") {
                        pickSaveDirectory()
                    }
                }

                Picker("默认图片格式", selection: $settings.defaultSaveFormat) {
                    ForEach(ImageSaveFormat.allCases, id: \.self) { fmt in
                        Text(fmt.displayName).tag(fmt)
                    }
                }

                if settings.defaultSaveFormat == .jpeg {
                    HStack {
                        Text("JPEG 压缩质量")
                        Slider(value: $settings.jpegQuality, in: 0.5...1.0, step: 0.05)
                        Text("\(Int((settings.jpegQuality * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 38, alignment: .trailing)
                    }
                }
            }

            Section("截图历史") {
                Picker("本地历史最大保留条数", selection: $settings.maxHistoryCount) {
                    Text("20 条").tag(20)
                    Text("50 条").tag(50)
                    Text("100 条").tag(100)
                    Text("200 条").tag(200)
                }
                .onChange(of: settings.maxHistoryCount) { _, _ in
                    HistoryManager.shared.pruneIfNeeded()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
                loginStatusMessage = "已注册为开机登录项。"
            } else {
                try SMAppService.mainApp.unregister()
                loginStatusMessage = "已取消开机自启。"
            }
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            loginStatusMessage = "开机自启需将 SnapPin.app 放入「应用程序」文件夹后生效（\(error.localizedDescription)）。"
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
                    Text("自定义全局快捷键")
                        .font(.headline)
                    Text("默认全部留空，避免与你已安装的 Snipaste 冲突。点击右侧按键框即可录制，按 Esc 取消、退格键清空。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("全部清空") {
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

            Text("提示：截屏界面内部固定支持 1-8 切换工具、C 取色、Shift 切色值格式、Tab 切窗口/控件、T 贴图、O 识字、⌘Z 撤销、Enter 完成。")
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
            Section("智能吸附与取景") {
                Toggle("启用窗口边界自动吸附", isOn: $settings.enableWindowSnapping)
                Toggle("启用 UI 控件级精准吸附（需开启「辅助功能」权限，悬停按 Tab 切换）", isOn: $settings.enableElementSnapping)
                Toggle("截屏画面包含鼠标指针", isOn: $settings.includeCursorInCapture)
            }

            Section("像素放大镜与取色器") {
                Picker("默认显示与复制的颜色格式", selection: $settings.defaultColorFormat) {
                    ForEach(ColorFormat.allCases, id: \.self) { fmt in
                        Text(fmt.displayName).tag(fmt)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("本地离线 OCR（Vision 引擎）") {
                Toggle("OCR 识别完成后自动复制全部文本到剪贴板", isOn: $settings.autoCopyOCRResult)
            }

            Section("一键隐私自动打码规则") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已启用 \(settings.enabledSensitiveCategories.count) 类敏感信息检测")
                            .font(.system(size: 13, weight: .medium))
                        Text("支持 AI Base URL、API Key、网址、密码、手机、姓名、地址、证件及自定义词")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("配置打码规则...") {
                        PrivacyRedactionConfigWindowController.shared.present(isFirstTime: false)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tab 4: AI 模型库（统一管理内置与多自定义服务商的 API Key、Base URL 与连通性测试）

private struct AIProvidersSettingsTab: View {
    @ObservedObject var settings: AppSettings
    let onJumpToTranslation: () -> Void
    let onJumpToAIChat: () -> Void

    @State private var selectedProviderID: String = "zhipu"
    @State private var draftBaseURL: String = ""
    @State private var draftAPIKey: String = ""
    @State private var draftModel: String = ""
    @State private var revealAPIKey: Bool = false

    @State private var fetchedModelsByProvider: [String: [TranslationService.ModelCandidate]] = [:]
    @State private var isFetchingModels: Bool = false
    @State private var fetchStatus: String?
    @State private var isModelListExpanded: Bool = false
    @State private var modelSearchText: String = ""

    @State private var testStatus: String?
    @State private var isTesting: Bool = false

    @State private var draftCustomName: String = ""

    private var builtInPresets: [TranslationService.ProviderPreset] {
        TranslationService.ProviderPreset.all.filter { $0.id != "custom" }
    }

    private var customPresets: [TranslationService.ProviderPreset] {
        settings.customProviders.map { entry in
            TranslationService.ProviderPreset(
                id: entry.id,
                name: entry.name,
                baseURL: "",
                apiKeyURL: nil,
                note: "自定义 OpenAI 兼容接口（可用于云端翻译或 AI 对话）",
                supplementalFreeModels: []
            )
        }
    }

    private var allVisiblePresets: [TranslationService.ProviderPreset] {
        builtInPresets + customPresets
    }

    private var isSelectedCustomProvider: Bool {
        settings.customProviders.contains(where: { $0.id == selectedProviderID })
    }

    private var currentPreset: TranslationService.ProviderPreset {
        allVisiblePresets.first(where: { $0.id == selectedProviderID })
            ?? allVisiblePresets[0]
    }

    private var currentFetchedModels: [TranslationService.ModelCandidate] {
        fetchedModelsByProvider[selectedProviderID] ?? []
    }

    private var filteredFetchedModels: [TranslationService.ModelCandidate] {
        let q = modelSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return currentFetchedModels }
        return currentFetchedModels.filter {
            $0.id.lowercased().contains(q) || $0.tier.badge.lowercased().contains(q)
        }
    }

    private var configuredCount: Int {
        settings.providerConfigs.values.filter(\.isConfigured).count
    }

    private var verifiedCount: Int {
        settings.providerConfigs.values.filter { $0.isConfigured && $0.isVerified }.count
    }

    private func translationSlotIndices(for providerID: String) -> [Int] {
        settings.translationSlots.enumerated()
            .filter { $0.element.providerID == providerID }
            .map { $0.offset + 1 }
    }

    private func isUsedByAIChat(_ providerID: String) -> Bool {
        if let pid = settings.aiVisionProviderID, settings.providerConfigs[pid]?.isConfigured == true {
            return pid == providerID
        }
        return false
    }

    private func usageSummary(for providerID: String) -> String? {
        var parts: [String] = []
        let slots = translationSlotIndices(for: providerID)
        if !slots.isEmpty {
            let slotStr = slots.map { "#\($0)" }.joined(separator: "/")
            parts.append("翻译 \(slotStr)")
        }
        if isUsedByAIChat(providerID) {
            parts.append("AI 对话")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 10) {
            // 顶部极简概览条
            HStack(spacing: 10) {
                Image(systemName: "cpu.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(SnapPinTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("AI 模型配置中心")
                        .font(.system(size: 13, weight: .semibold))
                    Text("统一管理各平台 API Key 与接口地址；翻译与 AI 对话各自独立选用具体模型。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                HStack(spacing: 6) {
                    Text("已配置 \(configuredCount)")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(SnapPinTheme.accent.opacity(0.12), in: Capsule())
                        .foregroundStyle(SnapPinTheme.accent)
                    if verifiedCount > 0 {
                        Text("已验证 \(verifiedCount)")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(SnapPinTheme.success.opacity(0.14), in: Capsule())
                            .foregroundStyle(SnapPinTheme.success)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            // 下方主区：左侧分组服务商列表 + 右侧卡片化配置区
            HStack(spacing: 0) {
                // 左侧分组列表
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("内置服务商")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 4)
                                .padding(.bottom, 2)

                            ForEach(builtInPresets) { preset in
                                providerSidebarRow(preset: preset)
                            }

                            if !customPresets.isEmpty {
                                Text("自定义接口")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 10)
                                    .padding(.bottom, 2)

                                ForEach(customPresets) { preset in
                                    providerSidebarRow(preset: preset)
                                }
                            }
                        }
                        .padding(6)
                    }

                    Divider()

                    Button {
                        let created = settings.addCustomProvider()
                        selectProvider(created.id)
                    } label: {
                        Label("新增自定义接口", systemImage: "plus.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(SnapPinTheme.accent)
                    .padding(.horizontal, 8)
                }
                .frame(width: 218)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))

                Divider()

                // 右侧选中平台详情区
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        // 平台标题头 + 状态胶囊 + 快捷操作
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 7) {
                                    Text(currentPreset.name)
                                        .font(.system(size: 15, weight: .semibold))

                                    let savedCfg = settings.providerConfigs[selectedProviderID]
                                    if savedCfg?.isVerified == true {
                                        Label("已验证", systemImage: "checkmark.seal.fill")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(SnapPinTheme.success.opacity(0.14), in: Capsule())
                                            .foregroundStyle(SnapPinTheme.success)
                                    } else if savedCfg?.isConfigured == true {
                                        Text("待验证")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(SnapPinTheme.warning.opacity(0.15), in: Capsule())
                                            .foregroundStyle(SnapPinTheme.warning)
                                    } else {
                                        Text("未配置")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.secondary.opacity(0.12), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(currentPreset.note)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if let keyURLStr = currentPreset.apiKeyURL, let keyURL = URL(string: keyURLStr) {
                                Button {
                                    NSWorkspace.shared.open(keyURL)
                                } label: {
                                    Label("获取 Key", systemImage: "arrow.up.right.square")
                                        .font(.system(size: 11.5))
                                }
                                .controlSize(.small)
                            }

                            if isSelectedCustomProvider {
                                Button(role: .destructive) {
                                    let removingID = selectedProviderID
                                    settings.removeCustomProvider(id: removingID)
                                    selectProvider(allVisiblePresets.first?.id ?? "zhipu")
                                } label: {
                                    Label("删除接口", systemImage: "trash")
                                        .font(.system(size: 11.5))
                                }
                                .controlSize(.small)
                            }
                        }

                        // 卡片 1：连接凭证
                        VStack(alignment: .leading, spacing: 11) {
                            Text("连接凭证")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)

                            if isSelectedCustomProvider {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("显示名称")
                                        .font(.system(size: 12, weight: .medium))
                                    TextField("例如：中转站 / 公司内部接口 / 本地 Ollama", text: $draftCustomName)
                                        .textFieldStyle(.roundedBorder)
                                        .onChange(of: draftCustomName) { _, newName in
                                            let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                                            if !trimmed.isEmpty {
                                                settings.renameCustomProvider(id: selectedProviderID, name: trimmed)
                                            }
                                        }
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("API Key")
                                        .font(.system(size: 12, weight: .medium))
                                    Spacer()
                                    Button {
                                        revealAPIKey.toggle()
                                    } label: {
                                        Label(revealAPIKey ? "隐藏" : "显示", systemImage: revealAPIKey ? "eye.slash" : "eye")
                                            .font(.system(size: 11))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                }
                                HStack(spacing: 6) {
                                    Group {
                                        if revealAPIKey {
                                            TextField("粘贴该平台的 API Key（本地 Ollama 可留空）", text: $draftAPIKey)
                                        } else {
                                            SecureField("粘贴该平台的 API Key（本地 Ollama 可留空）", text: $draftAPIKey)
                                        }
                                    }
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .onChange(of: draftAPIKey) { _, _ in persistDraft(markUnverified: true) }

                                    Button("粘贴") {
                                        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                                           !clip.isEmpty {
                                            draftAPIKey = clip
                                            persistDraft(markUnverified: true)
                                        }
                                    }
                                    .controlSize(.regular)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Base URL")
                                    .font(.system(size: 12, weight: .medium))
                                TextField("https://api.example.com/v1", text: $draftBaseURL)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .onChange(of: draftBaseURL) { _, _ in persistDraft(markUnverified: true) }
                            }
                        }
                        .padding(12)
                        .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(SnapPinTheme.cardBorder, lineWidth: 1))

                        // 卡片 2：默认 / 测试模型与模型列表
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("默认 / 测试模型")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text("用于下方连通性验证与缺省预填；翻译与 AI 对话可各自独立指定不同模型。")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    fetchModels()
                                } label: {
                                    if isFetchingModels {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Label("拉取模型列表", systemImage: "arrow.triangle.2.circlepath")
                                            .font(.system(size: 11.5))
                                    }
                                }
                                .controlSize(.small)
                                .disabled(isFetchingModels || draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            TextField("输入或拉取模型 ID（如 glm-4-flash / gemini-3.1-flash-lite）", text: $draftModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .onChange(of: draftModel) { _, _ in persistDraft(markUnverified: false) }

                            if !currentFetchedModels.isEmpty {
                                VStack(spacing: 6) {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            isModelListExpanded.toggle()
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: isModelListExpanded ? "chevron.down" : "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(.secondary)
                                            Text(isModelListExpanded ? "收起可用模型（共 \(currentFetchedModels.count) 个）" : "展开浏览可用模型（共 \(currentFetchedModels.count) 个）")
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            if !draftModel.isEmpty {
                                                Text(draftModel)
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(SnapPinTheme.accent)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
                                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(SnapPinTheme.cardBorder, lineWidth: 1))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if isModelListExpanded {
                                        VStack(spacing: 5) {
                                            HStack(spacing: 6) {
                                                Image(systemName: "magnifyingglass")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.secondary)
                                                TextField("搜索模型名称（如 flash / pro / mini / free）...", text: $modelSearchText)
                                                    .textFieldStyle(.plain)
                                                    .font(.system(size: 12))
                                                if !modelSearchText.isEmpty {
                                                    Button {
                                                        modelSearchText = ""
                                                    } label: {
                                                        Image(systemName: "xmark.circle.fill")
                                                            .font(.system(size: 11))
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                                            .padding(.horizontal, 6)
                                            .padding(.top, 6)

                                            if filteredFetchedModels.isEmpty {
                                                Text("未找到匹配「\(modelSearchText)」的模型")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .padding(.vertical, 12)
                                            } else {
                                                ScrollView {
                                                    VStack(spacing: 2) {
                                                        ForEach(filteredFetchedModels) { candidate in
                                                            let isPicked = draftModel == candidate.id
                                                            let badgeColor: Color = {
                                                                switch candidate.tier {
                                                                case .freeRecommended: return SnapPinTheme.success
                                                                case .recommended:     return SnapPinTheme.accent
                                                                case .suitable:        return .secondary
                                                                case .slow:            return SnapPinTheme.warning
                                                                }
                                                            }()
                                                            Button {
                                                                draftModel = candidate.id
                                                                persistDraft(markUnverified: false)
                                                                withAnimation(.easeInOut(duration: 0.16)) {
                                                                    isModelListExpanded = false
                                                                }
                                                            } label: {
                                                                HStack(spacing: 6) {
                                                                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                                                        .font(.system(size: 12))
                                                                        .foregroundStyle(isPicked ? SnapPinTheme.accent : Color.secondary.opacity(0.45))
                                                                    Text(candidate.id)
                                                                        .font(.system(size: 12, weight: isPicked ? .semibold : .regular, design: .monospaced))
                                                                        .foregroundStyle(.primary)
                                                                        .lineLimit(1)
                                                                    Spacer(minLength: 4)
                                                                    if candidate.tier == .freeRecommended {
                                                                        Text("免费")
                                                                            .font(.system(size: 10, weight: .semibold))
                                                                            .padding(.horizontal, 6)
                                                                            .padding(.vertical, 1.5)
                                                                            .background(badgeColor.opacity(0.14), in: Capsule())
                                                                            .foregroundStyle(badgeColor)
                                                                    } else if candidate.tier == .recommended {
                                                                        Text("轻量高速")
                                                                            .font(.system(size: 10, weight: .medium))
                                                                            .padding(.horizontal, 6)
                                                                            .padding(.vertical, 1.5)
                                                                            .background(badgeColor.opacity(0.12), in: Capsule())
                                                                            .foregroundStyle(badgeColor)
                                                                    }
                                                                }
                                                                .padding(.horizontal, 8)
                                                                .padding(.vertical, 5)
                                                                .background(
                                                                    RoundedRectangle(cornerRadius: 6)
                                                                        .fill(isPicked ? SnapPinTheme.accent.opacity(0.12) : Color.clear)
                                                                )
                                                                .contentShape(Rectangle())
                                                            }
                                                            .buttonStyle(.plain)
                                                        }
                                                    }
                                                    .padding(.horizontal, 4)
                                                    .padding(.bottom, 5)
                                                }
                                                .frame(maxHeight: 146)
                                            }
                                        }
                                        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(SnapPinTheme.cardBorder, lineWidth: 1))
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                    }
                                }
                            }

                            if let fetchStatus {
                                Text(fetchStatus)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(fetchStatus.hasPrefix("✅") ? SnapPinTheme.success : SnapPinTheme.warning)
                            }
                        }
                        .padding(12)
                        .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(SnapPinTheme.cardBorder, lineWidth: 1))

                        // 底部状态与操作栏
                        HStack(spacing: 8) {
                            if let usage = usageSummary(for: selectedProviderID) {
                                Label("正在用于：\(usage)", systemImage: "link.circle.fill")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else if currentDraftConfig.isConfigured {
                                HStack(spacing: 6) {
                                    Button("去配翻译 →") { onJumpToTranslation() }
                                        .buttonStyle(.link)
                                        .font(.system(size: 11.5))
                                    Text("·").foregroundStyle(.tertiary)
                                    Button("去配 AI 对话 →") { onJumpToAIChat() }
                                        .buttonStyle(.link)
                                        .font(.system(size: 11.5))
                                }
                            } else {
                                Text("填写 API Key 后即可在翻译与 AI 对话中选用")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            if settings.providerConfigs[selectedProviderID] != nil {
                                Button("清空") {
                                    settings.clearConfig(for: selectedProviderID)
                                    loadDraft(for: selectedProviderID)
                                    fetchStatus = nil
                                    testStatus = nil
                                }
                                .controlSize(.regular)
                            }

                            Button {
                                runConnectionTest()
                            } label: {
                                if isTesting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("测试连接", systemImage: "bolt.horizontal.circle.fill")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                            .disabled(isTesting || !currentDraftConfig.isConfigured)
                        }

                        if let testStatus {
                            Text(testStatus)
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill((testStatus.hasPrefix("✅") ? SnapPinTheme.success : SnapPinTheme.warning).opacity(0.12))
                                )
                                .foregroundStyle(testStatus.hasPrefix("✅") ? SnapPinTheme.success : SnapPinTheme.warning)
                        }
                    }
                    .padding(14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
        .onAppear {
            let initial = settings.providerConfigs.keys.first ?? "zhipu"
            selectProvider(initial)
        }
    }

    @ViewBuilder
    private func providerSidebarRow(preset: TranslationService.ProviderPreset) -> some View {
        let cfg = settings.providerConfigs[preset.id]
        let configured = cfg?.isConfigured == true
        let verified = cfg?.isVerified == true
        let usedInTranslation = !translationSlotIndices(for: preset.id).isEmpty
        let usedInChat = isUsedByAIChat(preset.id)
        let isSelected = selectedProviderID == preset.id

        Button {
            selectProvider(preset.id)
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(verified ? SnapPinTheme.success : (configured ? SnapPinTheme.warning : Color.secondary.opacity(0.25)))
                    .frame(width: 7, height: 7)

                Text(preset.name)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                HStack(spacing: 3) {
                    if usedInTranslation {
                        Text("译")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(SnapPinTheme.accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(SnapPinTheme.accent)
                    }
                    if usedInChat {
                        Text("对话")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.purple.opacity(0.16), in: Capsule())
                            .foregroundStyle(.purple)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var currentDraftConfig: TranslationProviderConfig {
        TranslationProviderConfig(
            baseURL: draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
            model: draftModel.trimmingCharacters(in: .whitespacesAndNewlines),
            isVerified: settings.providerConfigs[selectedProviderID]?.isVerified ?? false
        )
    }

    private func selectProvider(_ id: String) {
        selectedProviderID = id
        revealAPIKey = false
        fetchStatus = nil
        testStatus = nil
        isModelListExpanded = false
        modelSearchText = ""
        loadDraft(for: id)
    }

    private func loadDraft(for id: String) {
        let preset = allVisiblePresets.first(where: { $0.id == id })
        let saved = settings.providerConfigs[id]
        draftCustomName = settings.customProviders.first(where: { $0.id == id })?.name ?? ""
        draftBaseURL = saved?.baseURL.isEmpty == false ? saved!.baseURL : (preset?.baseURL ?? "")
        // 严格只读取该平台自己的 API Key 与 Model，其他未配置平台一定保持空白！
        draftAPIKey = saved?.apiKey ?? ""
        draftModel = saved?.model ?? ""
    }

    private func persistDraft(markUnverified: Bool) {
        var cfg = currentDraftConfig
        if markUnverified {
            cfg.isVerified = false
        }
        let defaultURL = currentPreset.baseURL
        let hasUserInput = !cfg.apiKey.isEmpty || !cfg.model.isEmpty || (cfg.baseURL != defaultURL && !cfg.baseURL.isEmpty)
        if hasUserInput {
            settings.updateConfig(cfg, for: selectedProviderID)
        } else {
            settings.clearConfig(for: selectedProviderID)
        }
    }

    private func fetchModels() {
        isFetchingModels = true
        fetchStatus = "正在拉取该平台的可用模型列表..."
        let pid = selectedProviderID
        let url = draftBaseURL
        let key = draftAPIKey

        Task {
            defer { isFetchingModels = false }
            do {
                let models = try await TranslationService.fetchAvailableModels(baseURL: url, apiKey: key)
                fetchedModelsByProvider[pid] = models
                modelSearchText = ""
                let freeCount = models.filter { $0.tier == .freeRecommended }.count
                if models.isEmpty {
                    fetchStatus = "⚠️ 接口返回成功，但未发现可用对话模型，请手动输入模型 ID。"
                } else {
                    if draftModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !models.contains(where: { $0.id == draftModel }) {
                        draftModel = models[0].id
                        persistDraft(markUnverified: false)
                    }
                    isModelListExpanded = true
                    let freeHint = freeCount > 0 ? "（含 \(freeCount) 个免费模型）" : ""
                    fetchStatus = "✅ 已拉取 \(models.count) 个可用模型\(freeHint)，已预选 \(draftModel)"
                }
            } catch {
                fetchStatus = "⚠️ \(error.localizedDescription)"
            }
        }
    }

    private func runConnectionTest() {
        isTesting = true
        testStatus = "正在验证 \(currentPreset.name) 接口连通性..."
        let pid = selectedProviderID
        let cfg = currentDraftConfig

        Task {
            defer { isTesting = false }
            do {
                let res = try await TranslationService.translate(
                    text: "Hello",
                    target: .zhHans,
                    overrideConfig: cfg
                )
                var verifiedCfg = cfg
                verifiedCfg.isVerified = true
                settings.updateConfig(verifiedCfg, for: pid)
                testStatus = "✅ 连接验证通过（\(res.durationMs)ms · 模型 \(cfg.model) 可用），配置已保存。"
            } catch {
                testStatus = "⚠️ 连接测试失败：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Tab 4.2: 翻译（Apple 本地离线引擎 + 最多 3 槽位云端容灾顺序队列，每槽位独立选服务商与具体模型）

private struct TranslationSettingsTab: View {
    @ObservedObject var settings: AppSettings
    let onJumpToProviders: () -> Void

    @State private var applePackStatus: String = "检测中..."
    @State private var applePackInstalled: Bool = false
    @State private var slotModelsCache: [UUID: [TranslationService.ModelCandidate]] = [:]
    @State private var expandedSlotID: UUID?
    @State private var slotSearchText: String = ""
    @State private var fetchingSlotID: UUID?
    @State private var testingSlotID: UUID?
    @State private var slotStatusMessage: [UUID: String] = [:]

    private var configuredPresets: [TranslationService.ProviderPreset] {
        let builtIn = TranslationService.ProviderPreset.all
            .filter { $0.id != "custom" && settings.providerConfigs[$0.id]?.isConfigured == true }
        let customs = settings.customProviders
            .filter { settings.providerConfigs[$0.id]?.isConfigured == true }
            .map { entry in
                TranslationService.ProviderPreset(
                    id: entry.id,
                    name: entry.name,
                    baseURL: "",
                    apiKeyURL: nil,
                    note: "自定义接口",
                    supplementalFreeModels: []
                )
            }
        return builtIn + customs
    }

    var body: some View {
        VStack(spacing: 12) {
            // 顶部 Apple 本地离线翻译状态条
            HStack(spacing: 10) {
                Image(systemName: applePackInstalled ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(applePackInstalled ? .green : .orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Apple 系统本地离线翻译（英 ↔ 简中 · ~80ms · 永久免费）")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(applePackStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if !applePackInstalled {
                    Button("下载离线包") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                } else {
                    Text("本地已就绪")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.15), in: Capsule())
                        .foregroundStyle(.green)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            // 云端翻译容灾队列（最多 3 个，按 #1 → #2 → #3 顺序尝试，首成功即停，全失败自动回退本地）
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("云端翻译模型顺位（最多 3 个 · 首成功即停 · 全失败回退本地）")
                            .font(.system(size: 13, weight: .semibold))
                        Text("从「AI 模型库」已配置的服务商中挑选并单独指定适合翻译的轻量高速模型，支持随时增删与调序。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !configuredPresets.isEmpty {
                        Button {
                            let used = Set(settings.translationSlots.map(\.providerID))
                            let nextProvider = configuredPresets.first(where: { !used.contains($0.id) }) ?? configuredPresets[0]
                            settings.addTranslationSlot(providerID: nextProvider.id)
                        } label: {
                            Label("添加模型 (\(settings.translationSlots.count)/3)", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(settings.translationSlots.count >= 3)
                    }
                }

                if configuredPresets.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "cpu")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text("尚未在「AI 模型库」配置任何服务商")
                            .font(.subheadline.weight(.medium))
                        Text("请先配置至少一个平台（如智谱、Gemini、自定义中转站）的 API Key，再回来挑选翻译模型。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("前往「AI 模型库」配置") {
                            onJumpToProviders()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if settings.translationSlots.isEmpty {
                    VStack(spacing: 8) {
                        Text("当前未添加云端翻译模型（仅使用 Apple 本地离线翻译）")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("添加第 1 顺位云端翻译模型") {
                            settings.addTranslationSlot(providerID: configuredPresets[0].id)
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(Array(settings.translationSlots.enumerated()), id: \.element.id) { idx, slot in
                                translationSlotCard(index: idx, slot: slot)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.09), lineWidth: 1))
        }
        .onAppear {
            checkApplePackStatus()
        }
    }

    @ViewBuilder
    private func translationSlotCard(index: Int, slot: TranslationSlot) -> some View {
        let models = slotModelsCache[slot.id] ?? []
        let filtered = slotSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? models
            : models.filter { $0.id.lowercased().contains(slotSearchText.lowercased()) }

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("#\(index + 1)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(SnapPinTheme.accent.opacity(0.18), in: Capsule())
                    .foregroundStyle(SnapPinTheme.accent)

                Picker("", selection: Binding(
                    get: { slot.providerID },
                    set: { newPID in
                        let fallbackModel = settings.providerConfigs[newPID]?.model ?? ""
                        settings.updateTranslationSlot(id: slot.id, providerID: newPID, model: fallbackModel)
                        slotModelsCache[slot.id] = nil
                        if expandedSlotID == slot.id { expandedSlotID = nil }
                    }
                )) {
                    ForEach(configuredPresets) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                .labelsHidden()
                .frame(width: 185)

                TextField("填写或拉取翻译模型 ID", text: Binding(
                    get: { slot.model },
                    set: { settings.updateTranslationSlot(id: slot.id, model: $0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))

                Button {
                    fetchModelsForSlot(slot)
                } label: {
                    if fetchingSlotID == slot.id {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .controlSize(.small)
                .help("拉取该服务商可用模型列表")

                Button {
                    testSlot(slot)
                } label: {
                    if testingSlotID == slot.id {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("测试")
                    }
                }
                .controlSize(.small)
                .disabled(slot.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    settings.moveTranslationSlot(id: slot.id, delta: -1)
                } label: {
                    Image(systemName: "arrow.up")
                }
                .controlSize(.small)
                .disabled(index == 0)
                .help("提高优先顺位")

                Button {
                    settings.moveTranslationSlot(id: slot.id, delta: 1)
                } label: {
                    Image(systemName: "arrow.down")
                }
                .controlSize(.small)
                .disabled(index >= settings.translationSlots.count - 1)
                .help("降低优先顺位")

                Button(role: .destructive) {
                    settings.removeTranslationSlot(id: slot.id)
                } label: {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .help("移出翻译队列")
            }

            if expandedSlotID == slot.id && !models.isEmpty {
                VStack(spacing: 4) {
                    TextField("搜索模型（如 flash / mini / free）...", text: $slotSearchText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(filtered) { item in
                                let picked = slot.model == item.id
                                Button {
                                    settings.updateTranslationSlot(id: slot.id, model: item.id)
                                    withAnimation(.easeInOut(duration: 0.14)) { expandedSlotID = nil }
                                } label: {
                                    HStack {
                                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                            .font(.caption)
                                            .foregroundStyle(picked ? SnapPinTheme.accent : .secondary)
                                        Text(item.id)
                                            .font(.system(size: 11.5, design: .monospaced))
                                        Spacer()
                                        Text(item.tier.badge)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(item.tier == .freeRecommended ? .green : .secondary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(picked ? SnapPinTheme.accent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 118)
                }
                .padding(6)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
            }

            if let msg = slotStatusMessage[slot.id] {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(msg.hasPrefix("✅") ? .green : .orange)
            }
        }
        .padding(10)
        .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(SnapPinTheme.cardBorder, lineWidth: 1))
    }

    private func fetchModelsForSlot(_ slot: TranslationSlot) {
        guard let cfg = settings.providerConfigs[slot.providerID] else { return }
        fetchingSlotID = slot.id
        slotStatusMessage[slot.id] = nil
        Task {
            defer { fetchingSlotID = nil }
            do {
                let list = try await TranslationService.fetchAvailableModels(baseURL: cfg.baseURL, apiKey: cfg.apiKey)
                slotModelsCache[slot.id] = list
                slotSearchText = ""
                if !list.isEmpty {
                    expandedSlotID = slot.id
                    if slot.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        settings.updateTranslationSlot(id: slot.id, model: list[0].id)
                    }
                }
            } catch {
                slotStatusMessage[slot.id] = "⚠️ \(error.localizedDescription)"
            }
        }
    }

    private func testSlot(_ slot: TranslationSlot) {
        guard var cfg = settings.providerConfigs[slot.providerID] else { return }
        cfg.model = slot.model.trimmingCharacters(in: .whitespacesAndNewlines)
        testingSlotID = slot.id
        slotStatusMessage[slot.id] = "正在测试..."
        Task {
            defer { testingSlotID = nil }
            do {
                let res = try await TranslationService.translate(text: "Hello world", target: .zhHans, overrideConfig: cfg)
                slotStatusMessage[slot.id] = "✅ 可用（\(res.durationMs)ms）→ \(res.translatedText)"
            } catch {
                slotStatusMessage[slot.id] = "⚠️ \(error.localizedDescription)"
            }
        }
    }

    private func checkApplePackStatus() {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            Task {
                let avail = LanguageAvailability()
                let st = await avail.status(
                    from: Locale.Language(identifier: "en"),
                    to: Locale.Language(identifier: "zh-Hans")
                )
                await MainActor.run {
                    switch st {
                    case .installed:
                        applePackInstalled = true
                        applePackStatus = "已安装就绪！若下方配置了云端顺位，将本地 + 云端并发展示。"
                    case .supported:
                        applePackInstalled = false
                        applePackStatus = "尚未下载语言包（系统设置 → 通用 → 语言与地区 → 翻译语言 中下载中/英文）。"
                    default:
                        applePackInstalled = false
                        applePackStatus = "当前系统暂不支持离线包，将自动使用下方云端翻译队列。"
                    }
                }
            }
            return
        }
        #endif
        applePackInstalled = false
        applePackStatus = "当前 macOS 版本将直接使用下方云端翻译队列。"
    }
}

// MARK: - Tab 4.5: AI 对话（独立选用服务商、具体对话模型与思考强度）

private struct AIChatSettingsTab: View {
    @ObservedObject var settings: AppSettings
    let onJumpToProviders: () -> Void
    @ObservedObject private var sessionStore = AIChatSessionStore.shared
    @State private var fetchedModels: [TranslationService.ModelCandidate] = []
    @State private var isFetching: Bool = false
    @State private var fetchStatus: String?
    @State private var isListExpanded: Bool = false
    @State private var searchText: String = ""

    private var configuredPresets: [TranslationService.ProviderPreset] {
        let builtIn = TranslationService.ProviderPreset.all
            .filter { $0.id != "custom" && settings.providerConfigs[$0.id]?.isConfigured == true }
        let customs = settings.customProviders
            .filter { settings.providerConfigs[$0.id]?.isConfigured == true }
            .map { entry in
                TranslationService.ProviderPreset(
                    id: entry.id,
                    name: entry.name,
                    baseURL: "",
                    apiKeyURL: nil,
                    note: "自定义接口",
                    supplementalFreeModels: []
                )
            }
        return builtIn + customs
    }

    private var selectedProviderID: String {
        if let pid = settings.aiVisionProviderID, settings.providerConfigs[pid]?.isConfigured == true {
            return pid
        }
        return configuredPresets.first?.id ?? ""
    }

    private var filteredModels: [TranslationService.ModelCandidate] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return fetchedModels }
        return fetchedModels.filter { $0.id.lowercased().contains(q) }
    }

    var body: some View {
        Form {
            Section("AI 对话专属模型与思考强度（从「AI 模型库」已配置平台独立选择，与翻译互不影响）") {
                if configuredPresets.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("尚未在「AI 模型库」配置任何服务商", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("请先在「AI 模型库」中为任意平台或自定义中转站填写 API Key，此处会自动复用其连接信息。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("前往「AI 模型库」配置") {
                            onJumpToProviders()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                } else {
                    Picker("对话服务商", selection: Binding(
                        get: { selectedProviderID },
                        set: { newID in
                            settings.aiVisionProviderID = newID
                            fetchedModels = []
                            fetchStatus = nil
                            isListExpanded = false
                        }
                    )) {
                        ForEach(configuredPresets) { preset in
                            Text(preset.name).tag(preset.id)
                        }
                    }

                    Picker("思考强度（Reasoning）", selection: $settings.aiVisionReasoningEffort) {
                        ForEach(AIReasoningEffort.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 8) {
                        TextField("多模态识图模型 ID（如 gemini-3.1-flash-lite / glm-4v-flash / gpt-4o-mini）", text: $settings.aiVisionModel)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            fetchVisionModels()
                        } label: {
                            if isFetching {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("拉取模型", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .disabled(isFetching || selectedProviderID.isEmpty)
                    }

                    if !fetchedModels.isEmpty {
                        VStack(spacing: 6) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) { isListExpanded.toggle() }
                            } label: {
                                HStack {
                                    Image(systemName: isListExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                    Text(isListExpanded ? "收起模型列表（共 \(fetchedModels.count) 个）" : "展开选择模型（共 \(fetchedModels.count) 个）")
                                        .font(.caption.weight(.medium))
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isListExpanded {
                                TextField("搜索模型...", text: $searchText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                ScrollView {
                                    VStack(spacing: 2) {
                                        ForEach(filteredModels) { item in
                                            let picked = settings.aiVisionModel == item.id
                                            Button {
                                                settings.aiVisionModel = item.id
                                                withAnimation(.easeInOut(duration: 0.15)) { isListExpanded = false }
                                            } label: {
                                                HStack {
                                                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                                        .font(.caption)
                                                        .foregroundStyle(picked ? SnapPinTheme.accent : .secondary)
                                                    Text(item.id)
                                                        .font(.system(size: 12, design: .monospaced))
                                                    Spacer()
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(picked ? SnapPinTheme.accent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .frame(maxHeight: 130)
                            }
                        }
                    }

                    if let fetchStatus {
                        Text(fetchStatus)
                            .font(.caption)
                            .foregroundStyle(fetchStatus.hasPrefix("✅") ? .green : .orange)
                    }
                }
            }

            Section("置顶浮窗与会话生命周期") {
                LabeledContent("窗口行为", value: "默认置顶贴图态，3 分钟无操作自动关闭")
                LabeledContent("会话延续", value: "5 分钟内再次截图提问延续上次会话，超 5 分钟自动开新会话")
                HStack {
                    Text("已保存 \(sessionStore.sessions.count) 条 AI 识图历史会话")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("打开会话清单...") {
                        AIChatWindowController.shared.showHistoryList()
                    }
                    if !sessionStore.sessions.isEmpty {
                        Button("清空历史", role: .destructive) {
                            sessionStore.clearAll()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func fetchVisionModels() {
        guard let cfg = settings.providerConfigs[selectedProviderID] else { return }
        isFetching = true
        fetchStatus = "正在拉取该平台可用模型..."
        Task {
            defer { isFetching = false }
            do {
                let list = try await TranslationService.fetchAvailableModels(baseURL: cfg.baseURL, apiKey: cfg.apiKey)
                fetchedModels = list
                searchText = ""
                if !list.isEmpty {
                    isListExpanded = true
                    if settings.aiVisionModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        settings.aiVisionModel = list[0].id
                    }
                    fetchStatus = "✅ 拉取成功：共 \(list.count) 个可用模型（请选择支持图片输入的多模态模型）"
                } else {
                    fetchStatus = "⚠️ 未拉取到模型，请手动填写模型 ID"
                }
            } catch {
                fetchStatus = "⚠️ \(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Tab 4: Pin

private struct PinSettingsTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section("贴图浮窗行为") {
                Toggle("新贴图默认显示窗口阴影", isOn: $settings.pinDefaultShadow)

                Picker("双击贴图窗口时", selection: $settings.pinDoubleClickAction) {
                    ForEach(PinDoubleClickAction.allCases, id: \.self) { action in
                        Text(action.displayName).tag(action)
                    }
                }
            }

            Section("贴图常用操作速查") {
                LabeledContent("鼠标滚轮", value: "自由缩放贴图（10% ~ 800%）")
                LabeledContent("⌥ / ⌃ + 滚轮，或 +/-", value: "实时调节贴图透明度（15% ~ 100%）")
                LabeledContent("R / H / V / 1", value: "旋转 90° / 水平翻转 / 垂直翻转 / 恢复 100%")
                LabeledContent("O / ⌘C / ⌘S / Esc", value: "离线 OCR / 复制 / 保存 / 关闭贴图")
                LabeledContent("剪贴板贴图", value: "自动识别图片、#HEX 色值（生成色卡）或纯文本（生成便签）")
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
            Text("系统隐私权限检查")
                .font(.headline)

            // 拖拽直授卡片（类似流星 / Snipaste 便捷拖拽授权）
            HStack(spacing: 14) {
                DraggableAppBundleIconView()
                    .frame(width: 52, height: 52)
                    .padding(6)
                    .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(SnapPinTheme.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                    .help("按住并拖动 SnapPin 图标到右侧系统设置列表中")

                VStack(alignment: .leading, spacing: 3) {
                    Text("按住左侧图标，直接拖入系统设置列表即可秒速授权")
                        .font(.system(size: 13, weight: .semibold))
                    Text("无需手动翻找「应用程序」目录：先点下方「去授权 / 打开设置」，再将图标拖进列表并勾选开关。")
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
                title: "屏幕录制（必需）",
                description: "用于 ScreenCaptureKit 高清抓取屏幕像素、取色与识别窗口矩形。",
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
                title: "辅助功能（可选，用于控件级吸附）",
                description: "开启后截屏悬停时可自动识别窗口内的单个按钮、侧边栏、卡片等子元素。",
                granted: permissionService.hasAccessibilityPermission,
                onRequest: {
                    permissionService.requestAccessibilityPermission()
                },
                onOpenSettings: {
                    permissionService.openAccessibilitySettings()
                }
            )

            HStack {
                Button("重新打开新手引导向导") {
                    OnboardingWindowController.shared.show()
                }
                Spacer()
                Button {
                    permissionService.refresh()
                } label: {
                    Label("刷新权限状态", systemImage: "arrow.clockwise")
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
                    Text(granted ? "已授权" : "未授权")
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
                Button("去授权") {
                    onRequest()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("打开设置") {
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
