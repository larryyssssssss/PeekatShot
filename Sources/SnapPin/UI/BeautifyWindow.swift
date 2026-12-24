import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import SnapPinCore

/// 截图美化与水印工作室窗口控制器（对标 Xnapper / Shots.so：深色沉浸画布 + 高级低饱和渐变 + 玻璃描边 + 文字/图片水印）
@MainActor
final class BeautifyWindowController {
    static let shared = BeautifyWindowController()

    private var window: NSWindow?
    private let viewModel = BeautifyViewModel()

    private init() {}

    func present(cgImage: CGImage) {
        viewModel.load(source: cgImage)

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: BeautifyStudioView(viewModel: viewModel).tint(SnapPinTheme.accent))
        let win = EscapeWindow(contentViewController: hosting)
        win.title = L10n.t("PeekatShot · Screenshot Studio", zh: "PeekatShot · 截图美化与水印工作室")
        win.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        win.setContentSize(NSSize(width: 960, height: 630))
        win.minSize = NSSize(width: 780, height: 520)
        win.isReleasedWhenClosed = false
        SnapPinTheme.configureWindow(win)
        win.center()
        window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private final class BeautifyViewModel: ObservableObject {
    @Published var options = BeautifyOptions() {
        didSet { rerender() }
    }
    @Published var previewImage: NSImage?
    @Published var outputDimensions: String = ""
    @Published var watermarkImageName: String = ""

    private var sourceCGImage: CGImage?
    private var watermarkCGImage: CGImage?
    private var renderedCGImage: CGImage?

    func load(source: CGImage) {
        self.sourceCGImage = source
        rerender()
    }

    func pickWatermarkImage() {
        let panel = NSOpenPanel()
        panel.title = L10n.t("Choose a watermark or logo (transparent PNG recommended)", zh: "选择水印图片 / Logo（推荐透明底 PNG）")
        panel.allowedContentTypes = [.png, .jpeg, .webP, .tiff]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url,
           let nsImg = NSImage(contentsOf: url),
           let cg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            watermarkCGImage = cg
            watermarkImageName = url.lastPathComponent
            options.watermark.mode = .image
            rerender()
        }
    }

    func clearWatermarkImage() {
        watermarkCGImage = nil
        watermarkImageName = ""
        rerender()
    }

    private func rerender() {
        guard let source = sourceCGImage,
              let out = BeautifyRenderer.render(
                source: source,
                options: options,
                watermarkImage: watermarkCGImage
              )
        else { return }
        CapturePrivacy.inherit(source, to: out)
        self.renderedCGImage = out
        self.previewImage = NSImage(cgImage: out, size: NSSize(width: out.width, height: out.height))
        self.outputDimensions = "\(out.width) × \(out.height) px"
    }

    func copyResult() {
        guard let img = renderedCGImage else { return }
        CaptureCoordinator.copyImageToPasteboard(img)
        HistoryManager.shared.record(cgImage: img, source: .screenshot)
        SoundFeedback.play(.copy)
        ToastHUD.shared.show(L10n.t("Copied image (\(outputDimensions))", zh: "已复制成品图（\(outputDimensions)）"))
    }

    func pinResult() {
        guard let img = renderedCGImage else { return }
        let recorded = HistoryManager.shared.record(cgImage: img, source: .pin)
        PinManager.shared.pin(cgImage: img, historyItemID: recorded?.id)
        SoundFeedback.play(.pin)
    }

    func saveResult() {
        guard let img = renderedCGImage else { return }
        if CaptureCoordinator.presentSavePanel(for: img) { HistoryManager.shared.record(cgImage: img, source: .screenshot) }
    }
}

private struct BeautifyStudioView: View {
    enum InspectorTab: String, CaseIterable, Identifiable {
        case style
        case watermark
        var id: String { rawValue }

        var title: String {
            switch self {
            case .style: return L10n.t("Style", zh: "套壳美化")
            case .watermark: return L10n.t("Watermark", zh: "水印防盗")
            }
        }
    }

    @ObservedObject var viewModel: BeautifyViewModel
    @State private var activeTab: InspectorTab = .style

    private let watermarkColors: [(String, RGBAColor)] = [
        (L10n.t("White", zh: "纯白"), RGBAColor(r: 255, g: 255, b: 255)),
        (L10n.t("Charcoal", zh: "炭黑"), RGBAColor(r: 24, g: 26, b: 32)),
        (L10n.t("Sky Blue", zh: "青蓝"), RGBAColor(r: 56, g: 189, b: 248)),
        (L10n.t("Warm Gold", zh: "暖金"), RGBAColor(r: 250, g: 204, b: 21))
    ]

    var body: some View {
        HStack(spacing: 0) {
            // 左侧：深色沉浸棋盘格预览画布
            ZStack {
                StudioCheckerboardBackground()

                if let img = viewModel.previewImage {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .shadow(color: .black.opacity(0.42), radius: 22, y: 10)
                        .padding(32)
                }

                // 顶部悬浮分辨率胶囊
                VStack {
                    HStack {
                        Spacer()
                        HStack(spacing: 6) {
                            Circle()
                                .fill(SnapPinTheme.accent)
                                .frame(width: 6, height: 6)
                            Text(viewModel.outputDimensions)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(.primary)
                            if viewModel.options.watermark.mode != .none {
                                Text(L10n.t("· Watermark enabled", zh: "· 已启用水印"))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(SnapPinTheme.accent)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().stroke(SnapPinTheme.cardBorder, lineWidth: 0.75))
                        Spacer()
                    }
                    .padding(.top, 14)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // 右侧：精致双 Tab 参数面板（跟随系统主题）
            VStack(spacing: 0) {
                Picker("", selection: $activeTab) {
                    ForEach(InspectorTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

                Divider()

                ScrollView {
                    if activeTab == .style {
                        styleInspector
                    } else {
                        watermarkInspector
                    }
                }

                Divider()

                // 底部统一高质感交付栏
                HStack(spacing: 8) {
                    Button {
                        viewModel.pinResult()
                    } label: {
                        Label(L10n.t("Pin Image", zh: "贴图"), systemImage: "pin.fill")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                    Button {
                        viewModel.saveResult()
                    } label: {
                        Label(L10n.t("Save", zh: "保存"), systemImage: "square.and.arrow.down")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .keyboardShortcut("s", modifiers: .command)

                    Spacer()

                    Button {
                        viewModel.copyResult()
                    } label: {
                        Label(L10n.t("Copy", zh: "复制成品"), systemImage: "doc.on.doc")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut("c", modifiers: .command)
                }
                .padding(14)
                .background(SnapPinTheme.secondarySurface)
            }
            .frame(width: 318)
            .background(SnapPinTheme.windowBackground)
        }
    }

    // MARK: - Tab 1: 套壳美化

    private var styleInspector: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("Background", zh: "高级质感背景"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                    ForEach(BeautifyOptions.Preset.allCases) { preset in
                        PresetSwatchCard(
                            preset: preset,
                            isSelected: viewModel.options.preset == preset
                        ) {
                            viewModel.options.preset = preset
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("Frame Style", zh: "外框样式"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Picker("", selection: $viewModel.options.frameStyle) {
                    ForEach(BeautifyOptions.FrameStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if viewModel.options.frameStyle == .macOSChrome {
                    TextField(L10n.t("Optional window title", zh: "可选：窗口标题栏文字（留空不显示）"), text: $viewModel.options.windowTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("Aspect Ratio", zh: "画布比例"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Picker("", selection: $viewModel.options.aspectRatio) {
                    ForEach(BeautifyOptions.AspectRatio.allCases) { ratio in
                        Text(ratio.title).tag(ratio)
                    }
                }
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.t("Image Settings", zh: "细节参数"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                studioSlider(title: L10n.t("Padding", zh: "四周留白"), value: $viewModel.options.padding, range: 0...140, unit: "pt")
                studioSlider(title: L10n.t("Corner Radius", zh: "截图圆角"), value: $viewModel.options.cornerRadius, range: 0...36, unit: "pt")
                studioSlider(title: L10n.t("Shadow Radius", zh: "双层阴影"), value: $viewModel.options.shadowRadius, range: 0...60, unit: "pt")
            }
        }
        .padding(16)
    }

    // MARK: - Tab 2: 水印防盗

    private var watermarkInspector: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("Watermark Type", zh: "水印类型"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Picker("", selection: $viewModel.options.watermark.mode) {
                    ForEach(WatermarkOptions.Mode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if viewModel.options.watermark.mode == .none {
                VStack(alignment: .leading, spacing: 6) {
                    Label(L10n.t("Add a text or image watermark", zh: "支持文字署名与图片 Logo 水印"), systemImage: "checkmark.shield")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SnapPinTheme.hudCyan)
                    Text(L10n.t("Tile your watermark across the image, or position it in a corner or in the center.", zh: "可选择「全图斜向平铺」防盗图，或「五方位角落署名」用于发小红书、博客、文档分享。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SnapPinTheme.subtleFill, in: RoundedRectangle(cornerRadius: 8))
            } else {
                // 文字水印专属配置
                if viewModel.options.watermark.mode == .text {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("Watermark Text", zh: "水印文字"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        TextField(L10n.t("For example: @yourname · Internal use only", zh: "例如：@你的昵称 · 仅供内部参考"), text: $viewModel.options.watermark.text)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("Text Color", zh: "文字颜色"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        HStack(spacing: 8) {
                            ForEach(watermarkColors, id: \.0) { label, color in
                                let selected = viewModel.options.watermark.color == color
                                Button {
                                    viewModel.options.watermark.color = color
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(Color(cgColor: color.cgColor))
                                            .frame(width: 11, height: 11)
                                            .overlay(Circle().stroke(SnapPinTheme.cardBorder, lineWidth: 0.75))
                                        Text(label)
                                            .font(.system(size: 11))
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(selected ? SnapPinTheme.accent.opacity(0.20) : SnapPinTheme.subtleFill, in: RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? SnapPinTheme.accent : Color.clear, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    studioSlider(title: L10n.t("Font Size", zh: "字号大小"), value: $viewModel.options.watermark.fontSize, range: 12...48, unit: "pt")
                }

                // 图片 Logo 水印专属配置
                if viewModel.options.watermark.mode == .image {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("Watermark Image or Logo", zh: "水印图片 / Logo"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        HStack(spacing: 8) {
                            Button {
                                viewModel.pickWatermarkImage()
                            } label: {
                                Label(viewModel.watermarkImageName.isEmpty ? L10n.t("Choose Image…", zh: "选择本地图片...") : L10n.t("Replace Image…", zh: "更换图片..."), systemImage: "photo.badge.plus")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            if !viewModel.watermarkImageName.isEmpty {
                                Text(viewModel.watermarkImageName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    viewModel.clearWatermarkImage()
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }

                    studioSlider(
                        title: L10n.t("Image Size", zh: "图片占比"),
                        value: Binding(
                            get: { viewModel.options.watermark.imageScale * 100 },
                            set: { viewModel.options.watermark.imageScale = $0 / 100 }
                        ),
                        range: 6...42,
                        unit: "%"
                    )
                }

                // 公共排布与透明度配置
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("Placement", zh: "排布位置"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Picker("", selection: $viewModel.options.watermark.layout) {
                        ForEach(WatermarkOptions.Layout.allCases) { layout in
                            Text(layout.title).tag(layout)
                        }
                    }
                    .labelsHidden()
                }

                studioSlider(
                    title: L10n.t("Opacity", zh: "透明度"),
                    value: Binding(
                        get: { viewModel.options.watermark.opacity * 100 },
                        set: { viewModel.options.watermark.opacity = $0 / 100 }
                    ),
                    range: 10...100,
                    unit: "%"
                )

                if viewModel.options.watermark.layout == .tiled {
                    studioSlider(title: L10n.t("Tile Spacing", zh: "平铺间距"), value: $viewModel.options.watermark.tileSpacing, range: 80...320, unit: "pt")
                    studioSlider(title: L10n.t("Rotation", zh: "倾斜角度"), value: $viewModel.options.watermark.angleDegrees, range: -60...60, unit: "°")
                }
            }
        }
        .padding(16)
    }

    private func studioSlider(title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(Int(value.wrappedValue.rounded())) \(unit)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
                .controlSize(.small)
        }
    }
}

private struct StudioCheckerboardBackground: View {
    var body: some View {
        Canvas { ctx, size in
            let tile: CGFloat = 14
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(nsColor: .underPageBackgroundColor)))
            let alt = Color.primary.opacity(0.045)
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x: CGFloat = (row % 2 == 0) ? 0 : tile
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: y, width: tile, height: tile)), with: .color(alt))
                    x += tile * 2
                }
                y += tile
                row += 1
            }
        }
    }
}

private struct PresetSwatchCard: View {
    let preset: BeautifyOptions.Preset
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 4) {
                ZStack {
                    if preset == .transparent {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(SnapPinTheme.subtleFill)
                            .overlay(
                                Image(systemName: "checkerboard.rectangle")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.secondary)
                            )
                    } else {
                        let (c1, c2) = preset.gradientColors
                        RoundedRectangle(cornerRadius: 8)
                            .fill(
                                LinearGradient(
                                    colors: [Color(cgColor: c1.cgColor), Color(cgColor: c2.cgColor)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                }
                .frame(height: 32)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? SnapPinTheme.accent : SnapPinTheme.cardBorder, lineWidth: isSelected ? 2 : 0.75)
                )

                Text(preset.title)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}
