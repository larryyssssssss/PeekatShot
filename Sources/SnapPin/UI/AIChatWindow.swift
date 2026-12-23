import Foundation
import AppKit
import SwiftUI
import SnapPinCore

/// 截屏「向 AI 提问」置顶贴图式浮窗控制器：
/// - 默认置顶贴图形态（点击外部不误关，支持拖拽标题栏移动与自由缩放）
/// - 3 分钟无操作自动关闭窗口（有任意输入/发送/点击/收到回复自动重置 3 分钟倒计时）
/// - 5 分钟会话热延续：距上次活跃 < 5 分钟自动延续上次会话；>= 5 分钟自动新建会话
/// - 左侧可折叠会话清单，支持回看、切换、追问与删除全部历史会话
@MainActor
final class AIChatWindowController {
    static let shared = AIChatWindowController()

    private static let autoCloseIdleSeconds: TimeInterval = 3 * 60

    private var panel: NSPanel?
    private var autoCloseWorkItem: DispatchWorkItem?
    private var viewModel = AIChatViewModel()

    private func chooseStore(privateMode: Bool) {
        guard privateMode != viewModel.store.ephemeral else { return }
        dismiss()
        panel = nil
        viewModel = AIChatViewModel(store: privateMode ? AIChatSessionStore(ephemeral: true) : .shared)
    }

    private init() {}

    /// 从截屏或贴图触发「向 AI 提问」：自动按 5 分钟规则决定延续上次会话还是开新会话
    func askWithImage(_ cgImage: CGImage) {
        chooseStore(privateMode: CapturePrivacy.isPrivate(cgImage))
        viewModel.prepareWithNewCapture(cgImage: cgImage)
        presentPanel(expandSidebar: false)
    }

    /// 从菜单栏直接打开「AI 识图会话清单」查看历史记录
    func showHistoryList() {
        chooseStore(privateMode: CapturePrivacy.enabled)
        viewModel.ensureActiveSessionForHistory()
        presentPanel(expandSidebar: true)
    }

    func dismiss() {
        autoCloseWorkItem?.cancel()
        autoCloseWorkItem = nil
        panel?.orderOut(nil)
        if viewModel.store.ephemeral { panel = nil; viewModel = AIChatViewModel() }
    }

    func resetAutoCloseTimer() {
        autoCloseWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, let p = self.panel, p.isVisible else { return }
                // 若 AI 仍在生成回复，延后再检查，绝不中断正在进行的请求
                if self.viewModel.isSending {
                    self.resetAutoCloseTimer()
                    return
                }
                self.dismiss()
            }
        }
        autoCloseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.autoCloseIdleSeconds, execute: work)
    }

    private func presentPanel(expandSidebar: Bool) {
        viewModel.showSidebar = expandSidebar
        let cardW: CGFloat = expandSidebar ? 720 : 500
        let cardH: CGFloat = 520

        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let sf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let targetFrame = NSRect(
            x: sf.midX - cardW / 2,
            y: sf.minY + sf.height * 0.78 - cardH,
            width: cardW,
            height: cardH
        )

        if let existing = panel {
            if !existing.isVisible {
                existing.setFrame(targetFrame, display: true)
            }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            resetAutoCloseTimer()
            return
        }

        let hosting = NSHostingController(rootView: AIChatFloatingView(
            viewModel: viewModel,
            store: viewModel.store,
            onUserActivity: { [weak self] in
                self?.resetAutoCloseTimer()
            },
            onSidebarToggled: { [weak self] expanded in
                self?.adjustWidthForSidebar(expanded: expanded)
            },
            onOpenModelSettings: {
                SettingsWindowController.shared.show(initialTab: .aiChat)
            },
            onClose: { [weak self] in
                self?.dismiss()
            }
        ))

        let p = AIChatOverlayPanel(
            contentRect: targetFrame,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        // 置顶贴图式层级（点击外部不自动消失，3 分钟无操作自动关闭）
        p.level = .floating + 2
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.minSize = NSSize(width: 420, height: 360)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentViewController = hosting
        p.setFrame(targetFrame, display: true)
        panel = p

        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        resetAutoCloseTimer()
    }

    private func adjustWidthForSidebar(expanded: Bool) {
        guard let p = panel else { return }
        let delta: CGFloat = expanded ? 210 : -210
        var f = p.frame
        let newW = max(f.width + delta, expanded ? 630 : 420)
        f.origin.x -= (newW - f.width) * 0.5
        f.size.width = newW
        p.setFrame(f, display: true, animate: true)
    }
}

private final class AIChatOverlayPanel: EscapePanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        AIChatWindowController.shared.dismiss()
    }
}

@MainActor
final class AIChatViewModel: ObservableObject {
    @Published var activeSessionID: UUID?
    @Published var draftPrompt: String = ""
    @Published var pendingAttachmentImage: NSImage?
    @Published var pendingAttachmentCGImage: CGImage?
    @Published var isAnalyzingContent: Bool = false
    @Published var sendAsTextOnly: Bool = false
    @Published var extractedPureText: String = ""
    @Published var contentAnalysisHint: String = ""
    @Published var isSending: Bool = false
    @Published var errorMessage: String?
    @Published var showSidebar: Bool = false
    @Published var sessionNotice: String = ""

    fileprivate let store: AIChatSessionStore
    private var analysisTask: Task<Void, Never>?

    init(store: AIChatSessionStore? = nil) {
        self.store = store ?? .shared
    }

    func removeAttachment() {
        analysisTask?.cancel()
        analysisTask = nil
        pendingAttachmentCGImage = nil
        pendingAttachmentImage = nil
        extractedPureText = ""
        sendAsTextOnly = false
        isAnalyzingContent = false
        contentAnalysisHint = ""
    }

    var activeSession: AIChatSession? {
        if let id = activeSessionID, let s = store.session(withID: id) {
            return s
        }
        return store.sessions.first
    }

    var currentModelBadge: String {
        AppSettings.shared.resolvedAIVisionConfig?.model ?? L10n.t("No Model", zh: "未配置 AI 模型")
    }

    func prepareWithNewCapture(cgImage: CGImage) {
        removeAttachment()
        let modelName = AppSettings.shared.resolvedAIVisionConfig?.model ?? ""
        let hadRecent = store.sessions.first.map { Date().timeIntervalSince($0.lastActiveAt) < AIChatSessionStore.sessionReuseInterval } ?? false
        let session = store.resolveSessionForNewCapture(modelName: modelName)
        activeSessionID = session.id
        pendingAttachmentCGImage = cgImage
        pendingAttachmentImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        draftPrompt = ""
        errorMessage = nil
        sessionNotice = hadRecent ? L10n.t("Chat resumed", zh: "5 分钟内延续上次会话") : L10n.t("New chat", zh: "已开启新会话")

        // 智能判定纯文字（代码/TXT/MD）vs 视觉图片：纯文字默认直发文字省流提速，含视觉元素默认发原图，且支持一键切换
        isAnalyzingContent = true
        sendAsTextOnly = false
        extractedPureText = ""
        contentAnalysisHint = L10n.t("Checking for text and visual content…", zh: "正在智能判定纯文字 / 视觉内容...")

        analysisTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let res = await ImageContentAnalyzer.analyze(cgImage: cgImage)
            await MainActor.run {
                guard !Task.isCancelled, let self, self.pendingAttachmentCGImage === cgImage else { return }
                self.isAnalyzingContent = false
                self.extractedPureText = res.extractedText
                self.sendAsTextOnly = res.isPureTextLikely
                self.contentAnalysisHint = res.reason
            }
        }
    }

    func ensureActiveSessionForHistory() {
        if activeSessionID == nil {
            activeSessionID = store.sessions.first?.id
        }
        errorMessage = nil
    }

    func startFreshSession() {
        let modelName = AppSettings.shared.resolvedAIVisionConfig?.model ?? ""
        let s = store.createNewSession(modelName: modelName)
        activeSessionID = s.id
        errorMessage = nil
        sessionNotice = L10n.t("New chat", zh: "已开启新会话")
    }

    func selectSession(_ id: UUID) {
        activeSessionID = id
        errorMessage = nil
        sessionNotice = ""
    }

    func sendCurrentDraft(onActivity: @escaping () -> Void) {
        guard !isSending else { return }
        let trimmed = draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        // 允许空白直接回车（当携带截图时）；纯文本追问需有文字
        guard pendingAttachmentCGImage != nil || !trimmed.isEmpty else { return }

        onActivity()
        errorMessage = nil

        let sessionID: UUID
        if let id = activeSessionID, store.session(withID: id) != nil {
            sessionID = id
        } else {
            let modelName = AppSettings.shared.resolvedAIVisionConfig?.model ?? ""
            let s = store.createNewSession(modelName: modelName)
            activeSessionID = s.id
            sessionID = s.id
        }

        var attachedFileName: String? = nil
        let shouldSendTextOnly = pendingAttachmentCGImage != nil && sendAsTextOnly && !extractedPureText.isEmpty
        let capturedPureText = extractedPureText

        if let cg = pendingAttachmentCGImage {
            if !shouldSendTextOnly {
                guard let saved = store.saveAttachment(cgImage: cg) else {
                    errorMessage = L10n.t("Could not save screenshot. Draft retained.", zh: "截图保存失败，已保留草稿。")
                    return
                }
                attachedFileName = saved
            }
            removeAttachment()
        }

        let userDisplayText: String
        if shouldSendTextOnly {
            if trimmed.isEmpty {
                userDisplayText = L10n.t("Explain the text or code extracted from this screenshot, summarize the key points, and suggest next steps.\n\n\(capturedPureText)", zh: "请解读以下从截图中提取的文本/代码内容，提炼重点并给出清晰建议：\n\n\(capturedPureText)")
            } else {
                userDisplayText = L10n.t("\(trimmed)\n\n---\n[Text extracted from screenshot]\n\(capturedPureText)", zh: "\(trimmed)\n\n---\n【截图提取文本】\n\(capturedPureText)")
            }
        } else {
            userDisplayText = trimmed.isEmpty ? L10n.t("Analyze this screenshot.", zh: "（直接分析这张截图）") : trimmed
        }
        let userMsg = AIChatMessage(role: .user, text: userDisplayText, imageFileName: attachedFileName)
        store.appendMessage(userMsg, to: sessionID)
        draftPrompt = ""
        isSending = true

        let historySnapshot = store.session(withID: sessionID)?.messages ?? [userMsg]

        Task { [weak self] in
            guard let self else { return }
            defer {
                self.isSending = false
                onActivity()
            }
            do {
                let reply = try await AIVisionChatService.sendConversation(
                    messages: historySnapshot,
                    imageBase64Loader: { fn in
                        self.store.loadAttachmentBase64(fileName: fn)
                    }
                )
                let assistantMsg = AIChatMessage(role: .assistant, text: reply.content)
                self.store.appendMessage(assistantMsg, to: sessionID, modelName: reply.modelName)
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }
}

private struct AIChatFloatingView: View {
    @ObservedObject var viewModel: AIChatViewModel
    @ObservedObject var store: AIChatSessionStore
    let onUserActivity: () -> Void
    let onSidebarToggled: (Bool) -> Void
    let onOpenModelSettings: () -> Void
    let onClose: () -> Void

    @FocusState private var inputFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            // 左侧可折叠会话清单
            if viewModel.showSidebar {
                sidebarView
                    .frame(width: 210)
                Divider()
            }

            // 右侧主对话区
            VStack(spacing: 0) {
                headerBar
                if store.ephemeral { Text(L10n.t("Private session · Messages are sent to the selected model", zh: "无痕会话 · 发送后内容仍会交给所选模型")).font(.caption) }
                Divider()
                messagesArea
                Divider()
                composerArea
            }
        }
        .background(AdaptiveGlassBackdrop(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: SnapPinTheme.hudCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: SnapPinTheme.hudCornerRadius)
                .stroke(SnapPinTheme.cardBorder, lineWidth: 1)
        )
        .tint(SnapPinTheme.accent)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                inputFocused = true
            }
        }
        .onChange(of: viewModel.pendingAttachmentImage != nil) { _, hasImg in
            if hasImg {
                inputFocused = true
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                onUserActivity()
                let next = !viewModel.showSidebar
                viewModel.showSidebar = next
                onSidebarToggled(next)
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 12.5))
                    .foregroundStyle(viewModel.showSidebar ? SnapPinTheme.accent : .secondary)
                    .frame(width: 24, height: 24)
                    .background(viewModel.showSidebar ? SnapPinTheme.accent.opacity(0.16) : SnapPinTheme.subtleFill, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(L10n.t("Show or hide chat history", zh: "展开/收起历史会话清单"))

            Image(systemName: "sparkles")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(SnapPinTheme.accent)

            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.t("Ask AI", zh: "向 AI 提问"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(viewModel.sessionNotice.isEmpty ? L10n.t("Closes after 3 min idle", zh: "置顶贴图 · 3分无操作自动关闭") : L10n.t("\(viewModel.sessionNotice) · 3 min idle", zh: "\(viewModel.sessionNotice) · 3分无操作自动关闭"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            // 思考强度一键切换胶囊（关 / 低 / 中 / 高）
            Menu {
                ForEach(AIReasoningEffort.allCases) { level in
                    Button {
                        onUserActivity()
                        AppSettings.shared.aiVisionReasoningEffort = level
                    } label: {
                        HStack {
                            Text(level.title)
                            if AppSettings.shared.aiVisionReasoningEffort == level {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(AppSettings.shared.aiVisionReasoningEffort.shortTitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(SnapPinTheme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(SnapPinTheme.accent.opacity(0.14), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L10n.t("Set AI reasoning effort", zh: "调整 AI 对话思考强度"))

            // 当前 AI 识图模型切换入口
            Button(action: onOpenModelSettings) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(AppSettings.shared.resolvedAIVisionConfig != nil ? SnapPinTheme.success : SnapPinTheme.warning)
                        .frame(width: 6, height: 6)
                    Text(viewModel.currentModelBadge)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(SnapPinTheme.subtleFill, in: Capsule())
            }
            .buttonStyle(.plain)
            .help(L10n.t("Choose a provider and vision model", zh: "点击配置 AI 提问专用平台与多模态模型"))

            Button {
                onUserActivity()
                viewModel.startFreshSession()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(SnapPinTheme.subtleFill, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(L10n.t("Start a new conversation", zh: "开启新会话"))

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(SnapPinTheme.subtleFill, in: Circle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("Close (Esc)", zh: "关闭 (Esc)"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(AIChatDragHandle())
    }

    // MARK: - Sidebar (会话历史清单)

    private var sidebarView: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.t("History (\(store.sessions.count))", zh: "历史会话 (\(store.sessions.count))"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    onUserActivity()
                    viewModel.startFreshSession()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(SnapPinTheme.accent)
                }
                .buttonStyle(.plain)
                .help(L10n.t("New Conversation", zh: "新建会话"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)

            Divider()

            if store.sessions.isEmpty {
                Spacer()
                Text(L10n.t("No conversations yet", zh: "暂无历史会话"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(store.sessions) { session in
                            let isSelected = viewModel.activeSession?.id == session.id
                            HStack(spacing: 6) {
                                Button {
                                    onUserActivity()
                                    viewModel.selectSession(session.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(session.displayTitle)
                                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                            .foregroundStyle(isSelected ? .primary : .secondary)
                                            .lineLimit(1)
                                        HStack(spacing: 4) {
                                            Text(Self.relativeTime(session.lastActiveAt))
                                            Text(L10n.t("· \(session.messages.count) messages", zh: "· \(session.messages.count) 条"))
                                        }
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.tertiary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    onUserActivity()
                                    store.deleteSession(session.id)
                                    if viewModel.activeSessionID == session.id {
                                        viewModel.activeSessionID = store.sessions.first?.id
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                                .help(L10n.t("Delete this conversation", zh: "删除此会话"))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(isSelected ? SnapPinTheme.accent.opacity(0.20) : Color.clear)
                            )
                        }
                    }
                    .padding(6)
                }
            }
        }
        .background(SnapPinTheme.secondarySurface)
    }

    // MARK: - Messages

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if AppSettings.shared.resolvedAIVisionConfig == nil {
                        // 首次未配置任何 AI 模型时，呈现清晰配置引导卡片并一键直达「AI 模型库」
                        VStack(spacing: 12) {
                            Image(systemName: "cpu.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(SnapPinTheme.accent)
                            Text(L10n.t("Choose a model to use Ask AI", zh: "首次使用「向 AI 提问」需先配置模型"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(L10n.t("Add a provider API key in AI Models, then choose a vision model in AI Chat.", zh: "请先在「AI 模型库」中填写任意平台（如免费智谱清言、Google Gemini 或自定义中转站）的 API Key，再在「AI 对话」选择具体模型即可开始识图对话。"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button {
                                onOpenModelSettings()
                            } label: {
                                Label(L10n.t("Open AI Models", zh: "前往配置 AI 模型库"), systemImage: "gearshape.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 44)
                        .padding(.horizontal, 24)
                    } else if let session = viewModel.activeSession, !session.messages.isEmpty {
                        ForEach(session.messages) { msg in
                            messageBubble(msg)
                                .id(msg.id)
                        }
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.badge.checkmark")
                                .font(.system(size: 28))
                                .foregroundStyle(SnapPinTheme.hudCyan.opacity(0.85))
                            Text(L10n.t("Screenshot ready. Type a question or press Return to send it.", zh: "截图已就绪，输入问题或直接按回车即可发送"))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Text(L10n.t("A screenshot sent within five minutes continues this conversation.", zh: "5 分钟内再次截图提问将自动延续本会话，超过 5 分钟自动开启新会话"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 54)
                        .padding(.horizontal, 20)
                    }

                    if viewModel.isSending {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L10n.t("Analyzing the screenshot…", zh: "AI 正在识图思考中..."))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(SnapPinTheme.subtleFill, in: RoundedRectangle(cornerRadius: 10))
                        .id("loading_anchor")
                    }

                    if let err = viewModel.errorMessage {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.system(size: 12))
                            Text(err)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.orange.opacity(0.95))
                                .textSelection(.enabled)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(14)
            }
            .onChange(of: viewModel.activeSession?.messages.count ?? 0) { _, _ in
                if let lastID = viewModel.activeSession?.messages.last?.id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
            .onChange(of: viewModel.isSending) { _, sending in
                if sending {
                    withAnimation { proxy.scrollTo("loading_anchor", anchor: .bottom) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func messageBubble(_ msg: AIChatMessage) -> some View {
        let isUser = msg.role == .user
        VStack(alignment: isUser ? .trailing : .leading, spacing: 5) {
            if let fn = msg.imageFileName, let img = store.loadAttachmentImage(fileName: fn) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 260, maxHeight: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(SnapPinTheme.cardBorder, lineWidth: 0.75))
            }

            HStack(alignment: .top, spacing: 6) {
                if isUser { Spacer(minLength: 40) }
                VStack(alignment: .leading, spacing: 6) {
                    Text(msg.text)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)

                    if !isUser {
                        HStack(spacing: 10) {
                            Button {
                                onUserActivity()
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.setString(msg.text, forType: .string)
                                SoundFeedback.play(.copy)
                                ToastHUD.shared.show(L10n.t("Copied AI reply", zh: "已复制 AI 回复"))
                            } label: {
                                Label(L10n.t("Copy", zh: "复制"), systemImage: "doc.on.doc")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)

                            Button {
                                onUserActivity()
                                PinManager.shared.pinTextCard(msg.text)
                            } label: {
                                Label(L10n.t("Pin Note", zh: "贴便签"), systemImage: "pin")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(isUser ? SnapPinTheme.accent.opacity(0.16) : SnapPinTheme.subtleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(isUser ? SnapPinTheme.accent.opacity(0.32) : SnapPinTheme.cardBorder, lineWidth: 0.75)
                )
                if !isUser { Spacer(minLength: 24) }
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    // MARK: - Composer

    private var composerArea: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let img = viewModel.pendingAttachmentImage {
                HStack(spacing: 8) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 54, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(SnapPinTheme.hudCyan.opacity(0.6), lineWidth: 1))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if viewModel.isAnalyzingContent {
                                ProgressView().controlSize(.mini)
                                Text(L10n.t("Analyzing image content…", zh: "分析画面内容..."))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            } else if viewModel.sendAsTextOnly && !viewModel.extractedPureText.isEmpty {
                                Text(L10n.t("📝 Text only (\(viewModel.extractedPureText.count) characters)", zh: "📝 纯文字直发（\(viewModel.extractedPureText.count) 字 · 省流极速）"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(SnapPinTheme.success)
                            } else {
                                Text(L10n.t("🖼️ Send original image", zh: "🖼️ 原图识图模式"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(SnapPinTheme.accent)
                            }

                            if !viewModel.isAnalyzingContent && !viewModel.extractedPureText.isEmpty {
                                Button(viewModel.sendAsTextOnly ? L10n.t("Send Image Instead", zh: "改发原图") : L10n.t("Send Text Instead", zh: "改发纯文字")) {
                                    onUserActivity()
                                    viewModel.sendAsTextOnly.toggle()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(SnapPinTheme.subtleFill, in: Capsule())
                                .foregroundStyle(.primary)
                            }
                        }
                        Text(viewModel.contentAnalysisHint.isEmpty ? L10n.t("Type a question or press Return to send", zh: "输入问题或直接回车发送") : viewModel.contentAnalysisHint)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        onUserActivity()
                        viewModel.removeAttachment()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(SnapPinTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                TextField(
                    viewModel.pendingAttachmentImage != nil
                        ? L10n.t("Ask about this screenshot…", zh: "输入想问的问题（留空直接回车亦可发送）...")
                        : L10n.t("Ask a follow-up…", zh: "继续追问..."),
                    text: $viewModel.draftPrompt
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(SnapPinTheme.subtleFill, in: RoundedRectangle(cornerRadius: 8))
                .focused($inputFocused)
                .onChange(of: viewModel.draftPrompt) { _, _ in
                    onUserActivity()
                }
                .onSubmit {
                    viewModel.sendCurrentDraft(onActivity: onUserActivity)
                }

                Button {
                    viewModel.sendCurrentDraft(onActivity: onUserActivity)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(canSend ? SnapPinTheme.accent : Color.secondary.opacity(0.35))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help(L10n.t("Send (Return)", zh: "发送 (Enter)"))
            }
        }
        .padding(10)
        .background(SnapPinTheme.secondarySurface)
    }

    private var canSend: Bool {
        !viewModel.isSending && (viewModel.pendingAttachmentCGImage != nil || !viewModel.draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private static func relativeTime(_ date: Date) -> String {
        let diff = Int(Date().timeIntervalSince(date))
        if diff < 60 { return L10n.t("Just now", zh: "刚刚") }
        if diff < 3600 { return L10n.t("\(diff / 60) min ago", zh: "\(diff / 60) 分钟前") }
        if diff < 86400 { return L10n.t("\(diff / 3600) hr ago", zh: "\(diff / 3600) 小时前") }
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: date)
    }
}

private struct AIChatDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

private struct AIChatBackdropView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
