import AppKit
import SnapPinCore

@MainActor
final class CaptureSizeEditor: NSView, NSTextFieldDelegate {
    private var inputOrigin: CGPoint
    private let limits: CGRect
    private let scale: CGFloat
    private var panelDragOffset: CGPoint?
    private let header = NSTextField(labelWithString: L10n.t("Selection size", zh: "选区尺寸"))
    private let widthField = NSTextField()
    private let heightField = NSTextField()
    private let ratioPicker = NSPopUpButton()
    private let presets: [(String, CGFloat?)] = [
        (L10n.t("Unlocked", zh: "自由比例"), nil),
        (L10n.t("16:9 Widescreen", zh: "16:9 横屏"), 16.0 / 9.0),
        (L10n.t("4:3 Slide", zh: "4:3 幻灯片"), 4.0 / 3.0),
        (L10n.t("1:1 Square", zh: "1:1 正方形"), 1),
        (L10n.t("3:4 Portrait", zh: "3:4 竖图"), 3.0 / 4.0),
        (L10n.t("9:16 Phone", zh: "9:16 手机"), 9.0 / 16.0)
    ]

    private(set) var previewRect: CGRect
    var ratio: CGFloat? { presets[ratioPicker.indexOfSelectedItem].1 }
    var onChange: (() -> Void)?
    var onFinish: ((Bool) -> Void)?

    init(selection: CGRect, limits: CGRect, scale: CGFloat, aspectRatio: CGFloat?) {
        self.inputOrigin = selection.origin
        self.previewRect = selection
        self.limits = limits
        self.scale = scale
        let size = CGSize(width: 296, height: 151)
        let safeBounds = limits.insetBy(dx: 12, dy: 12)
        let gap: CGFloat = 14
        let centeredX = selection.midX - size.width / 2
        let centeredY = selection.midY - size.height / 2
        let origins = [
            CGPoint(x: centeredX, y: selection.minY - size.height - gap),
            CGPoint(x: centeredX, y: selection.maxY + gap),
            CGPoint(x: selection.maxX + gap, y: centeredY),
            CGPoint(x: selection.minX - size.width - gap, y: centeredY)
        ]
        let frame = origins.lazy
            .map { CoordinateConverter.clampRect(CGRect(origin: $0, size: size), inside: safeBounds) }
            .first { !$0.intersects(selection.insetBy(dx: -gap + 1, dy: -gap + 1)) }
            ?? CoordinateConverter.clampRect(
                CGRect(x: centeredX, y: centeredY, width: size.width, height: size.height), inside: safeBounds)
        super.init(frame: frame)

        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.shadowOpacity = 0.26
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: -4)

        header.frame = CGRect(x: 14, y: 118, width: 268, height: 20)
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        addSubview(header)

        addField(widthField, label: L10n.t("Width (px)", zh: "宽度（像素）"), x: 14)
        addField(heightField, label: L10n.t("Height (px)", zh: "高度（像素）"), x: 155)
        widthField.stringValue = pixelText(selection.width)
        heightField.stringValue = pixelText(selection.height)

        ratioPicker.frame = CGRect(x: 14, y: 14, width: 114, height: 25)
        ratioPicker.addItems(withTitles: presets.map(\.0))
        ratioPicker.setAccessibilityLabel(L10n.t("Aspect ratio", zh: "长宽比"))
        ratioPicker.target = self
        ratioPicker.action = #selector(ratioChanged)
        if let aspectRatio, let index = presets.firstIndex(where: { $0.1 == aspectRatio }) {
            ratioPicker.selectItem(at: index)
        }
        addSubview(ratioPicker)

        let cancel = NSButton(title: L10n.t("Cancel", zh: "取消"), target: self, action: #selector(cancelEditing))
        cancel.frame = CGRect(x: 140, y: 14, width: 68, height: 25)
        cancel.keyEquivalent = "\u{1b}"
        addSubview(cancel)
        let apply = NSButton(title: L10n.t("Apply", zh: "应用"), target: self, action: #selector(applyEditing))
        apply.frame = CGRect(x: 213, y: 14, width: 68, height: 25)
        apply.keyEquivalent = "\r"
        addSubview(apply)

        widthField.nextKeyView = heightField
        heightField.nextKeyView = ratioPicker
        ratioPicker.nextKeyView = cancel
        cancel.nextKeyView = apply
        apply.nextKeyView = widthField
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func focusWidth() {
        window?.makeFirstResponder(widthField)
        widthField.selectText(nil)
    }

    private var titleBar: CGRect {
        CGRect(x: 0, y: 112, width: bounds.width, height: bounds.height - 112)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return titleBar.contains(convert(point, from: superview)) ? self : hit
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(titleBar, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard let superview, titleBar.contains(convert(event.locationInWindow, from: nil)) else { return }
        let point = superview.convert(event.locationInWindow, from: nil)
        panelDragOffset = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let superview, let panelDragOffset else { return }
        let point = superview.convert(event.locationInWindow, from: nil)
        let moved = CGRect(x: point.x - panelDragOffset.x, y: point.y - panelDragOffset.y,
            width: frame.width, height: frame.height)
        setFrameOrigin(CoordinateConverter.clampRect(moved, inside: limits).origin)
    }

    override func mouseUp(with event: NSEvent) {
        guard panelDragOffset != nil else { return }
        panelDragOffset = nil
        NSCursor.openHand.set()
    }

    private func addField(_ field: NSTextField, label: String, x: CGFloat) {
        let caption = NSTextField(labelWithString: label)
        caption.frame = CGRect(x: x, y: 92, width: 126, height: 18)
        caption.textColor = .secondaryLabelColor
        addSubview(caption)
        field.frame = CGRect(x: x, y: 60, width: 126, height: 26)
        field.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        field.setAccessibilityLabel(label)
        field.delegate = self
        addSubview(field)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        updatePreview(from: field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.cancelOperation(_:)): cancelEditing()
        case #selector(NSResponder.insertNewline(_:)): applyEditing()
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            let field = control === widthField ? widthField : heightField
            let points = field === widthField ? previewRect.width : previewRect.height
            let step = command == #selector(NSResponder.moveUp(_:)) ? 1 : -1
            let pixels = max(1, Int((points * scale).rounded()) + step)
            updatePreview(from: field, pixels: pixels)
            synchronizeFields()
        default: return false
        }
        return true
    }

    @objc private func ratioChanged() {
        updatePreview(from: widthField, pixels: Int(pixelText(previewRect.width)))
        synchronizeFields()
    }

    private func updatePreview(from field: NSTextField, pixels: Int? = nil) {
        guard let pixels = pixels ?? Int(field.stringValue), pixels > 0 else { return }
        let editsWidth = field === widthField
        let dimension = CGFloat(pixels) / scale
        var width = editsWidth ? dimension : previewRect.width
        var height = editsWidth ? previewRect.height : dimension
        if let ratio {
            if editsWidth {
                width = min(width, limits.width, limits.height * ratio)
                height = width / ratio
            } else {
                height = min(height, limits.height, limits.width / ratio)
                width = height * ratio
            }
        }
        previewRect = CoordinateConverter.clampRect(
            CGRect(origin: inputOrigin, size: CGSize(width: width, height: height)), inside: limits)
        if editsWidth { heightField.stringValue = pixelText(previewRect.height) }
        else { widthField.stringValue = pixelText(previewRect.width) }
        onChange?()
    }

    func resize(using handle: ResizeHandle, to point: CGPoint, from original: CGRect) {
        var next = handle.resizedRect(from: original, to: point, bounds: limits)
        if let ratio {
            let anchor = CGPoint(x: 2 * original.midX - handle.center(in: original).x,
                y: 2 * original.midY - handle.center(in: original).y)
            let vertical = handle == .top || handle == .bottom
            let horizontal = handle == .left || handle == .right
            let heightAsWidth = next.height * ratio
            let followsHeight = vertical || (!horizontal
                && abs(heightAsWidth - original.width) > abs(next.width - original.width))
            let width = min(followsHeight ? heightAsWidth : next.width, limits.width, limits.height * ratio)
            let height = width / ratio
            let x = vertical ? anchor.x - width / 2 : (point.x < anchor.x ? anchor.x - width : anchor.x)
            let y = horizontal ? anchor.y - height / 2 : (point.y < anchor.y ? anchor.y - height : anchor.y)
            next = CoordinateConverter.clampRect(CGRect(x: x, y: y, width: width, height: height), inside: limits)
        }
        previewRect = next
        inputOrigin = next.origin
        synchronizeFields()
        onChange?()
    }

    private func synchronizeFields() {
        for (field, points) in [(widthField, previewRect.width), (heightField, previewRect.height)] {
            let text = pixelText(points)
            if let editor = field.currentEditor(), editor.string != text {
                editor.string = text
                editor.selectedRange = NSRange(location: 0, length: text.utf16.count)
            }
            field.stringValue = text
        }
    }

    private func pixelText(_ points: CGFloat) -> String { String(Int((points * scale).rounded())) }

    @objc private func cancelEditing() { onFinish?(false) }
    @objc private func applyEditing() { onFinish?(true) }
}
