import Foundation
import AppKit
import SnapPinCore

/// 原生柔和音效与屏幕底部居中浮层 Toast 提示
@MainActor
enum SoundFeedback {
    enum Kind {
        case copy
        case pin
        case save
        case error
    }

    static func play(_ kind: Kind) {
        guard AppSettings.shared.playFeedbackSound else { return }
        let name: NSSound.Name
        switch kind {
        case .copy:  name = NSSound.Name("Pop")
        case .pin:   name = NSSound.Name("Tink")
        case .save:  name = NSSound.Name("Glass")
        case .error: name = NSSound.Name("Basso")
        }
        if let sound = NSSound(named: name) {
            sound.volume = 0.45
            sound.play()
        }
    }
}

/// 轻量无焦点浮层提示气泡（如「已复制图片」「已复制 #3A7AFE」）
@MainActor
final class ToastHUD {
    static let shared = ToastHUD()

    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?

    var activeWindowNumber: Int? {
        guard let p = panel, p.isVisible else { return nil }
        return p.windowNumber
    }

    private init() {}

    func show(_ message: String, symbol: String = "checkmark.circle.fill", accent: NSColor = .systemGreen, duration: TimeInterval = 1.6) {
        dismissWorkItem?.cancel()
        panel?.orderOut(nil)

        let container = NSVisualEffectView()
        container.material = .hudWindow
        container.blendingMode = .behindWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let iconView = NSImageView()
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            iconView.image = img.withSymbolConfiguration(cfg)
            iconView.contentTintColor = accent
        }

        let label = NSTextField(labelWithString: message)
        label.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [iconView, label])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        let fitting = stack.fittingSize
        let width = min(max(fitting.width + 6, 150), 420)
        let height = max(fitting.height + 2, 40)

        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let screenFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = NSRect(
            x: screenFrame.midX - width / 2,
            y: screenFrame.minY + 86,
            width: width,
            height: height
        )

        let hud = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hud.isOpaque = false
        hud.backgroundColor = .clear
        // 严格高于截屏全屏窗口（.screenSaver），确保截屏期间隐私打码/提示气泡始终清晰可见！
        hud.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        hud.hasShadow = true
        hud.ignoresMouseEvents = true
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hud.contentView = container
        hud.alphaValue = 0
        hud.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            hud.animator().alphaValue = 1
        }
        panel = hud

        let work = DispatchWorkItem { [weak self, weak hud] in
            guard let hud else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                hud.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak hud] in
                Task { @MainActor in
                    hud?.orderOut(nil)
                    if let hud, self?.panel === hud {
                        self?.panel = nil
                    }
                }
            })
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
