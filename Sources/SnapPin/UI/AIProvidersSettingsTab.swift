import Foundation
import AppKit
import SwiftUI
import SnapPinCore

// MARK: - Tab 4: AI 模型库（统一管理内置与多自定义服务商的 API Key、Base URL 与连通性测试）

struct AIProvidersSettingsTab: View {
    @ObservedObject var settings: AppSettings
    let onJumpToTranslation: () -> Void
    let onJumpToAIChat: () -> Void

    @State private var selectedProviderID: String = "zhipu"
    @State private var draftBaseURL: String = ""
    @State private var draftAPIKey: String = ""
    @State private var draftModel: String = ""
    @State private var revealAPIKey: Bool = false

    @State private var fetchedModelsByProvider: [String: [TranslationService.ModelCandidate]] = [:]
    @State private var isFetchingModels: Bool = false
    @State private var fetchStatus: String?
    @State private var isModelListExpanded: Bool = false
    @State private var modelSearchText: String = ""

    @State private var testStatus: String?
    @State private var isTesting: Bool = false

    @State private var draftCustomName: String = ""

    private var builtInPresets: [TranslationService.ProviderPreset] {
        TranslationService.ProviderPreset.all.filter { $0.id != "custom" }
    }

    private var customPresets: [TranslationService.ProviderPreset] {
        settings.customProviders.map { entry in
            TranslationService.ProviderPreset(
                id: entry.id,
                name: entry.name,
                baseURL: "",
                apiKeyURL: nil,
                note: "自定义 OpenAI 兼容接口（可用于云端翻译或 AI 对话）",
                supplementalFreeModels: []
            )
        }
    }

    private var allVisiblePresets: [TranslationService.ProviderPreset] {
        builtInPresets + customPresets
    }

    private var isSelectedCustomProvider: Bool {
        settings.customProviders.contains(where: { $0.id == selectedProviderID })
    }

    private var currentPreset: TranslationService.ProviderPreset {
        allVisiblePresets.first(where: { $0.id == selectedProviderID })
            ?? allVisiblePresets[0]
    }

    private var currentFetchedModels: [TranslationService.ModelCandidate] {
        fetchedModelsByProvider[selectedProviderID] ?? []
    }

    private var filteredFetchedModels: [TranslationService.ModelCandidate] {
        let q = modelSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return currentFetchedModels }
        return currentFetchedModels.filter {
            $0.id.lowercased().contains(q) || $0.tier.badge.lowercased().contains(q)
        }
    }

    private var configuredCount: Int {
        settings.providerConfigs.values.filter(\.isConfigured).count
    }

    private var verifiedCount: Int {
        settings.providerConfigs.values.filter { $0.isConfigured && $0.isVerified }.count
    }

    private func translationSlotIndices(for providerID: String) -> [Int] {
        settings.translationSlots.enumerated()
            .filter { $0.element.providerID == providerID }
            .map { $0.offset + 1 }
    }

    private func isUsedByAIChat(_ providerID: String) -> Bool {
        if let pid = settings.aiVisionProviderID, settings.providerConfigs[pid]?.isConfigured == true {
            return pid == providerID
        }
        return false
    }

    private func usageSummary(for providerID: String) -> String? {
        var parts: [String] = []
        let slots = translationSlotIndices(for: providerID)
        if !slots.isEmpty {
            let slotStr = slots.map { "#\($0)" }.joined(separator: "/")
            parts.append("翻译 \(slotStr)")
        }
        if isUsedByAIChat(providerID) {
            parts.append("AI 对话")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 10) {
            // 顶部极简概览条
            HStack(spacing: 10) {
                Image(systemName: "cpu.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(SnapPinTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("AI 模型配置中心")
                        .font(.system(size: 13, weight: .semibold))
                    Text("统一管理各平台 API Key 与接口地址；翻译与 AI 对话各自独立选用具体模型。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                HStack(spacing: 6) {
                    Text("已配置 \(configuredCount)")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(SnapPinTheme.accent.opacity(0.12), in: Capsule())
                        .foregroundStyle(SnapPinTheme.accent)
                    if verifiedCount > 0 {
                        Text("已验证 \(verifiedCount)")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(SnapPinTheme.success.opacity(0.14), in: Capsule())
                            .foregroundStyle(SnapPinTheme.success)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            // 下方主区：左侧分组服务商列表 + 右侧卡片化配置区
            HStack(spacing: 0) {
                // 左侧分组列表
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("内置服务商")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 4)
                                .padding(.bottom, 2)

                            ForEach(builtInPresets) { preset in
                                providerSidebarRow(preset: preset)
                            }

                            if !customPresets.isEmpty {
                                Text("自定义接口")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 10)
                                    .padding(.bottom, 2)

                                ForEach(customPresets) { preset in
                                    providerSidebarRow(preset: preset)
                                }
                            }
                        }
                        .padding(6)
                    }

                    Divider()

                    Button {
                        let created = settings.addCustomProvider()
                        selectProvider(created.id)
                    } label: {
                        Label("新增自定义接口", systemImage: "plus.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(SnapPinTheme.accent)
                    .padding(.horizontal, 8)
                }
                .frame(width: 218)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))

                Divider()

                // 右侧选中平台详情区
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        // 平台标题头 + 状态胶囊 + 快捷操作
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 7) {
                                    Text(currentPreset.name)
                                        .font(.system(size: 15, weight: .semibold))

                                    let savedCfg = settings.providerConfigs[selectedProviderID]
                                    if savedCfg?.isVerified == true {
                                        Label("已验证", systemImage: "checkmark.seal.fill")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(SnapPinTheme.success.opacity(0.14), in: Capsule())
                                            .foregroundStyle(SnapPinTheme.success)
                                    } else if savedCfg?.isConfigured == true {
                                        Text("待验证")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(SnapPinTheme.warning.opacity(0.15), in: Capsule())
                                            .foregroundStyle(SnapPinTheme.warning)
                                    } else {
                                        Text("未配置")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.secondary.opacity(0.12), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(currentPreset.note)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if let keyURLStr = currentPreset.apiKeyURL, let keyURL = URL(string: keyURLStr) {
                                Button {
                                    NSWorkspace.shared.open(keyURL)
                                } label: {
                                    Label("获取 Key", systemImage: "arrow.up.right.square")
                                        .font(.system(size: 11.5))
                                }
                                .controlSize(.small)
                            }

                            if isSelectedCustomProvider {
                                Button(role: .destructive) {
                                    let removingID = selectedProviderID
                                    settings.removeCustomProvider(id: removingID)
                                    selectProvider(allVisiblePresets.first?.id ?? "zhipu")
                                } label: {
                                    Label("删除接口", systemImage: "trash")
                                        .font(.system(size: 11.5))
                                }
                                .controlSize(.small)
                            }
                        }

                        // 卡片 1：连接凭证
                        VStack(alignment: .leading, spacing: 11) {
                            if let warning = settings.credentialWarning {
                                Text(warning).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                            }
                            Text("连接凭证")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)

                            if isSelectedCustomProvider {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("显示名称")
                                        .font(.system(size: 12, weight: .medium))
                                    TextField("例如：中转站 / 公司内部接口 / 本地 Ollama", text: $draftCustomName)
                                        .textFieldStyle(.roundedBorder)
                                        .onChange(of: draftCustomName) { _, newName in
                                            let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                                            if !trimmed.isEmpty {
                                                settings.renameCustomProvider(id: selectedProviderID, name: trimmed)
                                            }
                                        }
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("API Key")
                                        .font(.system(size: 12, weight: .medium))
                                    Spacer()
                                    Button {
                                        revealAPIKey.toggle()
                                    } label: {
                                        Label(revealAPIKey ? "隐藏" : "显示", systemImage: revealAPIKey ? "eye.slash" : "eye")
                                            .font(.system(size: 11))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                }
                                HStack(spacing: 6) {
                                    Group {
                                        if revealAPIKey {
                                            TextField("粘贴该平台的 API Key（本地 Ollama 可留空）", text: $draftAPIKey)
                                        } else {
                                            SecureField("粘贴该平台的 API Key（本地 Ollama 可留空）", text: $draftAPIKey)
                                        }
                                    }
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .onChange(of: draftAPIKey) { _, _ in persistDraft(markUnverified: true) }

                                    Button("粘贴") {
                                        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                                           !clip.isEmpty {
                                            draftAPIKey = clip
                                            persistDraft(markUnverified: true)
                                        }
                                    }
                                    .controlSize(.regular)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Base URL")
                                    .font(.system(size: 12, weight: .medium))
                                TextField("https://api.example.com/v1", text: $draftBaseURL)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .onChange(of: draftBaseURL) { _, _ in persistDraft(markUnverified: true) }
                            }
                        }
                        .padding(12)
                        .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(SnapPinTheme.cardBorder, lineWidth: 1))

                        // 卡片 2：默认 / 测试模型与模型列表
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("默认 / 测试模型")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text("用于下方连通性验证与缺省预填；翻译与 AI 对话可各自独立指定不同模型。")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    fetchModels()
                                } label: {
                                    if isFetchingModels {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Label("拉取模型列表", systemImage: "arrow.triangle.2.circlepath")
                                            .font(.system(size: 11.5))
                                    }
                                }
                                .controlSize(.small)
                                .disabled(isFetchingModels || draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            TextField("输入或拉取模型 ID（如 glm-4-flash / gemini-3.1-flash-lite）", text: $draftModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .onChange(of: draftModel) { _, _ in persistDraft(markUnverified: false) }

                            if !currentFetchedModels.isEmpty {
                                VStack(spacing: 6) {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            isModelListExpanded.toggle()
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: isModelListExpanded ? "chevron.down" : "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(.secondary)
                                            Text(isModelListExpanded ? "收起可用模型（共 \(currentFetchedModels.count) 个）" : "展开浏览可用模型（共 \(currentFetchedModels.count) 个）")
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            if !draftModel.isEmpty {
                                                Text(draftModel)
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(SnapPinTheme.accent)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
                                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(SnapPinTheme.cardBorder, lineWidth: 1))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if isModelListExpanded {
                                        VStack(spacing: 5) {
                                            HStack(spacing: 6) {
                                                Image(systemName: "magnifyingglass")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.secondary)
                                                TextField("搜索模型名称（如 flash / pro / mini / free）...", text: $modelSearchText)
                                                    .textFieldStyle(.plain)
                                                    .font(.system(size: 12))
                                                if !modelSearchText.isEmpty {
                                                    Button {
                                                        modelSearchText = ""
                                                    } label: {
                                                        Image(systemName: "xmark.circle.fill")
                                                            .font(.system(size: 11))
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                                            .padding(.horizontal, 6)
                                            .padding(.top, 6)

                                            if filteredFetchedModels.isEmpty {
                                                Text("未找到匹配「\(modelSearchText)」的模型")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .padding(.vertical, 12)
                                            } else {
                                                ScrollView {
                                                    VStack(spacing: 2) {
                                                        ForEach(filteredFetchedModels) { candidate in
                                                            let isPicked = draftModel == candidate.id
                                                            let badgeColor: Color = {
                                                                switch candidate.tier {
                                                                case .freeRecommended: return SnapPinTheme.success
                                                                case .recommended:     return SnapPinTheme.accent
                                                                case .suitable:        return .secondary
                                                                case .slow:            return SnapPinTheme.warning
                                                                }
                                                            }()
                                                            Button {
                                                                draftModel = candidate.id
                                                                persistDraft(markUnverified: false)
                                                                withAnimation(.easeInOut(duration: 0.16)) {
                                                                    isModelListExpanded = false
                                                                }
                                                            } label: {
                                                                HStack(spacing: 6) {
                                                                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                                                        .font(.system(size: 12))
                                                                        .foregroundStyle(isPicked ? SnapPinTheme.accent : Color.secondary.opacity(0.45))
                                                                    Text(candidate.id)
                                                                        .font(.system(size: 12, weight: isPicked ? .semibold : .regular, design: .monospaced))
                                                                        .foregroundStyle(.primary)
                                                                        .lineLimit(1)
                                                                    Spacer(minLength: 4)
                                                                    if candidate.tier == .freeRecommended {
                                                                        Text("免费")
                                                                            .font(.system(size: 10, weight: .semibold))
                                                                            .padding(.horizontal, 6)
                                                                            .padding(.vertical, 1.5)
                                                                            .background(badgeColor.opacity(0.14), in: Capsule())
                                                                            .foregroundStyle(badgeColor)
                                                                    } else if candidate.tier == .recommended {
                                                                        Text("轻量高速")
                                                                            .font(.system(size: 10, weight: .medium))
                                                                            .padding(.horizontal, 6)
                                                                            .padding(.vertical, 1.5)
                                                                            .background(badgeColor.opacity(0.12), in: Capsule())
                                                                            .foregroundStyle(badgeColor)
                                                                    }
                                                                }
                                                                .padding(.horizontal, 8)
                                                                .padding(.vertical, 5)
                                                                .background(
                                                                    RoundedRectangle(cornerRadius: 6)
                                                                        .fill(isPicked ? SnapPinTheme.accent.opacity(0.12) : Color.clear)
                                                                )
                                                                .contentShape(Rectangle())
                                                            }
                                                            .buttonStyle(.plain)
                                                        }
                                                    }
                                                    .padding(.horizontal, 4)
                                                    .padding(.bottom, 5)
                                                }
                                                .frame(maxHeight: 146)
                                            }
                                        }
                                        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(SnapPinTheme.cardBorder, lineWidth: 1))
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                    }
                                }
                            }

                            if let fetchStatus {
                                Text(fetchStatus)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(fetchStatus.hasPrefix("✅") ? SnapPinTheme.success : SnapPinTheme.warning)
                            }
                        }
                        .padding(12)
                        .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(SnapPinTheme.cardBorder, lineWidth: 1))

                        // 底部状态与操作栏
                        HStack(spacing: 8) {
                            if let usage = usageSummary(for: selectedProviderID) {
                                Label("正在用于：\(usage)", systemImage: "link.circle.fill")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else if currentDraftConfig.isConfigured {
                                HStack(spacing: 6) {
                                    Button("去配翻译 →") { onJumpToTranslation() }
                                        .buttonStyle(.link)
                                        .font(.system(size: 11.5))
                                    Text("·").foregroundStyle(.tertiary)
                                    Button("去配 AI 对话 →") { onJumpToAIChat() }
                                        .buttonStyle(.link)
                                        .font(.system(size: 11.5))
                                }
                            } else {
                                Text("填写 API Key 后即可在翻译与 AI 对话中选用")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            if settings.providerConfigs[selectedProviderID] != nil {
                                Button("清空") {
                                    settings.clearConfig(for: selectedProviderID)
                                    loadDraft(for: selectedProviderID)
                                    fetchStatus = nil
                                    testStatus = nil
                                }
                                .controlSize(.regular)
                            }

                            Button {
                                runConnectionTest()
                            } label: {
                                if isTesting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("测试连接", systemImage: "bolt.horizontal.circle.fill")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                            .disabled(isTesting || !currentDraftConfig.isConfigured)
                        }

                        if let testStatus {
                            Text(testStatus)
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill((testStatus.hasPrefix("✅") ? SnapPinTheme.success : SnapPinTheme.warning).opacity(0.12))
                                )
                                .foregroundStyle(testStatus.hasPrefix("✅") ? SnapPinTheme.success : SnapPinTheme.warning)
                        }
                    }
                    .padding(14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
        .onAppear {
            let initial = settings.providerConfigs.keys.first ?? "zhipu"
            selectProvider(initial)
        }
    }

    @ViewBuilder
    private func providerSidebarRow(preset: TranslationService.ProviderPreset) -> some View {
        let cfg = settings.providerConfigs[preset.id]
        let configured = cfg?.isConfigured == true
        let verified = cfg?.isVerified == true
        let usedInTranslation = !translationSlotIndices(for: preset.id).isEmpty
        let usedInChat = isUsedByAIChat(preset.id)
        let isSelected = selectedProviderID == preset.id

        Button {
            selectProvider(preset.id)
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(verified ? SnapPinTheme.success : (configured ? SnapPinTheme.warning : Color.secondary.opacity(0.25)))
                    .frame(width: 7, height: 7)

                Text(preset.name)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                HStack(spacing: 3) {
                    if usedInTranslation {
                        Text("译")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(SnapPinTheme.accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(SnapPinTheme.accent)
                    }
                    if usedInChat {
                        Text("对话")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.purple.opacity(0.16), in: Capsule())
                            .foregroundStyle(.purple)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var currentDraftConfig: TranslationProviderConfig {
        TranslationProviderConfig(
            baseURL: draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
            model: draftModel.trimmingCharacters(in: .whitespacesAndNewlines),
            isVerified: settings.providerConfigs[selectedProviderID]?.isVerified ?? false
        )
    }

    private func selectProvider(_ id: String) {
        selectedProviderID = id
        revealAPIKey = false
        fetchStatus = nil
        testStatus = nil
        isModelListExpanded = false
        modelSearchText = ""
        loadDraft(for: id)
    }

    private func loadDraft(for id: String) {
        let preset = allVisiblePresets.first(where: { $0.id == id })
        let saved = settings.providerConfigs[id]
        draftCustomName = settings.customProviders.first(where: { $0.id == id })?.name ?? ""
        draftBaseURL = saved?.baseURL.isEmpty == false ? saved!.baseURL : (preset?.baseURL ?? "")
        // 严格只读取该平台自己的 API Key 与 Model，其他未配置平台一定保持空白！
        draftAPIKey = saved?.apiKey ?? ""
        draftModel = saved?.model ?? ""
    }

    private func persistDraft(markUnverified: Bool) {
        var cfg = currentDraftConfig
        if markUnverified {
            cfg.isVerified = false
        }
        let defaultURL = currentPreset.baseURL
        let hasUserInput = !cfg.apiKey.isEmpty || !cfg.model.isEmpty || (cfg.baseURL != defaultURL && !cfg.baseURL.isEmpty)
        if hasUserInput {
            settings.updateConfig(cfg, for: selectedProviderID)
        } else {
            settings.clearConfig(for: selectedProviderID)
        }
    }

    private func fetchModels() {
        isFetchingModels = true
        fetchStatus = "正在拉取该平台的可用模型列表..."
        let pid = selectedProviderID
        let url = draftBaseURL
        let key = draftAPIKey

        Task {
            defer { isFetchingModels = false }
            do {
                let models = try await TranslationService.fetchAvailableModels(baseURL: url, apiKey: key)
                guard selectedProviderID == pid, draftBaseURL == url, draftAPIKey == key else { return }
                fetchedModelsByProvider[pid] = models
                modelSearchText = ""
                let freeCount = models.filter { $0.tier == .freeRecommended }.count
                if models.isEmpty {
                    fetchStatus = "⚠️ 接口返回成功，但未发现可用对话模型，请手动输入模型 ID。"
                } else {
                    if draftModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !models.contains(where: { $0.id == draftModel }) {
                        draftModel = models[0].id
                        persistDraft(markUnverified: false)
                    }
                    isModelListExpanded = true
                    let freeHint = freeCount > 0 ? "（含 \(freeCount) 个免费模型）" : ""
                    fetchStatus = "✅ 已拉取 \(models.count) 个可用模型\(freeHint)，已预选 \(draftModel)"
                }
            } catch {
                guard selectedProviderID == pid, draftBaseURL == url, draftAPIKey == key else { return }
                fetchStatus = "⚠️ \(error.localizedDescription)"
            }
        }
    }

    private func runConnectionTest() {
        isTesting = true
        testStatus = "正在验证 \(currentPreset.name) 接口连通性..."
        let pid = selectedProviderID
        let cfg = currentDraftConfig

        Task {
            defer { isTesting = false }
            do {
                let res = try await TranslationService.translate(
                    text: "Hello",
                    target: .zhHans,
                    overrideConfig: cfg
                )
                guard selectedProviderID == pid, currentDraftConfig == cfg else { return }
                var verifiedCfg = cfg
                verifiedCfg.isVerified = true
                settings.updateConfig(verifiedCfg, for: pid)
                testStatus = settings.credentialWarning ?? "✅ 连接验证通过（\(res.durationMs)ms · 模型 \(cfg.model) 可用），配置已保存。"
            } catch {
                guard selectedProviderID == pid, currentDraftConfig == cfg else { return }
                testStatus = "⚠️ 连接测试失败：\(error.localizedDescription)"
            }
        }
    }
}
