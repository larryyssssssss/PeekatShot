import SwiftUI
import AppKit
import SnapPinCore

@MainActor
final class CollageController: NSObject, ObservableObject, NSWindowDelegate {
    struct Entry: Identifiable {
        let id = UUID()
        let image: CGImage
        var size: CGSize { CGSize(width: image.width, height: image.height) }
    }
    static let shared = CollageController()
    @Published var entries: [Entry] = []
    @Published var horizontal = false
    @Published var gap = 8
    @Published var background = 1
    @Published var warning: String?
    @Published var rendering = false
    private var window: NSWindow?

    func show(items: [HistoryItem] = []) {
        if window == nil {
            let win = EscapeWindow(contentViewController: NSHostingController(rootView: CollageView()))
            win.title = L10n.t("PeekatShot · Collage", zh: "PeekatShot · 多图拼接")
            win.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            win.setContentSize(NSSize(width: 820, height: 540))
            win.minSize = NSSize(width: 760, height: 420)
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.center()
            window = win
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard !items.isEmpty else { return }
        guard !rendering else { NSSound.beep(); return }
        let sizes = entries.map(\.size) + items.map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) }
        guard canAdd(sizes) else { return }
        let new = items.compactMap { HistoryManager.shared.loadCGImage(for: $0) }
        guard new.count == items.count else { warning = L10n.t("Some original images are unavailable. Select them again.", zh: "部分原图不可用，请重新选择"); return }
        entries += new.map(Entry.init(image:))
    }

    private func canAdd(_ sizes: [CGSize]) -> Bool {
        guard sizes.count <= 64, sizes.reduce(0, { $0 + $1.width * $1.height }) <= CGFloat(Collage.pixelLimit) else {
            warning = L10n.t("Use up to 64 images and 32 million pixels total. Remove some images to continue.", zh: "最多 64 张，总像素最多 3200 万。请减少图片。")
            return false
        }
        warning = nil
        return true
    }

    func windowWillClose(_ notification: Notification) {
        entries.removeAll()
        warning = nil
    }

    func capture() {
        let coordinator = CaptureCoordinator.shared
        guard !coordinator.isActive else { return }
        window?.orderOut(nil)
        HistoryWindowController.shared.hideForCapture()
        Task {
            try? await Task.sleep(for: .milliseconds(160))
            coordinator.startCapture(mode: .regionPicker { capture, rect in
                let pixels = CoordinateConverter.viewLocalToImagePixelRect(localRect: rect, scaleFactor: capture.scaleFactor,
                    imagePixelWidth: capture.cgImage.width, imagePixelHeight: capture.cgImage.height)
                guard self.canAdd(self.entries.map(\.size) + [pixels.size]),
                      let crop = capture.cgImage.cropping(to: pixels),
                      let copy = Collage.render([crop], horizontal: false, gap: 0, background: nil) else { return }
                CapturePrivacy.inherit(capture.cgImage, to: copy)
                self.entries.append(Entry(image: copy))
            })
            while coordinator.isActive { try? await Task.sleep(for: .milliseconds(150)) }
            show()
        }
    }

    func export(save: Bool) {
        let images = entries.map(\.image), axis = horizontal, space = gap
        let color = background == 0 ? nil : CGColor(gray: background == 1 ? 1 : 0, alpha: 1)
        rendering = true
        Task {
            let output = await Task.detached(priority: .userInitiated) {
                Collage.render(images, horizontal: axis, gap: space, background: color)
            }.value
            rendering = false
            guard window?.isVisible == true, entries.count == images.count else { return }
            guard let output else { warning = L10n.t("Could not create the collage. Reduce the number of images or the spacing.", zh: "无法创建拼图，请减少图片或间距"); return }
            Self.finishExport(output, images: images, history: .shared) { image in
                if save { return CaptureCoordinator.presentSavePanel(for: image) }
                guard Self.copyCollage(image) else {
                    self.warning = L10n.t("Could not copy the collage.", zh: "无法复制拼图")
                    return false
                }
                SoundFeedback.play(.copy)
                ToastHUD.shared.show(L10n.t("Collage copied", zh: "拼图已复制"))
                return true
            }
        }
    }

    static func finishExport(_ output: CGImage, images: [CGImage], history: HistoryManager,
                             deliver: (CGImage) -> Bool) {
        if images.contains(where: CapturePrivacy.isPrivate) { CapturePrivacy.mark(output) }
        guard deliver(output) else { return }
        history.record(cgImage: output, source: .screenshot)
    }

    // CaptureCoordinator 的复制方法不返回写入结果。保留两种格式，任一种成功即可。
    private static func copyCollage(_ image: CGImage) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        let png = rep.representation(using: .png, properties: [:])
        let tiff = rep.tiffRepresentation
        guard png != nil || tiff != nil else { return false }
        let board = NSPasteboard.general
        board.clearContents()
        let wrotePNG = png.map { board.setData($0, forType: .png) } ?? false
        let wroteTIFF = tiff.map { board.setData($0, forType: .tiff) } ?? false
        return wrotePNG || wroteTIFF
    }
}

private struct CollageView: View {
    @ObservedObject var model = CollageController.shared
    var body: some View {
        let plan = Collage.layout(model.entries.map(\.size), horizontal: model.horizontal, gap: model.gap)
        VStack(spacing: 14) {
            HStack {
                Picker("", selection: $model.horizontal) {
                    Text(L10n.t("Vertical", zh: "纵向")).tag(false)
                    Text(L10n.t("Horizontal", zh: "横向")).tag(true)
                }.pickerStyle(.segmented).frame(width: 160)
                Stepper(L10n.t("Spacing \(model.gap) px", zh: "间距 \(model.gap) px"), value: $model.gap, in: 0...128).fixedSize()
                Picker(L10n.t("Background", zh: "背景"), selection: $model.background) {
                    Text(L10n.t("Transparent", zh: "透明")).tag(0)
                    Text(L10n.t("White", zh: "白色")).tag(1)
                    Text(L10n.t("Black", zh: "黑色")).tag(2)
                }.fixedSize()
                Spacer()
                Button(L10n.t("Select from History", zh: "历史多选")) { HistoryWindowController.shared.show() }
                Button(L10n.t("＋ Capture Again", zh: "＋ 继续截图")) { model.capture() }
            }
            HStack {
                List {
                    ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                        HStack {
                            Text("\(index + 1)").monospacedDigit()
                            Image(decorative: entry.image, scale: 1).resizable().scaledToFit().frame(width: 66, height: 44)
                            Spacer()
                            Button { model.entries.swapAt(index, index-1) } label: { Image(systemName:"arrow.up") }.disabled(index == 0)
                            Button { model.entries.swapAt(index, index+1) } label: { Image(systemName:"arrow.down") }.disabled(index+1 == model.entries.count)
                            Button { model.entries.remove(at: index); model.warning = nil } label: { Image(systemName:"minus.circle") }
                        }.buttonStyle(.borderless)
                    }.onMove { model.entries.move(fromOffsets: $0, toOffset: $1) }
                }.frame(width: 230)
                if let plan {
                    GeometryReader { geo in
                        let scale = min(geo.size.width / plan.size.width, geo.size.height / plan.size.height)
                        ZStack(alignment: .topLeading) {
                            [Color.clear, .white, .black][model.background]
                            ForEach(Array(zip(model.entries, plan.frames)), id: \.0.id) { entry, frame in
                                Image(decorative: entry.image, scale: 1).resizable()
                                    .frame(width: frame.width*scale, height: frame.height*scale)
                                    .offset(x: frame.minX*scale, y: (plan.size.height-frame.maxY)*scale)
                            }
                        }.frame(width: plan.size.width*scale, height: plan.size.height*scale)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }.padding().background(.quaternary)
                } else {
                    Text(model.entries.isEmpty ? L10n.t("Take another screenshot, or select multiple images in History with ⌘ or ⇧ and click Collage.", zh: "继续截图，或在历史中按 ⌘ / ⇧ 多选并点击「拼图」") : L10n.t("The canvas is too large. Change its direction, reduce spacing, or remove images.", zh: "画布过大，请切换方向、减小间距或移除图片"))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            HStack {
                if let warning = model.warning { Text(warning).foregroundStyle(.orange) }
                else if let size = plan?.size { Text(L10n.t("\(model.entries.count) images · \(Int(size.width)) × \(Int(size.height)) px", zh: "\(model.entries.count) 张 · \(Int(size.width)) × \(Int(size.height)) px")) }
                Spacer()
                if model.rendering { ProgressView().controlSize(.small) }
                Button(L10n.t("Save As", zh: "另存为")) { model.export(save: true) }.disabled(plan == nil)
                Button(L10n.t("Copy Collage", zh: "复制拼图")) { model.export(save: false) }.buttonStyle(.borderedProminent).disabled(plan == nil)
            }
        }.padding().disabled(model.rendering)
    }
}
