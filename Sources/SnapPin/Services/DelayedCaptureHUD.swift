import SnapPinCore
import Foundation
import AppKit

/// 延时截屏倒计时浮层（3 秒 / 5 秒，用于从容展开右键菜单、下拉列表或悬停气泡）
/// 浮层不抢占当前前台应用的焦点，倒计时归零前自动消失再触发截屏
@MainActor
final class DelayedCaptureHUD {
    static let shared = DelayedCaptureHUD()

    private var panel: NSPanel?
    private var timer: Timer?
    private var keyMonitor: Any?
    private var localKeyMonitor: Any?
    private var remainingSeconds: Int = 0
    private var countLabel: NSTextField?

    private init() {}

    var isCountingDown: Bool { timer != nil }

    func startCountdown(seconds: Int, completion: @escaping @MainActor () -> Void) {
        cancel()
        guard seconds > 0 else {
            completion()
            return
        }

        remainingSeconds = seconds
        showPanel(initialSeconds: seconds)

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.isPlainEscape, let self, self.isCountingDown else { return event }
            if !event.isARepeat { self.cancelFromKeyboard() }
            return nil
        }
        #if !NATIVE_GUIDE
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.isPlainEscape && !event.isARepeat {
                Task { @MainActor in
                    self?.cancelFromKeyboard()
                }
            }
        }
        #endif

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.remainingSeconds -= 1
                if self.remainingSeconds > 0 {
                    self.countLabel?.stringValue = "\(self.remainingSeconds)"
                    SoundFeedback.play(.pin)
                } else {
                    self.cancel()
                    // 给窗口合成器 80ms 彻底抹除倒计时浮层后再抓屏
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        completion()
                    }
                }
            }
        }
    }

    private func cancelFromKeyboard() {
        guard isCountingDown else { return }
        cancel()
        ToastHUD.shared.show(L10n.t("Delayed capture canceled", zh: "已取消延时截屏"), symbol: "xmark.circle", accent: .secondaryLabelColor)
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
        panel?.orderOut(nil)
        panel = nil
        countLabel = nil
    }

    private func showPanel(initialSeconds: Int) {
        let container = NSVisualEffectView()
        container.material = .hudWindow
        container.blendingMode = .behindWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 16
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        container.appearance = NSAppearance(named: .darkAqua)

        let numberLabel = NSTextField(labelWithString: "\(initialSeconds)")
        numberLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 30, weight: .bold)
        numberLabel.textColor = .systemOrange
        numberLabel.alignment = .center
        self.countLabel = numberLabel

        let hintLabel = NSTextField(labelWithString: L10n.t("seconds until capture · Esc to cancel", zh: "秒后截屏 · Esc 取消"))
        hintLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        hintLabel.textColor = NSColor.white.withAlphaComponent(0.9)

        let stack = NSStackView(views: [numberLabel, hintLabel])
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        let size = NSSize(width: 218, height: 56)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let sf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = NSRect(x: sf.midX - size.width / 2, y: sf.maxY - size.height - 28, width: size.width, height: size.height)

        let hud = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.level = .statusBar + 3
        hud.hasShadow = true
        hud.ignoresMouseEvents = true
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hud.contentView = container
        hud.orderFrontRegardless()
        self.panel = hud
    }
}
