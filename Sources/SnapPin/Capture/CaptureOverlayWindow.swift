import Foundation
import AppKit

/// 单块显示器的全屏无边框冻结截屏窗口
@MainActor
final class CaptureOverlayWindow: NSPanel {
    let canvasView: CaptureCanvasView

    init(
        capture: DisplayCapture,
        detector: WindowDetector,
        mode: CaptureMode,
        onActivateScreen: @escaping (CaptureOverlayWindow) -> Void,
        onComplete: @escaping (CaptureCompletionAction) -> Void
    ) {
        let contentRect = NSRect(origin: .zero, size: capture.screenFrame.size)
        let canvas = CaptureCanvasView(
            frame: contentRect,
            capture: capture,
            detector: detector,
            mode: mode
        )
        self.canvasView = canvas

        super.init(
            contentRect: capture.screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = true
        self.backgroundColor = .clear
        self.level = .screenSaver
        self.hasShadow = false
        self.acceptsMouseMovedEvents = true
        self.ignoresMouseEvents = false
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.setFrame(capture.screenFrame, display: true)
        self.contentView = canvas

        canvas.onActivateScreen = { [weak self] in
            guard let self else { return }
            onActivateScreen(self)
        }
        canvas.onComplete = onComplete
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        canvasView.handleEscapeKey()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            canvasView.handleEscapeKey()
            return
        }
        canvasView.keyDown(with: event)
    }
}
