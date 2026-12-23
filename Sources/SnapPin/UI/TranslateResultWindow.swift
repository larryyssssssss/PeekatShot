import Foundation
import AppKit
import SwiftUI
import SnapPinCore
#if canImport(Translation)
import Translation
#endif

/// 原地悬浮翻译卡片控制器：
/// - 区域 ① 标题栏任意位置按住即可丝滑拖拽移动窗口
/// - 区域 ② 原文 / 区域 ③ 译文严格按文本行数动态贴合高度，单行词仅占 1 行，绝不留大片无效空白
/// - 选中原文/译文任意单词或短语，原地滑出「词义 + 朗读」紧凑查词条
/// - 支持本地 + 云端最多 3 个第三方模型按顺位自动容灾切换（首成功即停，全失败自动仅保留本地译文）
@MainActor
final class TranslateResultWindowController {
    static let shared = TranslateResultWindowController()

    private var panel: NSPanel?
    private var outsideClickMonitor: Any?
    private var isPinnedOpen: Bool = false
    private let viewModel = TranslateResultViewModel()

    private init() {}

    func translateImage(_ cgImage: CGImage, anchorGlobalFrame: CGRect? = nil) {
        presentCard(anchorGlobalFrame: anchorGlobalFrame)
        viewModel.startFromImage(cgImage)
    }

    func translateText(_ text: String, previewImage: CGImage? = nil, anchorGlobalFrame: CGRect? = nil) {
        presentCard(anchorGlobalFrame: anchorGlobalFrame)
        viewModel.startFromText(text)
    }

    func dismiss() {
        viewModel.cancelRequests()
        SpeechService.shared.stop()
        removeOutsideMonitor()
        panel?.orderOut(nil)
    }

    private func presentCard(anchorGlobalFrame: CGRect?) {
        let cardW: CGFloat = 456
        let initialH: CGFloat = 176
        let targetFrame = computeInlineFrame(anchor: anchorGlobalFrame, cardSize: CGSize(width: cardW, height: initialH))
        isPinnedOpen = false
        viewModel.isCardPinned = false

        if let existing = panel {
            existing.setFrame(targetFrame, display: true, animate: true)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            installOutsideMonitor()
            return
        }

        let hosting = NSHostingController(rootView: InlineTranslateCardView(
            viewModel: viewModel,
            onTogglePin: { [weak self] pinned in
                self?.isPinnedOpen = pinned
            },
            onPreferredHeightChanged: { [weak self] desiredH in
                self?.resizePanelHeightKeepingTop(desiredH)
            },
            onClose: { [weak self] in
                self?.dismiss()
            }
        ))

        let p = TranslateOverlayPanel(
            contentRect: targetFrame,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .floating + 2
        p.hasShadow = true
        p.isMovableByWindowBackground = false
        p.isReleasedWhenClosed = false
        p.minSize = NSSize(width: 340, height: 140)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentViewController = hosting
        p.setFrame(targetFrame, display: true)
        panel = p

        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        installOutsideMonitor()
    }

    /// 保持卡片顶部 Y 坐标不变，按实际文本内容平滑伸缩窗口高度（消除大片空白）
    private func resizePanelHeightKeepingTop(_ desiredHeight: CGFloat) {
        guard let p = panel, p.isVisible else { return }
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(p.frame) }) ?? NSScreen.main
        let sf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let clampedH = min(max(desiredHeight, 148), min(sf.height - 40, 560))
        if abs(p.frame.height - clampedH) < 3 { return }

        var next = p.frame
        let topY = next.maxY
        next.size.height = clampedH
        next.origin.y = max(sf.minY + 10, topY - clampedH)
        if next.maxY > sf.maxY - 10 {
            next.origin.y = sf.maxY - 10 - clampedH
        }
        p.setFrame(next, display: true, animate: true)
    }

    private func installOutsideMonitor() {
        removeOutsideMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPinnedOpen, let p = self.panel, p.isVisible else { return }
                let mouse = NSEvent.mouseLocation
                if !p.frame.contains(mouse) {
                    self.dismiss()
                }
            }
        }
    }

    private func removeOutsideMonitor() {
        if let m = outsideClickMonitor {
            NSEvent.removeMonitor(m)
            outsideClickMonitor = nil
        }
    }

    /// 默认定位在当前所在屏幕的「视觉中心偏上」（对标 Spotlight / Raycast 黄金视线高度：水平居中，顶部约在屏幕上沿下 28% 处）
    private func computeInlineFrame(anchor: CGRect?, cardSize: CGSize) -> CGRect {
        let refPoint = anchor.map { CGPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(refPoint) }) ?? NSScreen.main
        let sf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)

        let x = sf.midX - cardSize.width / 2
        let opticalTopY = sf.minY + sf.height * 0.72
        let y = opticalTopY - cardSize.height
        let raw = CGRect(x: x, y: y, width: cardSize.width, height: cardSize.height)
        return CoordinateConverter.clampRect(raw, inside: sf.insetBy(dx: 12, dy: 12))
    }
}

private final class TranslateOverlayPanel: EscapePanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        TranslateResultWindowController.shared.dismiss()
    }
}

@MainActor
final class TranslateResultViewModel: ObservableObject {
    @Published var sourceText: String = ""
    @Published var translatedText: String = ""
    @Published var primaryStatusBadge: String = ""

    @Published var hasDualMode: Bool = false
    @Published var cloudTranslatedText: String = ""
    @Published var cloudStatusBadge: String = ""
    @Published var cloudErrorMessage: String?
    @Published var isCloudLoading: Bool = false

    @Published var targetLanguage: TranslationService.TargetLanguage = .auto
    @Published var statusText: String = L10n.t("Recognizing and translating…", zh: "识别并翻译中...")
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var showSourceEditor: Bool = false
    @Published var isCardPinned: Bool = false
    @Published var canPromptApplePack: Bool = false

    // 划词即时释义 + 朗读状态
    @Published var lookupQuery: String = ""
    @Published var lookupMeaning: String = ""
    @Published var isLookingUp: Bool = false
    private var lookupTask: Task<Void, Never>?

    #if canImport(Translation)
    @Published var appleConfigTrigger: Int = 0
    var pendingAppleSource: Locale.Language = Locale.Language(identifier: "en")
    var pendingAppleTarget: Locale.Language = Locale.Language(identifier: "zh-Hans")
    #endif

    private var currentTask: Task<Void, Never>?
    @Published private(set) var generation = 0

    func cancelRequests() {
        generation += 1
        currentTask?.cancel()
        currentTask = nil
        clearLookup()
        isLoading = false
        isCloudLoading = false
    }

    func startFromImage(_ cgImage: CGImage) {
        resetState()
        isLoading = true
        statusText = L10n.t("Recognizing text offline…", zh: "正在离线识字...")

        currentTask = Task {
            do {
                let boxes = try await OCRService.recognizeTextBoxes(in: cgImage, accurate: true)
                guard !Task.isCancelled else { return }
                let reflowed = OCRTextReflow.reflow(boxes)
                self.sourceText = reflowed.text
                guard !reflowed.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    self.isLoading = false
                    self.statusText = L10n.t("No text detected", zh: "未检测到文字")
                    self.errorMessage = L10n.t("No readable text was found in this selection.", zh: "选区内没有可识别的文字。")
                    return
                }
                // 非长篇大段（≤ 4 段且 ≤ 260 字）默认直接显示原文；长篇大段自动折叠省空间
                self.showSourceEditor = (reflowed.paragraphCount <= 4 && reflowed.text.count <= 260)
                await self.performTranslation(forceAppleOnDevice: false)
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
                self.statusText = L10n.t("Recognition failed", zh: "识别失败")
            }
        }
    }

    func startFromText(_ text: String) {
        resetState()
        sourceText = text
        let lineCount = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        showSourceEditor = (lineCount <= 4 && text.count <= 260)
        runTranslation()
    }

    private func resetState() {
        cancelRequests()
        sourceText = ""
        translatedText = ""
        primaryStatusBadge = ""
        cloudTranslatedText = ""
        cloudStatusBadge = ""
        cloudErrorMessage = nil
        isCloudLoading = false
        hasDualMode = false
        errorMessage = nil
        showSourceEditor = false
        canPromptApplePack = false
    }

    func handleSelectionChanged(_ raw: String) {
        let sel = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sel.isEmpty,
              sel.count <= 80,
              sel != sourceText.trimmingCharacters(in: .whitespacesAndNewlines),
              sel != translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        else {
            clearLookup()
            return
        }

        if sel == lookupQuery { return }
        lookupQuery = sel
        lookupMeaning = ""
        lookupTask?.cancel()
        isLookingUp = false
    }

    func lookupWithGoogle() {
        let sel = lookupQuery
        guard !sel.isEmpty, !isLookingUp else { return }
        isLookingUp = true

        let query = sel
        let target = targetLanguage
        lookupTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let meaning = await TranslationService.quickLookup(text: query, target: target)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.lookupQuery == query else { return }
                self.isLookingUp = false
                self.lookupMeaning = meaning ?? L10n.t("No definition found", zh: "未查到释义")
            }
        }
    }

    func clearLookup() {
        lookupTask?.cancel()
        lookupTask = nil
        lookupQuery = ""
        lookupMeaning = ""
        isLookingUp = false
    }

    func runTranslation(forceAppleOnDevice: Bool = false) {
        cancelRequests()
        currentTask = Task {
            await performTranslation(forceAppleOnDevice: forceAppleOnDevice)
        }
    }

    private func performTranslation(forceAppleOnDevice: Bool) async {
        guard !Task.isCancelled else { return }
        hasDualMode = false
        canPromptApplePack = false
        primaryStatusBadge = ""
        let input = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else {
            errorMessage = L10n.t("Enter source text to translate.", zh: "原文为空")
            return
        }
        isLoading = true
        errorMessage = nil
        translatedText = ""
        cloudTranslatedText = ""
        cloudErrorMessage = nil
        statusText = L10n.t("Translating…", zh: "正在翻译...")

        let hasCustomCloud = await TranslationService.hasCustomLLMConfigured()
        guard !Task.isCancelled else { return }
        let resolvedTarget = TranslationService.resolveTargetLanguage(for: input, requested: targetLanguage)
        let dominant = TranslationService.detectDominantLanguage(of: input)

        var appleInstalled = false
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            let srcLang = TranslationService.sourceLocaleLanguage(for: dominant)
            let dstLang = resolvedTarget.localeLanguage
            let status = await LanguageAvailability().status(from: srcLang, to: dstLang)
            guard !Task.isCancelled else { return }
            if status == .installed || forceAppleOnDevice {
                appleInstalled = true
                self.canPromptApplePack = false
                self.pendingAppleSource = srcLang
                self.pendingAppleTarget = dstLang
            } else if status == .supported {
                self.canPromptApplePack = true
            }
        }
        #endif

        if appleInstalled && hasCustomCloud {
            self.hasDualMode = true
            self.isCloudLoading = true
            self.cloudStatusBadge = L10n.t("Translating in the cloud…", zh: "云端精翻中...")
            self.statusText = L10n.t("Translating on-device and in the cloud…", zh: "本地 + 云端翻译中...")
            #if canImport(Translation)
            self.appleConfigTrigger += 1
            #endif
            await runCloudEngineOnly(input: input)
            return
        }

        self.hasDualMode = false

        if appleInstalled {
            self.statusText = L10n.t("Translating on-device with Apple…", zh: "Apple 本地翻译中...")
            #if canImport(Translation)
            self.appleConfigTrigger += 1
            #endif
            return
        }

        guard hasCustomCloud else {
            isLoading = false
            statusText = L10n.t("Choose a translation method", zh: "选择翻译方式")
            errorMessage = L10n.t("Offline unavailable. Configure a model or use Google.", zh: "本地翻译不可用，可配置云端模型。")
            return
        }
        await runNetwork(input: input, google: false)
    }

    func translateWithGoogle() {
        let input = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        cancelRequests()
        hasDualMode = false
        isLoading = true
        errorMessage = nil
        statusText = L10n.t("Translating with Google…", zh: "Google 翻译中...")
        currentTask = Task { await runNetwork(input: input, google: true) }
    }

    private func runNetwork(input: String, google: Bool) async {
        guard !Task.isCancelled else { return }
        do {
            let res = try await (google
                ? TranslationService.googleTranslation(text: input, target: targetLanguage)
                : TranslationService.translateWithCloudFailover(text: input, target: targetLanguage))
            guard !Task.isCancelled else { return }
            translatedText = res.translatedText
            primaryStatusBadge = "\(res.engineName) · \(res.durationMs)ms"
            statusText = "\(res.detectedSourceLanguage) → \(res.resolvedTargetLanguage.displayName)"
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            statusText = L10n.t("Translation failed", zh: "翻译失败")
        }
        isLoading = false
    }

    private func runCloudEngineOnly(input: String) async {
        do {
            let res = try await TranslationService.translateWithCloudFailover(text: input, target: targetLanguage)
            guard !Task.isCancelled else { return }
            self.cloudTranslatedText = res.translatedText
            self.cloudStatusBadge = "\(res.engineName) · \(res.durationMs)ms"
            self.cloudErrorMessage = nil
            self.isCloudLoading = false
        } catch {
            guard !Task.isCancelled else { return }
            self.cloudErrorMessage = error.localizedDescription
            self.cloudStatusBadge = ""
            self.isCloudLoading = false
        }
    }

    func tidyLineBreaks() {
        let lines = translatedText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        translatedText = lines.joined(separator: " ")
    }

    func copyText(_ text: String, label: String = L10n.t("Translation", zh: "译文")) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        SoundFeedback.play(.copy)
        ToastHUD.shared.show(L10n.t("Copied \(label) (\(text.count) characters)", zh: "已复制\(label)（\(text.count) 字）"))
    }

    func pinTranslation() {
        let best = !cloudTranslatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? cloudTranslatedText
            : translatedText
        guard !best.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        PinManager.shared.pinTextCard(best)
    }
}

private struct InlineTranslateCardView: View {
    @ObservedObject var viewModel: TranslateResultViewModel
    @ObservedObject private var speech = SpeechService.shared
    let onTogglePin: (Bool) -> Void
    let onPreferredHeightChanged: (CGFloat) -> Void
    let onClose: () -> Void

    private let contentWidth: CGFloat = 424

    private var sourceEditorHeight: CGFloat {
        Self.fittingTextHeight(viewModel.sourceText, fontSize: 13.0, width: contentWidth, minH: 26, maxH: 112)
    }

    private var primaryEditorHeight: CGFloat {
        Self.fittingTextHeight(viewModel.translatedText, fontSize: 14.5, width: contentWidth, minH: 28, maxH: 168)
    }

    private var cloudEditorHeight: CGFloat {
        Self.fittingTextHeight(viewModel.cloudTranslatedText, fontSize: 13.5, width: contentWidth, minH: 28, maxH: 150)
    }

    /// 精确计算当前卡片内容所需总高度（单行短词极度紧凑，长文自动扩展，绝不留无意义大片空白）
    private var desiredTotalHeight: CGFloat {
        var total: CGFloat = 38 + 38 + 2 // 顶部栏 + 底栏 + 分割线
        if viewModel.showSourceEditor && !viewModel.sourceText.isEmpty {
            total += 24 + sourceEditorHeight + 8 + 1
        }
        if !viewModel.lookupQuery.isEmpty {
            total += 52 + 1
        }
        if viewModel.errorMessage != nil {
            total += 58
        } else {
            total += 24 + primaryEditorHeight + 8
            if viewModel.hasDualMode {
                total += 1
                if viewModel.isCloudLoading {
                    total += 32
                } else if viewModel.cloudErrorMessage != nil {
                    total += 32
                } else if !viewModel.cloudTranslatedText.isEmpty {
                    total += 24 + cloudEditorHeight + 8
                }
            }
        }
        return total
    }

    var body: some View {
        cardContent
            .modifier(AppleTranslationModifier(viewModel: viewModel))
            .onChange(of: desiredTotalHeight) { _, newH in
                onPreferredHeightChanged(newH)
            }
            .onAppear {
                onPreferredHeightChanged(desiredTotalHeight)
            }
    }

    private var cardContent: some View {
        VStack(spacing: 0) {
            // 区域 ①：顶部栏（整条背景挂载原生 WindowDragHandleView，拖拽任意空白/标题处即可丝滑移动窗口！）
            HStack(spacing: 8) {
                Image(systemName: "translate")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SnapPinTheme.accent)
                Text(viewModel.statusText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()

                Picker("", selection: $viewModel.targetLanguage) {
                    ForEach(TranslationService.TargetLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 102)
                .onChange(of: viewModel.targetLanguage) { _, _ in
                    viewModel.runTranslation()
                }

                Button {
                    viewModel.isCardPinned.toggle()
                    onTogglePin(viewModel.isCardPinned)
                } label: {
                    Image(systemName: viewModel.isCardPinned ? "pin.fill" : "pin")
                        .font(.system(size: 12.5))
                        .foregroundStyle(viewModel.isCardPinned ? .orange : .secondary)
                        .frame(width: 24, height: 24)
                        .background(viewModel.isCardPinned ? Color.orange.opacity(0.16) : Color.clear, in: Circle())
                }
                .buttonStyle(.plain)
                .help(viewModel.isCardPinned ? L10n.t("Unpin", zh: "取消固定") : L10n.t("Pin window", zh: "固定卡片"))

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
            .padding(.vertical, 8)
            .background(WindowDragHandleView())

            Divider()

            // 主内容区（按实际内容动态紧凑贴合，无多余空白）
            ZStack {
                VStack(alignment: .leading, spacing: 0) {
                    // 区域 ②：原文区（仅在有内容且展开时出现，高度严格贴合文本行数）
                    if viewModel.showSourceEditor && !viewModel.sourceText.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(L10n.t("Source", zh: "原文"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Text(L10n.t("Select a word or phrase to look it up or hear it.", zh: "划选单词/短语即可查词与朗读"))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Button {
                                    SpeechService.shared.speak(viewModel.sourceText)
                                } label: {
                                    Image(systemName: "speaker.wave.2")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(L10n.t("Read source aloud", zh: "朗读原文"))

                                Button(L10n.t("Translate Again", zh: "重译")) {
                                    viewModel.runTranslation()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(SnapPinTheme.accent)
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 7)

                            EditableSpeakableTextView(
                                text: $viewModel.sourceText,
                                fontSize: 13.0,
                                textColor: NSColor.secondaryLabelColor,
                                onSelectionChanged: { sel in viewModel.handleSelectionChanged(sel) }
                            )
                            .frame(height: sourceEditorHeight)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 5)
                        }

                        Divider()
                    }

                    // 划词即时释义 + 朗读浮条
                    if !viewModel.lookupQuery.isEmpty {
                        HStack(spacing: 8) {
                            Button {
                                SpeechService.shared.speak(viewModel.lookupQuery)
                            } label: {
                                Image(systemName: speech.isSpeaking ? "stop.circle.fill" : "speaker.wave.2.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(SnapPinTheme.accent)
                                    .frame(width: 26, height: 26)
                                    .background(SnapPinTheme.accent.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help(L10n.t("Pronounce “\(viewModel.lookupQuery)”", zh: "朗读「\(viewModel.lookupQuery)」"))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(viewModel.lookupQuery)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(SnapPinTheme.accent)
                                    .lineLimit(1)
                                if viewModel.isLookingUp {
                                    HStack(spacing: 5) {
                                        ProgressView().controlSize(.mini)
                                        Text(L10n.t("Looking up…", zh: "查词中..."))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                    }
                                } else if viewModel.lookupMeaning.isEmpty {
                                    Button(L10n.t("Send selection to Google", zh: "发送选词到 Google 查询")) { viewModel.lookupWithGoogle() }
                                        .controlSize(.small)
                                } else {
                                    Text(viewModel.lookupMeaning)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .textSelection(.enabled)
                                }
                            }

                            Spacer(minLength: 4)

                            if !viewModel.lookupMeaning.isEmpty && !viewModel.isLookingUp {
                                Button {
                                    viewModel.copyText(viewModel.lookupMeaning, label: L10n.t("Definition", zh: "词义"))
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(L10n.t("Copy definition", zh: "复制词义"))
                            }

                            Button {
                                viewModel.clearLookup()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(SnapPinTheme.accent.opacity(0.09))
                        .overlay(
                            Rectangle()
                                .fill(SnapPinTheme.accent.opacity(0.55))
                                .frame(width: 2.5),
                            alignment: .leading
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))

                        Divider()
                    }

                    // 区域 ③：主译文区（按行数贴合高度，不再撑出大片空白）
                    if let err = viewModel.errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(err)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                            if !viewModel.sourceText.isEmpty {
                                Button(L10n.t("Send text to Google", zh: "发送原文到 Google 翻译")) { viewModel.translateWithGoogle() }
                                    .controlSize(.small)
                                    .fixedSize()
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(SnapPinTheme.accent)
                                    .frame(width: 6, height: 6)
                                Text(viewModel.hasDualMode ? L10n.t("On-Device Translation", zh: "本地译文") : L10n.t("Translation", zh: "译文"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                if !viewModel.primaryStatusBadge.isEmpty {
                                    Text(viewModel.primaryStatusBadge)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Button {
                                    SpeechService.shared.speak(viewModel.translatedText)
                                } label: {
                                    Image(systemName: "speaker.wave.2")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(L10n.t("Read translation aloud", zh: "朗读译文"))
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 7)

                            EditableSpeakableTextView(
                                text: $viewModel.translatedText,
                                fontSize: 14.5,
                                textColor: .labelColor,
                                onSelectionChanged: { sel in viewModel.handleSelectionChanged(sel) }
                            )
                            .frame(height: primaryEditorHeight)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 5)
                        }

                        // 云端容灾链结果区（只展示唯一 1 个成功的 AI 译文；全失败时仅单行轻提示，自动回退本地）
                        if viewModel.hasDualMode {
                            Divider()

                            if viewModel.isCloudLoading {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.mini)
                                    Text(L10n.t("Translating with the configured cloud providers…", zh: "云端 AI 精翻中（按顺位自动容灾）..."))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                            } else if let cloudErr = viewModel.cloudErrorMessage {
                                HStack(spacing: 7) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.orange)
                                    Text(L10n.t("Cloud translation unavailable. The on-device translation is still available. \(cloudErr)", zh: "云端暂不可用（已自动保留本地译文）：\(cloudErr)"))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .help(cloudErr)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                            } else if !viewModel.cloudTranslatedText.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(SnapPinTheme.success)
                                            .frame(width: 6, height: 6)
                                        Text(L10n.t("AI Translation", zh: "AI 精翻"))
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(SnapPinTheme.success)
                                        Text(viewModel.cloudStatusBadge)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.tertiary)
                                        Spacer()
                                        Button(L10n.t("Copy AI Translation", zh: "复制 AI")) {
                                            viewModel.copyText(viewModel.cloudTranslatedText, label: L10n.t("AI translation", zh: "AI 译文"))
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(SnapPinTheme.accent)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.top, 7)

                                    EditableSpeakableTextView(
                                        text: $viewModel.cloudTranslatedText,
                                        fontSize: 13.5,
                                        textColor: .labelColor,
                                        onSelectionChanged: { sel in viewModel.handleSelectionChanged(sel) }
                                    )
                                    .frame(height: cloudEditorHeight)
                                    .padding(.horizontal, 8)
                                    .padding(.bottom, 5)
                                }
                            }
                        }
                    }
                }
                .animation(.easeOut(duration: 0.16), value: viewModel.lookupQuery)

                if viewModel.isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(viewModel.statusText)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                }
            }

            Divider()

            // 底部精简操作栏
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewModel.showSourceEditor.toggle()
                    }
                } label: {
                    Text(viewModel.showSourceEditor ? L10n.t("Hide Source", zh: "收起原文") : L10n.t("Show Source", zh: "显示原文"))
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    viewModel.tidyLineBreaks()
                } label: {
                    Text(L10n.t("Join Lines", zh: "去换行"))
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.translatedText.isEmpty)
                .help(L10n.t("Join line breaks in the translation", zh: "合并译文多余换行"))

                if viewModel.canPromptApplePack {
                    Button {
                        viewModel.runTranslation(forceAppleOnDevice: true)
                    } label: {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(L10n.t("Download macOS on-device translation languages", zh: "下载 macOS 本地离线翻译包"))
                }

                Spacer()

                Button {
                    viewModel.pinTranslation()
                    onClose()
                } label: {
                    Label(L10n.t("Pin Note", zh: "贴便签"), systemImage: "pin")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.translatedText.isEmpty && viewModel.cloudTranslatedText.isEmpty)

                Button {
                    viewModel.copyText(viewModel.translatedText, label: L10n.t("Translation", zh: "译文"))
                } label: {
                    Label(L10n.t("Copy Translation", zh: "复制译文"), systemImage: "doc.on.doc")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(viewModel.translatedText.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .background(AdaptiveGlassBackdrop(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: SnapPinTheme.hudCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: SnapPinTheme.hudCornerRadius)
                .stroke(SnapPinTheme.cardBorder, lineWidth: 1)
        )
        .tint(SnapPinTheme.accent)
    }

    private static func fittingTextHeight(_ text: String, fontSize: CGFloat, width: CGFloat, minH: CGFloat, maxH: CGFloat) -> CGFloat {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return minH }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: max(width - 16, 120), height: 2000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let needed = ceil(rect.height) + 10
        return min(max(needed, minH), maxH)
    }
}

/// 原生 AppKit 窗口拖拽句柄：挂在标题栏背景，拖拽标题栏任意空白/文字处即可直接移动整个无边框浮窗
private struct WindowDragHandleView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragHandleNSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragHandleNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

/// 原生 AppKit 可编辑文本视图：支持自由修改格式与换行、实时回调选中单词触发查词+朗读，且自带右键朗读
private struct EditableSpeakableTextView: NSViewRepresentable {
    @Binding var text: String
    let fontSize: CGFloat
    let textColor: NSColor
    let onSelectionChanged: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let tv = SpeakableNSTextView()
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.textColor = textColor
        tv.insertionPointColor = .systemCyan
        tv.font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        tv.textContainerInset = NSSize(width: 6, height: 3)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.delegate = context.coordinator
        tv.string = text

        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? NSTextView else { return }
        if tv.string != text {
            tv.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: EditableSpeakableTextView

        init(_ parent: EditableSpeakableTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            let range = tv.selectedRange()
            if range.length > 0, let swiftRange = Range(range, in: tv.string) {
                parent.onSelectionChanged(String(tv.string[swiftRange]))
            } else {
                parent.onSelectionChanged("")
            }
        }
    }
}

private final class SpeakableNSTextView: NSTextView {
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let range = selectedRange()
        if range.length > 0, let swiftRange = Range(range, in: string) {
            let selected = String(string[swiftRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !selected.isEmpty {
                let item = NSMenuItem(title: L10n.t("🔊 Speak Selection", zh: "🔊 朗读选中内容（发音）"), action: #selector(speakSelection), keyEquivalent: "")
                item.target = self
                menu.insertItem(item, at: 0)
                menu.insertItem(.separator(), at: 1)
            }
        }
        return menu
    }

    @objc private func speakSelection() {
        let range = selectedRange()
        if range.length > 0, let swiftRange = Range(range, in: string) {
            let selected = String(string[swiftRange])
            SpeechService.shared.speak(selected)
        }
    }
}

/// macOS 15+ Apple 原生本地离线翻译执行桥接器
private struct AppleTranslationModifier: ViewModifier {
    @ObservedObject var viewModel: TranslateResultViewModel

    #if canImport(Translation)
    @State private var configuration: Any?
    @State private var appleGeneration = -1
    #endif

    func body(content: Content) -> some View {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            let generation = appleGeneration
            content
                .onChange(of: viewModel.appleConfigTrigger) { _, _ in
                    appleGeneration = viewModel.generation
                    var cfg = TranslationSession.Configuration(
                        source: viewModel.pendingAppleSource,
                        target: viewModel.pendingAppleTarget
                    )
                    if let previous = configuration as? TranslationSession.Configuration,
                       previous.source == cfg.source, previous.target == cfg.target {
                        cfg = previous
                    }
                    cfg.invalidate()
                    configuration = cfg
                }
                .translationTask(configuration as? TranslationSession.Configuration) { session in
                    let input = await MainActor.run { viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines) }
                    guard !input.isEmpty, !Task.isCancelled, generation == viewModel.generation else { return }
                    let t0 = CFAbsoluteTimeGetCurrent()
                    do {
                        let response = try await session.translate(input)
                        let ms = Int(((CFAbsoluteTimeGetCurrent() - t0) * 1000).rounded())
                        await MainActor.run {
                            guard !Task.isCancelled, generation == viewModel.generation else { return }
                            let resolved = TranslationService.resolveTargetLanguage(for: input, requested: viewModel.targetLanguage)
                            let det = TranslationService.detectedLanguageLabel(for: TranslationService.detectDominantLanguage(of: input))
                            viewModel.translatedText = response.targetText
                            viewModel.primaryStatusBadge = L10n.t("Apple On-Device · \(ms) ms", zh: "Apple 本地 · \(ms)ms")
                            viewModel.statusText = "\(det) → \(resolved.displayName)"
                            viewModel.isLoading = false
                            viewModel.errorMessage = nil
                        }
                    } catch {
                        await MainActor.run {
                            guard !Task.isCancelled, generation == viewModel.generation else { return }
                            viewModel.isLoading = false
                            viewModel.statusText = L10n.t("On-device translation failed", zh: "本地翻译失败")
                            if viewModel.hasDualMode {
                                viewModel.primaryStatusBadge = L10n.t("On-device translation unavailable", zh: "本地不可用")
                            } else {
                                viewModel.errorMessage = L10n.t("Apple on-device translation is unavailable", zh: "Apple 本地翻译不可用")
                            }
                        }
                    }
                }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
