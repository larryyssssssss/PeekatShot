import Foundation
import AppKit
import SwiftUI
import SnapPinCore

/// 离线 OCR 识别结果工作室窗口控制器：
/// - 深色沉浸式双栏对照（左：可折叠原图高清对照；右：智能分段可编辑正文）
/// - 内置「智能分段 / 原换行」一键切换（接入 OCRTextReflow，自动合并视觉软折行）
/// - 内置「查找与替换」「清理空行/空格」「语音朗读」「转表格」「一键翻译」「贴便签」
@MainActor
final class OCRResultWindowController {
    static let shared = OCRResultWindowController()

    private var window: NSWindow?
    private let viewModel = OCRResultViewModel()

    private init() {}

    func present(cgImage: CGImage, result: OCRService.OCRResult, historyItemID: UUID?) {
        viewModel.load(cgImage: cgImage, result: result, historyItemID: historyItemID)

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: OCRResultStudioView(viewModel: viewModel).tint(SnapPinTheme.accent))
        let win = EscapeWindow(contentViewController: hosting)
        win.title = L10n.t("PeekatShot · Offline OCR", zh: "PeekatShot · 离线 OCR 识字")
        win.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        win.setContentSize(NSSize(width: 800, height: 500))
        win.minSize = NSSize(width: 660, height: 360)
        win.isReleasedWhenClosed = false
        SnapPinTheme.configureWindow(win)
        win.level = .floating

        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        if let sf = screen?.visibleFrame {
            win.setFrameOrigin(NSPoint(x: sf.midX - 400, y: sf.minY + sf.height * 0.72 - 500))
        } else {
            win.center()
        }
        window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private final class OCRResultViewModel: ObservableObject {
    enum LayoutMode: String, CaseIterable, Identifiable {
        case smartReflow
        case rawLines
        var id: String { rawValue }

        var title: String {
            switch self {
            case .smartReflow: return L10n.t("Smart Reflow", zh: "智能分段")
            case .rawLines: return L10n.t("Keep Lines", zh: "保留原换行")
            }
        }
    }

    @Published private(set) var text: String = ""
    @Published var durationMs: Int = 0
    @Published var isRecognizing: Bool = false
    @Published var accurateMode: Bool = true
    @Published var layoutMode: LayoutMode = .smartReflow
    @Published var showSourceImage: Bool = true
    @Published var showFindReplace: Bool = false
    @Published var findQuery: String = ""
    @Published var replaceQuery: String = ""
    @Published var previewImage: NSImage?

    private var rawOCRText: String = ""
    private var reflowedOCRText: String = ""
    private var sourceCGImage: CGImage?
    private var state = OCRRequestState()
    private var reflowTask: Task<Void, Never>?
    private var reRecognizeTask: Task<Void, Never>?

    var charCount: Int { text.count }
    var lineCount: Int {
        text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    func load(cgImage: CGImage, result: OCRService.OCRResult, historyItemID: UUID?) {
        reflowTask?.cancel()
        reRecognizeTask?.cancel()
        reRecognizeTask = nil
        let token = state.beginLoad(historyItemID: historyItemID)
        isRecognizing = false
        findQuery = ""
        replaceQuery = ""
        self.sourceCGImage = cgImage
        self.previewImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        self.rawOCRText = result.fullText
        self.reflowedOCRText = result.fullText
        self.text = result.fullText
        self.durationMs = result.durationMs
        self.accurateMode = true
        self.layoutMode = .smartReflow
        self.showFindReplace = false

        // 后台异步补拉带坐标的 OCRTextBox 以生成高质量智能分段文本
        reflowTask = Task { [weak self] in
            guard !Task.isCancelled,
                  let boxes = try? await OCRService.recognizeTextBoxes(in: cgImage, accurate: true),
                  !Task.isCancelled, let self, self.state.loadGeneration == token,
                  !boxes.isEmpty else { return }
            let reflowed = OCRTextReflow.reflow(boxes).text
            guard !reflowed.isEmpty else { return }
            self.reflowedOCRText = reflowed
            if self.state.shouldApplyReflow(for: token), self.layoutMode == .smartReflow {
                self.text = reflowed
            }
        }
    }

    func editText(_ value: String) {
        guard value != text else { return }
        state.markUserEdited()
        // 用户在重新识别期间继续修改时，以最新输入为准。
        reRecognizeTask?.cancel()
        isRecognizing = false
        text = value
    }

    func applyLayoutMode(_ mode: LayoutMode) {
        layoutMode = mode
        switch mode {
        case .smartReflow:
            if !reflowedOCRText.isEmpty { text = reflowedOCRText }
        case .rawLines:
            if !rawOCRText.isEmpty { text = rawOCRText }
        }
    }

    func rerunOCR() {
        guard let cg = sourceCGImage, !isRecognizing else { return }
        let captured = state.beginReRecognize()
        reflowTask?.cancel()
        isRecognizing = true
        let accurate = accurateMode
        let start = CFAbsoluteTimeGetCurrent()
        reRecognizeTask = Task {
            guard !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled, self.state.shouldApplyReRecognize(for: captured.generation) {
                    self.isRecognizing = false
                }
            }
            do {
                let boxes = try await OCRService.recognizeTextBoxes(in: cg, accurate: accurate)
                guard !Task.isCancelled, self.state.shouldApplyReRecognize(for: captured.generation) else { return }
                let raw = boxes.map(\.text).joined(separator: "\n")
                let reflowed = OCRTextReflow.reflow(boxes).text
                self.rawOCRText = raw
                self.reflowedOCRText = reflowed
                self.text = (self.layoutMode == .smartReflow) ? reflowed : raw
                self.durationMs = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
                if let id = captured.historyItemID,
                   !self.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HistoryManager.shared.updateOCRText(self.text, for: id)
                }
            } catch {
                guard !Task.isCancelled, self.state.shouldApplyReRecognize(for: captured.generation) else { return }
                ToastHUD.shared.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", accent: .systemRed)
            }
        }
    }

    func replaceAllMatches() {
        guard !findQuery.isEmpty else { return }
        let count = text.components(separatedBy: findQuery).count - 1
        guard count > 0 else {
            ToastHUD.shared.show(L10n.t("No matches for “\(findQuery)”", zh: "未找到「\(findQuery)」"), symbol: "magnifyingglass", accent: .systemOrange)
            return
        }
        editText(text.replacingOccurrences(of: findQuery, with: replaceQuery))
        ToastHUD.shared.show(L10n.t("Replaced \(count) matches", zh: "已替换 \(count) 处"), symbol: "checkmark.circle.fill", accent: .systemGreen)
    }

    func cleanExtraSpacesAndBlankLines() {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        editText(lines.joined(separator: "\n"))
    }

    func copyText() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        SoundFeedback.play(.copy)
        ToastHUD.shared.show(L10n.t("Copied recognized text (\(text.count) characters)", zh: "已复制识别文本（\(text.count) 字）"))
    }

    func pinAsTextCard() {
        PinManager.shared.pinTextCard(text)
    }

    func openTranslate() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        TranslateResultWindowController.shared.translateText(text, previewImage: sourceCGImage)
    }

    func openTableExtractor() {
        guard let cg = sourceCGImage else { return }
        TableResultWindowController.shared.extractAndPresent(cgImage: cg)
    }
}

private struct OCRResultStudioView: View {
    @ObservedObject var viewModel: OCRResultViewModel
    @ObservedObject private var speech = SpeechService.shared

    var body: some View {
        VStack(spacing: 0) {
            // 顶部精炼工具栏（横向单行清晰排布，绝不竖排折行或文字截断）
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SnapPinTheme.accent)
                    Text(L10n.t("\(viewModel.charCount) chars · \(viewModel.lineCount) lines", zh: "\(viewModel.charCount) 字 · \(viewModel.lineCount) 行"))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                    Text("· \(viewModel.durationMs)ms")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(SnapPinTheme.subtleFill, in: Capsule())

                Spacer()

                // 智能分段 / 保留原换行 切换
                Picker("", selection: Binding(
                    get: { viewModel.layoutMode },
                    set: { viewModel.applyLayoutMode($0) }
                )) {
                    ForEach(OCRResultViewModel.LayoutMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)

                // 精准 / 快速 切换
                Picker("", selection: Binding(
                    get: { viewModel.accurateMode },
                    set: { mode in
                        guard mode != viewModel.accurateMode else { return }
                        viewModel.accurateMode = mode
                        viewModel.rerunOCR()
                    }
                )) {
                    Text(L10n.t("Accurate", zh: "精准")).tag(true)
                    Text(L10n.t("Fast", zh: "快速")).tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 104)
                .disabled(viewModel.isRecognizing)

                Divider().frame(height: 16).overlay(SnapPinTheme.divider)

                // 辅助图标组：原图对照 / 查找替换 / 朗读
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        viewModel.showSourceImage.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 12.5))
                        .foregroundStyle(viewModel.showSourceImage ? SnapPinTheme.accent : .secondary)
                        .frame(width: 26, height: 26)
                        .background(viewModel.showSourceImage ? SnapPinTheme.accent.opacity(0.15) : SnapPinTheme.subtleFill, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(viewModel.showSourceImage ? L10n.t("Hide original image", zh: "隐藏左侧原图对照") : L10n.t("Show original image", zh: "显示左侧原图对照"))

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        viewModel.showFindReplace.toggle()
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5))
                        .foregroundStyle(viewModel.showFindReplace ? SnapPinTheme.accent : .secondary)
                        .frame(width: 26, height: 26)
                        .background(viewModel.showFindReplace ? SnapPinTheme.accent.opacity(0.15) : SnapPinTheme.subtleFill, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(L10n.t("Find and replace", zh: "查找与替换"))

                Button {
                    if speech.isSpeaking {
                        SpeechService.shared.stop()
                    } else {
                        SpeechService.shared.speak(viewModel.text)
                    }
                } label: {
                    Image(systemName: speech.isSpeaking ? "stop.circle.fill" : "speaker.wave.2")
                        .font(.system(size: 12.5))
                        .foregroundStyle(speech.isSpeaking ? .orange : .secondary)
                        .frame(width: 26, height: 26)
                        .background(SnapPinTheme.subtleFill, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(L10n.t("Read recognized text aloud", zh: "朗读识别文本"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(SnapPinTheme.secondarySurface)

            Divider()

            // 可选内嵌「查找与替换」工具条
            if viewModel.showFindReplace {
                HStack(spacing: 8) {
                    TextField(L10n.t("Find text…", zh: "查找文字..."), text: $viewModel.findQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    TextField(L10n.t("Replace with…", zh: "替换为..."), text: $viewModel.replaceQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    Button(L10n.t("Replace All", zh: "全部替换")) {
                        viewModel.replaceAllMatches()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(viewModel.findQuery.isEmpty)

                    Button(L10n.t("Remove Blank Lines", zh: "清多余空行")) {
                        viewModel.cleanExtraSpacesAndBlankLines()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(SnapPinTheme.secondarySurface)

                Divider()
            }

            // 中部主工作区：左侧可折叠原图对照 + 右侧高质量可编辑文本
            HStack(spacing: 0) {
                if viewModel.showSourceImage, let img = viewModel.previewImage {
                    VStack(spacing: 6) {
                        HStack {
                            Text(L10n.t("Original Image", zh: "原图对照"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 10)

                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(SnapPinTheme.cardBorder, lineWidth: 0.75))
                                .padding(10)
                        }
                    }
                    .frame(width: 260)
                    .background(SnapPinTheme.secondarySurface)

                    Divider()
                }

                // 右侧正文编辑区
                ZStack {
                    TextEditor(text: Binding(
                        get: { viewModel.text },
                        set: { viewModel.editText($0) }
                    ))
                        .font(.system(size: 14, weight: .regular))
                        .lineSpacing(4)
                        .scrollContentBackground(.hidden)
                        .foregroundStyle(.primary)
                        .padding(12)

                    if viewModel.isRecognizing {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L10n.t("Recognizing text again…", zh: "正在重新识别..."))
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            // 底部动作栏（完整按钮文案，绝不截断）
            HStack(spacing: 8) {
                Button {
                    viewModel.rerunOCR()
                } label: {
                    Label(L10n.t("Recognize Again", zh: "重识别"), systemImage: "arrow.clockwise")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(viewModel.isRecognizing)

                Button {
                    viewModel.openTableExtractor()
                } label: {
                    Label(L10n.t("Convert to Table", zh: "转表格"), systemImage: "tablecells")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Button {
                    viewModel.openTranslate()
                } label: {
                    Label(L10n.t("Translate", zh: "一键翻译"), systemImage: "translate")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(viewModel.text.isEmpty)

                Button {
                    viewModel.pinAsTextCard()
                } label: {
                    Label(L10n.t("Pin Note", zh: "贴便签"), systemImage: "pin.fill")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(viewModel.text.isEmpty)

                Spacer()

                Button {
                    viewModel.copyText()
                } label: {
                    Label(L10n.t("Copy All", zh: "复制全部"), systemImage: "doc.on.doc")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .keyboardShortcut("c", modifiers: .command)
                .disabled(viewModel.text.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(SnapPinTheme.secondarySurface)
        }
        .background(SnapPinTheme.windowBackground)
    }
}
