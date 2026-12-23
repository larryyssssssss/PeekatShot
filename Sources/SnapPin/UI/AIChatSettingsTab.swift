import Foundation
import AppKit
import SwiftUI
import SnapPinCore

// MARK: - Tab 4.5: AI 对话（独立选用服务商、具体对话模型与思考强度）

struct AIChatSettingsTab: View {
    @ObservedObject var settings: AppSettings
    let onJumpToProviders: () -> Void
    @ObservedObject private var sessionStore = AIChatSessionStore.shared
    @State private var fetchedModels: [TranslationService.ModelCandidate] = []
    @State private var isFetching: Bool = false
    @State private var fetchStatus: String?
    @State private var isListExpanded: Bool = false
    @State private var searchText: String = ""

    private var configuredPresets: [TranslationService.ProviderPreset] {
        let builtIn = TranslationService.ProviderPreset.all
            .filter { $0.id != "custom" && settings.providerConfigs[$0.id]?.isConfigured == true }
        let customs = settings.customProviders
            .filter { settings.providerConfigs[$0.id]?.isConfigured == true }
            .map { entry in
                TranslationService.ProviderPreset(
                    id: entry.id,
                    name: entry.name,
                    baseURL: "",
                    apiKeyURL: nil,
                    note: "自定义接口",
                    supplementalFreeModels: []
                )
            }
        return builtIn + customs
    }

    private var selectedProviderID: String {
        if let pid = settings.aiVisionProviderID, settings.providerConfigs[pid]?.isConfigured == true {
            return pid
        }
        return ""
    }

    private var filteredModels: [TranslationService.ModelCandidate] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return fetchedModels }
        return fetchedModels.filter { $0.id.lowercased().contains(q) }
    }

    var body: some View {
        Form {
            Section("AI 对话专属模型与思考强度（从「AI 模型库」已配置平台独立选择，与翻译互不影响）") {
                if configuredPresets.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("尚未在「AI 模型库」配置任何服务商", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("请先在「AI 模型库」中为任意平台或自定义中转站填写 API Key，此处会自动复用其连接信息。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("前往「AI 模型库」配置") {
                            onJumpToProviders()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                } else {
                    Picker("对话服务商", selection: Binding(
                        get: { selectedProviderID },
                        set: { newID in
                            settings.aiVisionProviderID = newID.isEmpty ? nil : newID
                            settings.aiVisionModel = ""
                            fetchedModels = []
                            fetchStatus = nil
                            isListExpanded = false
                        }
                    )) {
                        Text("请选择服务商").tag("")
                        ForEach(configuredPresets) { preset in
                            Text(preset.name).tag(preset.id)
                        }
                    }

                    Picker("思考强度（Reasoning）", selection: $settings.aiVisionReasoningEffort) {
                        ForEach(AIReasoningEffort.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 8) {
                        TextField("多模态识图模型 ID（如 gemini-3.1-flash-lite / glm-4v-flash / gpt-4o-mini）", text: $settings.aiVisionModel)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            fetchVisionModels()
                        } label: {
                            if isFetching {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("拉取模型", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .disabled(isFetching || selectedProviderID.isEmpty)
                    }

                    if !fetchedModels.isEmpty {
                        VStack(spacing: 6) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) { isListExpanded.toggle() }
                            } label: {
                                HStack {
                                    Image(systemName: isListExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                    Text(isListExpanded ? "收起模型列表（共 \(fetchedModels.count) 个）" : "展开选择模型（共 \(fetchedModels.count) 个）")
                                        .font(.caption.weight(.medium))
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isListExpanded {
                                TextField("搜索模型...", text: $searchText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                ScrollView {
                                    VStack(spacing: 2) {
                                        ForEach(filteredModels) { item in
                                            let picked = settings.aiVisionModel == item.id
                                            Button {
                                                settings.aiVisionModel = item.id
                                                withAnimation(.easeInOut(duration: 0.15)) { isListExpanded = false }
                                            } label: {
                                                HStack {
                                                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                                        .font(.caption)
                                                        .foregroundStyle(picked ? SnapPinTheme.accent : .secondary)
                                                    Text(item.id)
                                                        .font(.system(size: 12, design: .monospaced))
                                                    Spacer()
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(picked ? SnapPinTheme.accent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .frame(maxHeight: 130)
                            }
                        }
                    }

                    if let fetchStatus {
                        Text(fetchStatus)
                            .font(.caption)
                            .foregroundStyle(fetchStatus.hasPrefix("✅") ? .green : .orange)
                    }
                }
            }

            Section("置顶浮窗与会话生命周期") {
                LabeledContent("窗口行为", value: "默认置顶贴图态，3 分钟无操作自动关闭")
                LabeledContent("会话延续", value: "5 分钟内再次截图提问延续上次会话，超 5 分钟自动开新会话")
                HStack {
                    Text("已保存 \(sessionStore.sessions.count) 条 AI 识图历史会话")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("打开会话清单...") {
                        AIChatWindowController.shared.showHistoryList()
                    }
                    if !sessionStore.sessions.isEmpty {
                        Button("清空历史", role: .destructive) {
                            sessionStore.clearAll()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func fetchVisionModels() {
        let pid = selectedProviderID
        guard let cfg = settings.providerConfigs[selectedProviderID] else { return }
        isFetching = true
        fetchStatus = "正在拉取该平台可用模型..."
        Task {
            defer { isFetching = false }
            do {
                let list = try await TranslationService.fetchAvailableModels(baseURL: cfg.baseURL, apiKey: cfg.apiKey)
                guard pid == selectedProviderID, settings.providerConfigs[pid] == cfg else { return }
                fetchedModels = list
                searchText = ""
                if !list.isEmpty {
                    isListExpanded = true
                    if settings.aiVisionModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        settings.aiVisionModel = list[0].id
                    }
                    fetchStatus = "✅ 拉取成功：共 \(list.count) 个可用模型（请选择支持图片输入的多模态模型）"
                } else {
                    fetchStatus = "⚠️ 未拉取到模型，请手动填写模型 ID"
                }
            } catch {
                guard pid == selectedProviderID, settings.providerConfigs[pid] == cfg else { return }
                fetchStatus = "⚠️ \(error.localizedDescription)"
            }
        }
    }
}
