import SnapPinCore
import Foundation
import AppKit
import SwiftUI
import Vision
import CoreGraphics
import CoreImage

/// 基于 macOS 原生 Vision 的离线二维码 / 条形码识别服务
enum BarcodeService {
    struct DetectedCode: Sendable, Identifiable {
        let id = UUID()
        let symbology: String
        let payload: String

        var isWebURL: Bool {
            let lower = payload.lowercased()
            return lower.hasPrefix("http://") || lower.hasPrefix("https://")
        }
    }

    static func detectCodes(in cgImage: CGImage) async throws -> [DetectedCode] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNDetectBarcodesRequest()
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let items = (request.results ?? []).compactMap { obs -> DetectedCode? in
                        guard let text = obs.payloadStringValue, !text.isEmpty else { return nil }
                        let sym = obs.symbology.rawValue
                            .replacingOccurrences(of: "VNBarcodeSymbology", with: "")
                        return DetectedCode(symbology: sym, payload: text)
                    }
                    continuation.resume(returning: items)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 识别并弹出可点击编辑的精致结果浮窗（自动复制原文，支持直接修改内容、打开修改后的链接、重新复制或重新生成二维码贴图）
    @MainActor
    static func scanAndPresent(cgImage: CGImage) {
        Task {
            do {
                let codes = try await detectCodes(in: cgImage)
                guard !codes.isEmpty else {
                    SoundFeedback.play(.error)
                    ToastHUD.shared.show(L10n.t("No QR code or barcode found in this selection", zh: "选区内未检测到二维码或条形码"), symbol: "qrcode.viewfinder", accent: .systemOrange)
                    return
                }

                let combined = codes.map(\.payload).joined(separator: "\n")
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(combined, forType: .string)
                SoundFeedback.play(.copy)

                let title = codes.count == 1
                    ? L10n.t("Read \(codes[0].symbology) · Copied and ready to edit", zh: "识别到 \(codes[0].symbology)（已复制，可直接编辑）")
                    : L10n.t("Read \(codes.count) codes · Copied and ready to edit", zh: "识别到 \(codes.count) 个码（已复制，可直接编辑）")
                QRResultWindowController.shared.present(title: title, initialText: combined)
            } catch {
                SoundFeedback.play(.error)
                ToastHUD.shared.show(L10n.t("Could not read the QR code. \(error.localizedDescription)", zh: "二维码识别失败：\(error.localizedDescription)"), symbol: "exclamationmark.triangle.fill", accent: .systemRed)
            }
        }
    }

    /// 将编辑后的文本实时生成高清二维码 CGImage（支持二次编辑后贴回屏幕）
    static func generateQRCodeImage(from text: String, size: CGFloat = 320) -> CGImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator")
        else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = size / max(output.extent.width, 1)
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        return ctx.createCGImage(scaled, from: scaled.extent)
    }
}

/// 二维码/条形码识别结果可编辑悬浮窗（与翻译浮窗统一视觉中心定位与毛玻璃风格）
@MainActor
final class QRResultWindowController {
    static let shared = QRResultWindowController()

    private var panel: NSPanel?
    private let viewModel = QRResultViewModel()

    private init() {}

    func present(title: String, initialText: String) {
        viewModel.title = title
        viewModel.editableText = initialText

        let cardW: CGFloat = 440
        let cardH: CGFloat = 236
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let sf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let targetFrame = NSRect(
            x: sf.midX - cardW / 2,
            y: sf.minY + sf.height * 0.70 - cardH,
            width: cardW,
            height: cardH
        )

        if let existing = panel {
            existing.setFrame(targetFrame, display: true, animate: true)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: QRResultCardView(
            viewModel: viewModel,
            onClose: { [weak self] in self?.dismiss() }
        ))

        let p = QRResultPanel(
            contentRect: targetFrame,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .floating + 2
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.minSize = NSSize(width: 340, height: 180)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentViewController = hosting
        p.setFrame(targetFrame, display: true)
        panel = p

        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        panel?.orderOut(nil)
    }
}

private final class QRResultPanel: EscapePanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) {
        QRResultWindowController.shared.dismiss()
    }
}

@MainActor
private final class QRResultViewModel: ObservableObject {
    @Published var title: String = L10n.t("QR Code Results", zh: "二维码识别结果")
    @Published var editableText: String = ""

    var firstValidURL: URL? {
        let lines = editableText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for line in lines {
            let lower = line.lowercased()
            if (lower.hasPrefix("http://") || lower.hasPrefix("https://")), let url = URL(string: line) {
                return url
            }
        }
        return nil
    }

    func copyEditedText() {
        let content = editableText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(content, forType: .string)
        SoundFeedback.play(.copy)
        ToastHUD.shared.show(L10n.t("Copied the edited content (\(content.count) characters)", zh: "已复制编辑后的内容（\(content.count) 字）"))
    }

    func openLinkIfValid() {
        guard let url = firstValidURL else { return }
        NSWorkspace.shared.open(url)
    }

    func pinRegeneratedQRCode() {
        let content = editableText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, let qrCG = BarcodeService.generateQRCodeImage(from: content, size: 320) else { return }
        PinManager.shared.pin(cgImage: qrCG)
        SoundFeedback.play(.pin)
        ToastHUD.shared.show(L10n.t("Generated and pinned a new QR code from the edited content", zh: "已按编辑后内容生成新二维码并贴图"), symbol: "qrcode", accent: .systemCyan)
    }
}

private struct QRResultCardView: View {
    @ObservedObject var viewModel: QRResultViewModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 可拖拽标题栏
            HStack(spacing: 8) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(SnapPinTheme.accent)
                Text(viewModel.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(SnapPinTheme.subtleFill, in: Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("Close (Esc)", zh: "关闭 (Esc)"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(QRWindowDragHandle())

            Divider()

            // 直接点击可编辑的识别内容区
            TextEditor(text: $viewModel.editableText)
                .font(.system(size: 13.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // 底部操作栏（支持打开修改后链接、重新生成二维码贴图、复制修改后内容）
            HStack(spacing: 6) {
                if viewModel.firstValidURL != nil {
                    Button {
                        viewModel.openLinkIfValid()
                    } label: {
                        Label(L10n.t("Open Link", zh: "打开链接"), systemImage: "safari")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    viewModel.pinRegeneratedQRCode()
                    onClose()
                } label: {
                    Label(L10n.t("Pin New QR Code", zh: "生成新码贴图"), systemImage: "qrcode")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help(L10n.t("Generate and pin a QR code with the edited text", zh: "把修改后的文字重新生成二维码并贴到屏幕"))

                Spacer()

                Button {
                    viewModel.copyEditedText()
                    onClose()
                } label: {
                    Label(L10n.t("Copy Content", zh: "复制内容"), systemImage: "doc.on.doc")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(viewModel.editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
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

private struct QRWindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

private struct QRBackdropEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
