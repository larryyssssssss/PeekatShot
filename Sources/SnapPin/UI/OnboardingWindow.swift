import Foundation
import AppKit
import SwiftUI
import SnapPinCore

/// 首次启动新手引导向导（4 步完成：欢迎 → 拖拽授权 → 快捷键录制 → 本地翻译与 AI 配置指引）
/// - 权限页提供可拖拽的 SnapPin.app 图标卡片，支持直接拖入「系统设置 → 屏幕录制 / 辅助功能」列表完成授权！
/// - 全程自适应 macOS 浅色 / 深色系统主题，随时可从菜单栏「新手引导与配置说明」重新打开。
@MainActor
final class OnboardingWindowController {
    static let shared = OnboardingWindowController()

    private var window: NSWindow?

    private init() {}

    func showIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: AppSettings.onboardingCompletionKey) else { return }
        show()
    }

    func show() {
        PermissionService.shared.refresh()

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: OnboardingRootView(
            onFinish: { [weak self] in
                UserDefaults.standard.set(true, forKey: AppSettings.onboardingCompletionKey)
                self?.close()
            },
            onOpenProviderSettings: { [weak self] in
                UserDefaults.standard.set(true, forKey: AppSettings.onboardingCompletionKey)
                self?.close()
                SettingsWindowController.shared.show(initialTab: .providers)
            }
        ).tint(SnapPinTheme.accent))
        hosting.sizingOptions = []

        let win = EscapeWindow(contentViewController: hosting)
        win.title = L10n.t("Welcome to PeekatShot", zh: "欢迎使用 PeekatShot")
        win.styleMask = [.titled, .closable]
        win.setContentSize(NSSize(width: 660, height: 500))
        win.isReleasedWhenClosed = false
        SnapPinTheme.configureWindow(win)
        win.center()
        window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
    }
}

private struct OnboardingRootView: View {
    enum Step: Int, CaseIterable {
        case welcome = 0
        case permissions = 1
        case shortcuts = 2
        case translationAndAI = 3

        var title: String {
            switch self {
            case .welcome:          return L10n.t("Welcome", zh: "欢迎")
            case .permissions:      return L10n.t("Permissions", zh: "系统权限")
            case .shortcuts:        return L10n.t("Shortcuts", zh: "快捷键")
            case .translationAndAI: return L10n.t("Translation and AI", zh: "翻译与 AI")
            }
        }
    }

    @State private var currentStep: Step = .welcome
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var permissionService = PermissionService.shared
    @ObservedObject private var hotKeyManager = HotKeyManager.shared
    let onFinish: () -> Void
    let onOpenProviderSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 顶部步骤指示条
            HStack(spacing: 12) {
                ForEach(Step.allCases, id: \.self) { step in
                    let isCurrent = step == currentStep
                    let isDone = step.rawValue < currentStep.rawValue
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { currentStep = step }
                    } label: {
                        HStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .fill(isCurrent ? SnapPinTheme.accent : (isDone ? SnapPinTheme.success : SnapPinTheme.subtleFill))
                                    .frame(width: 20, height: 20)
                                if isDone {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                } else {
                                    Text("\(step.rawValue + 1)")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(isCurrent ? .white : .secondary)
                                }
                            }
                            Text(step.title)
                                .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                                .foregroundStyle(isCurrent ? .primary : .secondary)
                        }
                    }
                    .buttonStyle(.plain)

                    if step != .translationAndAI {
                        Rectangle()
                            .fill(SnapPinTheme.divider)
                            .frame(height: 1)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(SnapPinTheme.secondarySurface)

            Divider()

            // 主内容区（顶部对齐并允许内容超出时滚动，避免底部导航栏被挤出窗口）
            ScrollView {
                Group {
                    switch currentStep {
                    case .welcome:
                        welcomeStep
                    case .permissions:
                        permissionsStep
                    case .shortcuts:
                        shortcutsStep
                    case .translationAndAI:
                        translationAndAIStep
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            // 底部导航栏
            HStack {
                if currentStep != .welcome {
                    Button(L10n.t("Back", zh: "上一步")) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            currentStep = Step(rawValue: currentStep.rawValue - 1) ?? .welcome
                        }
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button(L10n.t("Later", zh: "稍后再说")) {
                        onFinish()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12))
                }

                Spacer()

                if currentStep != .translationAndAI {
                    Button(L10n.t("Continue", zh: "下一步")) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            currentStep = Step(rawValue: currentStep.rawValue + 1) ?? .translationAndAI
                        }
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button(L10n.t("Open AI Models", zh: "去配置 AI 模型库")) {
                        onOpenProviderSettings()
                    }
                    .buttonStyle(.bordered)

                    Button(L10n.t("Finish Setup", zh: "完成并开始使用")) {
                        onFinish()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(SnapPinTheme.secondarySurface)
        }
        .frame(width: 660, height: 500)
        .background(SnapPinTheme.windowBackground)
    }

    // MARK: - Step 1: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 18) {
            if let appIcon = NSApp.applicationIconImage {
                Image(nsImage: appIcon)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            }

            VStack(spacing: 6) {
                Text(L10n.t("Welcome to PeekatShot", zh: "欢迎使用 PeekatShot"))
                    .font(.system(size: 22, weight: .bold))
                Text(L10n.t(
                    "Open-source native macOS capture, pin, offline OCR, dual-engine translate, privacy redaction & AI vision tool",
                    zh: "专为 macOS 打造的开源原生截屏、贴图、OCR、翻译、隐私打码与 AI 识图工具"
                ))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                featureCard(icon: "viewfinder", title: L10n.t("Smart Capture and Pinning", zh: "智能截屏与贴图"), desc: L10n.t("Snap to controls, highlight text, and review privacy redactions", zh: "控件级吸附、荧光笔对齐、可复核的隐私打码"))
                featureCard(icon: "text.viewfinder", title: L10n.t("Offline OCR and Tables", zh: "离线 OCR 与表格"), desc: L10n.t("Recognize text with Apple Vision and export tables to Excel or Markdown", zh: "Apple Vision 本地识字、智能分段、一键转 Excel/MD"))
                featureCard(icon: "translate", title: L10n.t("On-Device and Cloud Translation", zh: "双引擎极速翻译"), desc: L10n.t("Use Apple on-device translation, up to three cloud models, and word lookup", zh: "Apple 本地离线 + 3 槽云端容灾、划词查意与朗读"))
                featureCard(icon: "sparkles", title: L10n.t("Ask AI", zh: "向 AI 提问"), desc: "纯文字自动直发省流、置顶贴图浮窗、本地会话清单")
            }
            .padding(.top, 4)
        }
    }

    private func featureCard(icon: String, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(SnapPinTheme.accent)
                .frame(width: 28, height: 28)
                .background(SnapPinTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(desc).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(SnapPinTheme.cardBorder, lineWidth: 1))
    }

    // MARK: - Step 2: Permissions with Drag-to-Authorize App Icon

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                // 可直接拖进「系统设置 → 屏幕录制 / 辅助功能」列表的应用图标卡片！
                VStack(spacing: 6) {
                    DraggableAppBundleIconView()
                        .frame(width: 58, height: 58)
                    Text(L10n.t("Drag into System Settings", zh: "按住我拖进系统设置"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(SnapPinTheme.accent)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(SnapPinTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 3]))
                        .foregroundStyle(SnapPinTheme.accent.opacity(0.6))
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("Grant Permission by Dragging", zh: "一拖即授权（推荐）"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(L10n.t("Open System Settings below, drag the PeekatShot icon into the Screen Recording or Accessibility list, then turn on permission.", zh: "点击下方按钮打开系统设置后，直接按住左侧 PeekatShot 图标拖入「屏幕录制」或「辅助功能」列表并开启开关即可，无需手动翻找文件夹。"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // 1. 屏幕录制
            permissionRow(
                title: L10n.t("Screen Recording (Required)", zh: "屏幕录制（必需）"),
                subtitle: L10n.t("Required for screenshots, scrolling capture, recording, and color picking.", zh: "用于高清截屏、滚动长截图、区域录屏与像素取色"),
                granted: permissionService.hasScreenRecordingPermission,
                actionTitle: L10n.t("Open Screen Recording Settings", zh: "打开屏幕录制设置"),
                action: {
                    permissionService.requestScreenRecordingPermission()
                    permissionService.openScreenRecordingSettings()
                }
            )

            // 2. 辅助功能
            permissionRow(
                title: L10n.t("Accessibility (Recommended)", zh: "辅助功能（推荐）"),
                subtitle: L10n.t("Enables snapping to interface elements with Tab and automatic scrolling.", zh: "用于 UI 控件级精准吸附（Tab 切换）与滚动截图自动向下滚动"),
                granted: permissionService.hasAccessibilityPermission,
                actionTitle: L10n.t("Open Accessibility Settings", zh: "打开辅助功能设置"),
                action: {
                    permissionService.requestAccessibilityPermission()
                    permissionService.openAccessibilitySettings()
                }
            )

            HStack {
                Spacer()
                Button {
                    permissionService.refresh()
                } label: {
                    Label(L10n.t("Refresh Permissions", zh: "刷新权限状态"), systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func permissionRow(title: String, subtitle: String, granted: Bool, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(granted ? SnapPinTheme.success : SnapPinTheme.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Text(L10n.t("Granted", zh: "已授权"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SnapPinTheme.success)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(SnapPinTheme.success.opacity(0.14), in: Capsule())
            } else {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(SnapPinTheme.cardBorder, lineWidth: 1))
    }

    // MARK: - Step 3: Shortcuts

    private var shortcutsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("Set Your Global Shortcuts", zh: "录制你的专属全局快捷键"))
                    .font(.system(size: 15, weight: .semibold))
                Text(L10n.t("Start Capture defaults to \(KeyCombo.defaultCapture.displayString). Click a shortcut field to change it or assign another action.",
                            zh: "开始截屏默认使用 \(KeyCombo.defaultCapture.displayString)。点击按键框即可修改，或给其他动作设置快捷键。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                ForEach(HotKeyAction.allCases) { action in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.title).font(.system(size: 13, weight: .medium))
                            Text(action.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ShortcutRecorderView(action: action, settings: settings)
                    }
                    .padding(11)
                    .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(SnapPinTheme.cardBorder, lineWidth: 1))
                }
                if let error = hotKeyManager.registrationErrors[.capture] {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Spacer()
        }
    }

    // MARK: - Step 4: Translation & AI Guide

    private var translationAndAIStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Apple 本地离线翻译包引导
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bolt.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(SnapPinTheme.success)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("1. Set Up Apple On-Device Translation", zh: "1. 开启 Apple 原生本地离线翻译（需安装语言包）"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(L10n.t("On macOS 15 or later, download English and Simplified Chinese in System Settings → General → Language & Region → Translation Languages.", zh: "macOS 15+ 内置离线神经翻译引擎。点击右侧按钮前往「系统设置 → 通用 → 语言与地区 → 翻译语言」下载「中文（简体）」与「英文」离线包，即可断网极速翻译。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.t("Download Languages", zh: "去下载离线包")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(12)
            .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(SnapPinTheme.cardBorder, lineWidth: 1))

            // AI 模型库与多模态对话引导
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 20))
                    .foregroundStyle(SnapPinTheme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("2. Configure Models for Cloud Translation and Ask AI", zh: "2. 配置 AI 模型库（用于云端精翻 & 截屏向 AI 提问）"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(L10n.t("Use a built-in or custom provider. API keys are stored in Keychain. Online requests send the relevant content and credentials to the selected provider.", zh: "内置智谱清言（含免费 glm-4-flash）、Google Gemini（含免费 gemini-3.1-flash-lite）、DeepSeek、OpenAI、Claude 及多自定义中转站。密钥保存在本机钥匙串。联网请求会将所需内容和凭据发送至选定的服务商。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(SnapPinTheme.cardBorder, lineWidth: 1))

            // 隐私打码说明
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "eye.slash.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("3. Configure and Review Privacy Redaction", zh: "3. 隐私打码与复核"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(L10n.t("Choose redaction categories the first time you press X during capture. Check the preview for missed details before sharing.", zh: "首次在截屏中点击隐私打码（快捷键 X）时会引导勾选打码规则（手机号、姓名、地址、API Key、Base URL、密码等），请预览并检查漏选区域后再分享。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(SnapPinTheme.cardBorder, lineWidth: 1))

            Spacer()
        }
    }
}

/// 可直接拖入 macOS「系统设置 → 屏幕录制 / 辅助功能」列表的应用图标拖拽源
struct DraggableAppBundleIconView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { AppBundleDragSourceView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class AppBundleDragSourceView: NSView, NSDraggingSource {
        private let appURL = Bundle.main.bundleURL
        private let iconImage: NSImage = NSApp.applicationIconImage ?? NSImage(size: NSSize(width: 56, height: 56))

        override func draw(_ dirtyRect: NSRect) {
            iconImage.draw(in: bounds)
        }

        override func mouseDown(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
            item.setDraggingFrame(bounds, contents: iconImage)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }
    }
}
