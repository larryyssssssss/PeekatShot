import AppKit
import SwiftUI

/// SnapPin 统一设计系统（100% 遵循 Apple macOS HIG，全应用自动跟随系统浅色 / 深色主题）：
/// - 所有独立窗口（偏好设置 / 历史 / OCR / 表格 / 美化）与浮窗卡片（翻译 / AI 对话 / 二维码 / 隐私规则）
///   全部自动跟随 macOS 系统外观，彻底消除“一会儿白、一会儿黑”的视觉割裂！
/// - 统一语义色、圆角、细分割线与清爽青蓝品牌强调色，浅色模式通透干净、深色模式沉稳精致。
enum SnapPinTheme {
    // MARK: - Brand & Semantic Colors (自动适配浅色与深色模式)
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(calibratedRed: 0.20, green: 0.68, blue: 1.0, alpha: 1.0)
        } else {
            return NSColor(calibratedRed: 0.04, green: 0.48, blue: 0.92, alpha: 1.0)
        }
    })
    static let accentNS = NSColor(calibratedRed: 0.08, green: 0.56, blue: 0.96, alpha: 1.0)
    static let hudCyan = accent

    static let success = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let danger  = Color(nsColor: .systemRed)

    // MARK: - Adaptive Surface Tokens
    static let windowBackground = Color(nsColor: .windowBackgroundColor)
    static let cardBackground = Color(nsColor: .controlBackgroundColor)
    static let secondarySurface = Color.primary.opacity(0.045)
    static let subtleFill = Color.primary.opacity(0.065)
    static let divider = Color.primary.opacity(0.10)
    static let cardBorder = Color.primary.opacity(0.12)

    /// 供需要深色覆盖层的极少数场景（如暗色截屏遮罩上的滚动控制条）使用
    static let hudBackdropOverlay = Color(nsColor: NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.13, alpha: 0.84))
    static let hudBorder = Color.primary.opacity(0.14)

    // MARK: - Metrics
    static let cardCornerRadius: CGFloat = 10
    static let hudCornerRadius: CGFloat = 14

    // MARK: - Unified Window Chrome
    @MainActor
    static func configureWindow(_ window: NSWindow) {
        window.appearance = nil // 严格跟随系统深浅色外观
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.backgroundColor = .windowBackgroundColor
        window.isMovableByWindowBackground = false
    }
}

/// 自适应毛玻璃材质背景（浅色系统呈柔和通透浅磨砂，深色系统呈沉稳暗磨砂）
struct AdaptiveGlassBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
