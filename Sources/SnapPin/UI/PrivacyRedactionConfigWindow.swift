import Foundation
import AppKit
import SwiftUI
import SnapPinCore

/// 隐私自动打码规则配置浮窗：
/// - 首次点击「一键隐私打码」时自动弹出，要求先确认需要打码的敏感信息项（Base URL / API Key / 网址 / 密码 / 手机 / 姓名 / 地址等）
/// - 配置完成后持久化，后续直接按规则一键打码；也可随时从偏好设置打开修改
@MainActor
final class PrivacyRedactionConfigWindowController {
    static let shared = PrivacyRedactionConfigWindowController()

    private var panel: NSPanel?
    private var onSavedCallback: (() -> Void)?

    private init() {}

    func present(isFirstTime: Bool, onSaved: (() -> Void)? = nil) {
        self.onSavedCallback = onSaved
        panel?.orderOut(nil)
        panel?.close()

        let w: CGFloat = 480
        let h: CGFloat = 456
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let sf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = NSRect(x: sf.midX - w / 2, y: sf.midY - h / 2 + 24, width: w, height: h)

        let hosting = NSHostingController(rootView: PrivacyRedactionConfigView(
            isFirstTime: isFirstTime,
            onSave: { [weak self] in
                AppSettings.shared.hasConfiguredPrivacyRedaction = true
                let cb = self?.onSavedCallback
                self?.dismiss()
                cb?()
            },
            onCancel: { [weak self] in
                self?.dismiss()
            }
        ))

        let p = EscapePanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        // 严格高于截屏全屏窗口（.screenSaver），首次在截屏内点击也能清晰浮在最上层配置
        p.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentViewController = hosting
        p.onEscape = { [weak self] in self?.dismiss() }
        p.setFrame(frame, display: true)
        panel = p

        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        onSavedCallback = nil
    }
}

private struct PrivacyRedactionConfigView: View {
    @ObservedObject private var settings = AppSettings.shared
    let isFirstTime: Bool
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部标题
            HStack(spacing: 9) {
                Image(systemName: "eye.slash.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isFirstTime ? L10n.t("Set Up Automatic Redaction", zh: "首次使用 · 配置隐私自动打码规则") : L10n.t("Automatic Redaction Settings", zh: "隐私自动打码规则配置"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(L10n.t("Choose the kinds of information to detect when you use automatic redaction.", zh: "勾选需要自动打码的敏感信息，保存后以后点击即可一键生效"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(SnapPinTheme.subtleFill, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(14)

            Divider()

            // 规则勾选区
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(L10n.t("Detection Categories", zh: "自动识别与打码类别"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Button(L10n.t("Select All", zh: "全选")) {
                            settings.enabledSensitiveCategories = Set(SensitiveCategory.allCases)
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(SnapPinTheme.accent)
                        Text("·").foregroundStyle(.tertiary)
                        Button(L10n.t("Restore Defaults", zh: "恢复推荐")) {
                            settings.enabledSensitiveCategories = SensitiveCategory.defaultEnabled
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(SnapPinTheme.accent)
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(SensitiveCategory.allCases) { category in
                            let enabled = settings.enabledSensitiveCategories.contains(category)
                            Button {
                                if enabled {
                                    settings.enabledSensitiveCategories.remove(category)
                                } else {
                                    settings.enabledSensitiveCategories.insert(category)
                                }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: enabled ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 13))
                                        .foregroundStyle(enabled ? SnapPinTheme.accent : .secondary)
                                    Text(category.title)
                                        .font(.system(size: 12, weight: enabled ? .medium : .regular))
                                        .foregroundStyle(enabled ? .primary : .secondary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(enabled ? SnapPinTheme.accent.opacity(0.14) : SnapPinTheme.subtleFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(enabled ? SnapPinTheme.accent.opacity(0.45) : SnapPinTheme.cardBorder, lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("Custom terms (optional, separated by commas or new lines)", zh: "自定义敏感词（可选，逗号或换行分隔）"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        TextField(L10n.t("For example: internal domains, company names, project names", zh: "例如：内部域名、公司名、项目代号..."), text: $settings.customSensitiveKeywords)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5))
                    }
                }
                .padding(14)
            }

            Divider()

            // 底部按钮
            HStack(spacing: 8) {
                Text(L10n.t("\(settings.enabledSensitiveCategories.count) rules enabled", zh: "已启用 \(settings.enabledSensitiveCategories.count) 项规则"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.t("Cancel", zh: "取消"), action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                Button(action: onSave) {
                    Text(isFirstTime ? L10n.t("Save and Redact", zh: "保存配置并立即打码") : L10n.t("Save Settings", zh: "保存配置"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(settings.enabledSensitiveCategories.isEmpty)
            }
            .padding(12)
        }
        .background(AdaptiveGlassBackdrop(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: SnapPinTheme.hudCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: SnapPinTheme.hudCornerRadius)
                .stroke(SnapPinTheme.cardBorder, lineWidth: 1)
        )
        .tint(SnapPinTheme.accent)
    }
}

private struct PrivacyBackdropView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
