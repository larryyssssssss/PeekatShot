import Foundation
import AppKit
import SnapPinCore

struct ClosedPinSnapshot {
    let cgImage: CGImage
    let frame: NSRect
    let geometry: PinGeometry
    let opacity: CGFloat
    var historyItemID: UUID? = nil
}

@MainActor
struct ClosedPinStack {
    private var snapshots: [ClosedPinSnapshot] = []
    var count: Int { snapshots.count }

    mutating func push(_ snapshot: ClosedPinSnapshot) {
        guard !CapturePrivacy.isPrivate(snapshot.cgImage) else { return }
        snapshots.append(snapshot)
        if snapshots.count > 10 { snapshots.removeFirst() }
    }

    mutating func pop() -> ClosedPinSnapshot? { snapshots.popLast() }
}

/// 管理所有置顶贴图浮窗（支持从截图贴图、从剪贴板贴图片/纯文本卡片/色值卡片）
@MainActor
final class PinManager: ObservableObject {
    static let shared = PinManager()

    @Published private(set) var controllers: [PinWindowController] = []
    @Published private(set) var allPinsHidden: Bool = false

    @Published private var closedPins = ClosedPinStack()

    private init() {}

    var closedPinCount: Int { closedPins.count }
    var canRestoreClosedPin: Bool { closedPinCount > 0 }

    func clearClosedPins() { closedPins = ClosedPinStack() }

    @discardableResult
    func restoreLastClosedPin() -> Bool {
        guard let snapshot = closedPins.pop() else { return false }
        // 窗口外框包含旋转和操作留白，初始化需要的是未旋转的图片区域。
        let size = snapshot.geometry.size
        let frame = CGRect(x: snapshot.frame.midX - size.width / 2,
                           y: snapshot.frame.midY - size.height / 2,
                           width: size.width, height: size.height)
        let controller = showPin(snapshot.cgImage, frame: frame, historyItemID: snapshot.historyItemID)
        if snapshot.geometry.angle != 0 { controller.rotate(to: snapshot.geometry.angle) }
        if snapshot.opacity != 1 { controller.setOpacity(snapshot.opacity) }
        return true
    }

    var activePinCount: Int { controllers.count }

    var allWindowNumbers: [Int] {
        controllers.compactMap { $0.window?.windowNumber }
    }

    var visibleActionsWindowNumbers: [Int] {
        controllers.compactMap(\.visibleActionsWindowNumber)
    }

    var hasClickThroughPins: Bool {
        controllers.contains { $0.isClickThrough }
    }

    @discardableResult
    func pin(cgImage: CGImage, at globalFrame: CGRect? = nil, historyItemID: UUID? = nil) -> PinWindowController {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2.0
        let screenRect = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)

        let frame: CGRect
        if let globalFrame {
            // 截屏贴图默认原地呈现；仅当截图过大（超过屏幕 82%）时自动适度缩放到舒适大小避免遮满整屏
            if globalFrame.width > screenRect.width * 0.82 || globalFrame.height > screenRect.height * 0.82 {
                let ratio = min((screenRect.width * 0.72) / max(globalFrame.width, 1), (screenRect.height * 0.72) / max(globalFrame.height, 1))
                let w = globalFrame.width * ratio
                let h = globalFrame.height * ratio
                let raw = CGRect(x: screenRect.midX - w / 2, y: screenRect.midY - h / 2 + screenRect.height * 0.04, width: w, height: h)
                frame = CoordinateConverter.clampRect(raw, inside: screenRect.insetBy(dx: 16, dy: 16))
            } else {
                frame = globalFrame
            }
        } else {
            // 剪贴板 / 快捷卡片贴图：定位在当前屏幕「视觉中心偏上」，多张贴图自动 24pt 阶梯错开防重叠
            let maxW = screenRect.width * 0.68
            let maxH = screenRect.height * 0.68
            var w = CGFloat(cgImage.width) / scale
            var h = CGFloat(cgImage.height) / scale
            if w > maxW || h > maxH {
                let ratio = min(maxW / max(w, 1), maxH / max(h, 1))
                w *= ratio
                h *= ratio
            }
            w = max(w, 60)
            h = max(h, 40)
            let cascade = CGFloat(controllers.count % 6) * 24.0
            let raw = CGRect(
                x: screenRect.midX - w / 2 + cascade,
                y: screenRect.midY - h / 2 + screenRect.height * 0.05 - cascade,
                width: w,
                height: h
            )
            frame = CoordinateConverter.clampRect(raw, inside: screenRect.insetBy(dx: 16, dy: 16))
        }

        return showPin(cgImage, frame: frame, historyItemID: historyItemID)
    }

    private func showPin(_ cgImage: CGImage, frame: CGRect, historyItemID: UUID?) -> PinWindowController {
        // 无痕模式下贴出的剪贴板图片也要在退出无痕后继续受保护。
        if CapturePrivacy.enabled { CapturePrivacy.mark(cgImage) }
        let controller = PinWindowController(cgImage: cgImage, initialFrame: frame, historyItemID: historyItemID) { [weak self] closed in
            guard let self, let index = self.controllers.firstIndex(where: { $0 === closed }) else { return }
            if let window = closed.window {
                self.closedPins.push(ClosedPinSnapshot(cgImage: cgImage, frame: window.frame,
                                                       geometry: closed.geometry, opacity: window.alphaValue,
                                                       historyItemID: historyItemID))
            }
            self.controllers.remove(at: index)
        }
        controllers.append(controller)
        allPinsHidden = false
        controller.showWindow(nil)
        return controller
    }

    /// 将当前剪贴板内容（图片 / 颜色代码 / 纯文本）贴图到屏幕最前端
    func pinFromClipboard() {
        let pb = NSPasteboard.general

        // 1. 优先尝试读取图片
        if let image = NSImage(pasteboard: pb),
           let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            HistoryManager.shared.record(cgImage: cgImage, source: .pin)
            pin(cgImage: cgImage)
            SoundFeedback.play(.pin)
            ToastHUD.shared.show(L10n.t("Pinned clipboard image", zh: "已贴出剪贴板图片"), symbol: "pin.fill", accent: .systemOrange)
            return
        }

        // 2. 尝试读取纯文本（若是 HEX/RGB 颜色值则生成精美色卡，否则生成高清文本便签卡）
        if let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            if let color = RGBAColor.parse(from: text),
               let swatchCG = Self.renderColorSwatchCard(color: color) {
                pin(cgImage: swatchCG)
                SoundFeedback.play(.pin)
                ToastHUD.shared.show(L10n.t("Pinned color swatch \(color.hexString)", zh: "已贴出色卡 \(color.hexString)"), symbol: "paintpalette.fill", accent: .systemCyan)
                return
            }

            if let textCG = Self.renderTextNoteCard(text: text) {
                pin(cgImage: textCG)
                SoundFeedback.play(.pin)
                ToastHUD.shared.show(L10n.t("Pinned text note", zh: "已贴出文本便签"), symbol: "note.text", accent: .systemOrange)
                return
            }
        }

        SoundFeedback.play(.error)
        ToastHUD.shared.show(L10n.t("No image or text to pin from the clipboard", zh: "剪贴板中没有可贴出的图片或文字"), symbol: "clipboard", accent: .systemOrange)
    }

    func pinTextCard(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let cg = Self.renderTextNoteCard(text: trimmed) else { return }
        pin(cgImage: cg)
        SoundFeedback.play(.pin)
    }

    func toggleAllPinsVisibility() {
        guard !controllers.isEmpty else {
            ToastHUD.shared.show(L10n.t("No pinned images", zh: "当前没有置顶贴图"), symbol: "pin.slash", accent: .secondaryLabelColor)
            return
        }
        allPinsHidden.toggle()
        for c in controllers {
            c.setPinVisible(!allPinsHidden)
        }
        ToastHUD.shared.show(allPinsHidden ? L10n.t("Hid all pins (\(controllers.count))", zh: "已隐藏全部贴图（\(controllers.count)）") : L10n.t("Restored all pins (\(controllers.count))", zh: "已恢复显示全部贴图（\(controllers.count)）"), symbol: "pin.fill", accent: .systemOrange)
    }

    func disableAllClickThrough() {
        for c in controllers where c.isClickThrough {
            c.setClickThrough(false)
        }
        ToastHUD.shared.show(L10n.t("Restored mouse interaction for all pins", zh: "已解除全部贴图的鼠标穿透"), symbol: "cursorarrow.rays", accent: .systemBlue)
    }

    func closeAllPins() {
        let list = controllers
        allPinsHidden = false
        for c in list {
            c.closePin()
        }
    }

    // MARK: - Clean-Room Card Renderers (Text Note & Color Swatch)

    private static func renderColorSwatchCard(color: RGBAColor) -> CGImage? {
        let scale: CGFloat = 2
        let w: CGFloat = 240
        let h: CGFloat = 148
        let img = NSImage(size: NSSize(width: w, height: h))
        img.lockFocus()
        defer { img.unlockFocus() }

        let bounds = NSRect(x: 0, y: 0, width: w, height: h)
        let bg = NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12)
        NSColor(calibratedWhite: 0.13, alpha: 1).setFill()
        bg.fill()

        let swatchRect = NSRect(x: 12, y: 58, width: w - 24, height: h - 70)
        let swatchPath = NSBezierPath(roundedRect: swatchRect, xRadius: 8, yRadius: 8)
        NSColor(cgColor: color.cgColor)?.setFill()
        swatchPath.fill()

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        (color.hexString as NSString).draw(at: NSPoint(x: 14, y: 30), withAttributes: titleAttrs)

        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.75)
        ]
        ("\(color.rgbString)  ·  \(color.hslString)" as NSString).draw(at: NSPoint(x: 14, y: 12), withAttributes: subAttrs)

        var proposed = NSRect(x: 0, y: 0, width: w * scale, height: h * scale)
        return img.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
    }

    private static func renderTextNoteCard(text: String) -> CGImage? {
        let maxTextWidth: CGFloat = 440
        let padding: CGFloat = 18
        let font = NSFont.systemFont(ofSize: 14.5, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(calibratedWhite: 0.95, alpha: 1),
            .paragraphStyle: paragraph
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let measured = attrStr.boundingRect(
            with: NSSize(width: maxTextWidth, height: 680),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )

        let cardW = min(max(ceil(measured.width) + padding * 2, 160), maxTextWidth + padding * 2)
        let cardH = min(max(ceil(measured.height) + padding * 2, 56), 720)

        let scale: CGFloat = 2
        let pixW = Int(cardW * scale)
        let pixH = Int(cardH * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixW,
            pixelsHigh: pixH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: cardW, height: cardH)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        defer { NSGraphicsContext.restoreGraphicsState() }

        let bounds = NSRect(x: 0, y: 0, width: cardW, height: cardH)
        let bgPath = NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10)
        NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.17, alpha: 0.98).setFill()
        bgPath.fill()

        NSColor.white.withAlphaComponent(0.16).setStroke()
        bgPath.lineWidth = 1
        bgPath.stroke()

        let textRect = NSRect(x: padding, y: padding, width: cardW - padding * 2, height: cardH - padding * 2)
        attrStr.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])

        return rep.cgImage
    }
}
