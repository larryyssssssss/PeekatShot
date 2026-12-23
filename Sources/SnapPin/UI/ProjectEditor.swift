import AppKit
import SnapPinCore
import ImageIO
import UniformTypeIdentifiers

@MainActor
enum ProjectEditor {
    static func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff]
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { open(url: url) }
    }

    static func clipboard() {
        guard let ns = NSImage(pasteboard: .general),
              let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            ToastHUD.shared.show(L10n.t("No image on the clipboard", zh: "剪贴板没有图片"))
            return
        }
        show(cg)
    }

    static func decode(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 64000000 / h else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(w,h)]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func open(url: URL) {
        guard let image = decode(url) else { ToastHUD.shared.show(L10n.t("The image could not be read or exceeds 64 million pixels", zh: "无法读取或图片超过 6400 万像素")); return }
        show(image, original: url)
    }

    static func open(item: HistoryItem) {
        let manager = HistoryManager.shared
        let original = manager.imageURL(for: item)
        if let project = manager.project(for: item) {
            show(project.base, items: project.items, original: original)
        } else if let image = manager.loadCGImage(for: item) {
            show(image, original: original)
            ToastHUD.shared.show(L10n.t("Opened a flattened image. You can add new annotations.", zh: "当前为成图，可添加新标注"))
        } else { ToastHUD.shared.show(L10n.t("The image is unavailable", zh: "图片已不可用")) }
    }

    static func show(_ image: CGImage, items: [AnnotationItem] = [], original: URL? = nil) {
        if CapturePrivacy.enabled { CapturePrivacy.mark(image) }
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let controller = PinAnnotationWindowController(cgImage: image, anchorFrame: screen.insetBy(dx: 60, dy: 70), items: items, standalone: true, original: original) { rendered in
            CaptureCoordinator.copyImageToPasteboard(rendered)
            HistoryManager.shared.record(cgImage: rendered, source: .screenshot)
            ToastHUD.shared.show(L10n.t("Copied the edited image", zh: "编辑副本已复制"))
        }
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }
}
