import Foundation
import AppKit
import SwiftUI
import SnapPinCore
#if canImport(Translation)
import Translation
#endif

// MARK: - Tab 4.2: 翻译（Apple 本地离线引擎 + 最多 3 槽位云端容灾顺序队列，每槽位独立选服务商与具体模型）

struct TranslationSettingsTab: View {
    @ObservedObject var settings: AppSettings
    let onJumpToProviders: () -> Void

    @State private var applePackStatus: String = L10n.t("Checking…", zh: "检测中...")
    @State private var applePackInstalled: Bool = false
    @State private var slotModelsCache: [UUID: [TranslationService.ModelCandidate]] = [:]
    @State private var expandedSlotID: UUID?
    @State private var slotSearchText: String = ""
    @State private var fetchingSlotID: UUID?
    @State private var testingSlotID: UUID?
    @State private var slotStatusMessage: [UUID: String] = [:]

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
                    note: L10n.t("Custom Endpoint", zh: "自定义接口"),
                    supplementalFreeModels: []
                )
            }
        return builtIn + customs
    }

    var body: some View {
        VStack(spacing: 12) {
            // 顶部 Apple 本地离线翻译状态条
            HStack(spacing: 10) {
                Image(systemName: applePackInstalled ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(applePackInstalled ? .green : .orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("Apple On-Device Translation (English ↔ Simplified Chinese)", zh: "Apple 系统本地离线翻译（英 ↔ 简中 · ~80ms · 永久免费）"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(applePackStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if !applePackInstalled {
                    Button(L10n.t("Download Languages", zh: "下载离线包")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                } else {
                    Text(L10n.t("On-Device Ready", zh: "本地已就绪"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.15), in: Capsule())
                        .foregroundStyle(.green)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            // 云端翻译容灾队列（最多 3 个，按 #1 → #2 → #3 顺序尝试，首成功即停，全失败自动回退本地）
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("Cloud Translation Priority (Up to 3 Models)", zh: "云端翻译模型顺位（最多 3 个 · 首成功即停 · 全失败回退本地）"))
                            .font(.system(size: 13, weight: .semibold))
                        Text(L10n.t("Choose and reorder translation models from your configured providers. If they all fail, the on-device translation is kept when available.", zh: "从「AI 模型库」已配置的服务商中挑选并单独指定适合翻译的轻量高速模型，支持随时增删与调序。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !configuredPresets.isEmpty {
                        Button {
                            let used = Set(settings.translationSlots.map(\.providerID))
                            let nextProvider = configuredPresets.first(where: { !used.contains($0.id) }) ?? configuredPresets[0]
                            settings.addTranslationSlot(providerID: nextProvider.id)
                        } label: {
                            Label(L10n.t("Add Model (\(settings.translationSlots.count)/3)", zh: "添加模型 (\(settings.translationSlots.count)/3)"), systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(settings.translationSlots.count >= 3)
                    }
                }

                if configuredPresets.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "cpu")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text(L10n.t("No providers configured in AI Models", zh: "尚未在「AI 模型库」配置任何服务商"))
                            .font(.subheadline.weight(.medium))
                        Text(L10n.t("Configure a provider in AI Models before selecting a translation model.", zh: "请先配置至少一个平台（如智谱、Gemini、自定义中转站）的 API Key，再回来挑选翻译模型。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button(L10n.t("Open AI Models", zh: "前往「AI 模型库」配置")) {
                            onJumpToProviders()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if settings.translationSlots.isEmpty {
                    VStack(spacing: 8) {
                        Text(L10n.t("No cloud translation models configured. Only Apple on-device translation is enabled.", zh: "当前未添加云端翻译模型（仅使用 Apple 本地离线翻译）"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button(L10n.t("Add First Cloud Model", zh: "添加第 1 顺位云端翻译模型")) {
                            settings.addTranslationSlot(providerID: configuredPresets[0].id)
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(Array(settings.translationSlots.enumerated()), id: \.element.id) { idx, slot in
                                translationSlotCard(index: idx, slot: slot)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.09), lineWidth: 1))
        }
        .onAppear {
            checkApplePackStatus()
        }
    }

    @ViewBuilder
    private func translationSlotCard(index: Int, slot: TranslationSlot) -> some View {
        let models = slotModelsCache[slot.id] ?? []
        let filtered = slotSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? models
            : models.filter { $0.id.lowercased().contains(slotSearchText.lowercased()) }

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("#\(index + 1)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(SnapPinTheme.accent.opacity(0.18), in: Capsule())
                    .foregroundStyle(SnapPinTheme.accent)

                Picker("", selection: Binding(
                    get: { slot.providerID },
                    set: { newPID in
                        let fallbackModel = settings.providerConfigs[newPID]?.model ?? ""
                        settings.updateTranslationSlot(id: slot.id, providerID: newPID, model: fallbackModel)
                        slotModelsCache[slot.id] = nil
                        if expandedSlotID == slot.id { expandedSlotID = nil }
                    }
                )) {
                    ForEach(configuredPresets) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                .labelsHidden()
                .frame(width: 185)

                TextField(L10n.t("Enter or fetch a translation model ID", zh: "填写或拉取翻译模型 ID"), text: Binding(
                    get: { slot.model },
                    set: { settings.updateTranslationSlot(id: slot.id, model: $0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))

                Button {
                    fetchModelsForSlot(slot)
                } label: {
                    if fetchingSlotID == slot.id {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .controlSize(.small)
                .help(L10n.t("Fetch models from this provider", zh: "拉取该服务商可用模型列表"))

                Button {
                    testSlot(slot)
                } label: {
                    if testingSlotID == slot.id {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(L10n.t("Test", zh: "测试"))
                    }
                }
                .controlSize(.small)
                .disabled(slot.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    settings.moveTranslationSlot(id: slot.id, delta: -1)
                } label: {
                    Image(systemName: "arrow.up")
                }
                .controlSize(.small)
                .disabled(index == 0)
                .help(L10n.t("Move up", zh: "提高优先顺位"))

                Button {
                    settings.moveTranslationSlot(id: slot.id, delta: 1)
                } label: {
                    Image(systemName: "arrow.down")
                }
                .controlSize(.small)
                .disabled(index >= settings.translationSlots.count - 1)
                .help(L10n.t("Move down", zh: "降低优先顺位"))

                Button(role: .destructive) {
                    settings.removeTranslationSlot(id: slot.id)
                } label: {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .help(L10n.t("Remove model", zh: "移出翻译队列"))
            }

            if expandedSlotID == slot.id && !models.isEmpty {
                VStack(spacing: 4) {
                    TextField(L10n.t("Search models (e.g. flash, mini, free)…", zh: "搜索模型（如 flash / mini / free）..."), text: $slotSearchText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(filtered) { item in
                                let picked = slot.model == item.id
                                Button {
                                    settings.updateTranslationSlot(id: slot.id, model: item.id)
                                    withAnimation(.easeInOut(duration: 0.14)) { expandedSlotID = nil }
                                } label: {
                                    HStack {
                                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                            .font(.caption)
                                            .foregroundStyle(picked ? SnapPinTheme.accent : .secondary)
                                        Text(item.id)
                                            .font(.system(size: 11.5, design: .monospaced))
                                        Spacer()
                                        Text(item.tier.badge)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(item.tier == .freeRecommended ? .green : .secondary)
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
                    .frame(maxHeight: 118)
                }
                .padding(6)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
            }

            if let msg = slotStatusMessage[slot.id] {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(msg.hasPrefix("✅") ? .green : .orange)
            }
        }
        .padding(10)
        .background(SnapPinTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(SnapPinTheme.cardBorder, lineWidth: 1))
    }

    private func fetchModelsForSlot(_ slot: TranslationSlot) {
        guard let cfg = settings.providerConfigs[slot.providerID] else { return }
        fetchingSlotID = slot.id
        slotStatusMessage[slot.id] = nil
        Task {
            defer { if fetchingSlotID == slot.id { fetchingSlotID = nil } }
            do {
                let list = try await TranslationService.fetchAvailableModels(baseURL: cfg.baseURL, apiKey: cfg.apiKey)
                guard settings.translationSlots.contains(slot), settings.providerConfigs[slot.providerID] == cfg else { return }
                slotModelsCache[slot.id] = list
                slotSearchText = ""
                if !list.isEmpty {
                    expandedSlotID = slot.id
                    if slot.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        settings.updateTranslationSlot(id: slot.id, model: list[0].id)
                    }
                }
            } catch {
                guard settings.translationSlots.contains(slot) else { return }
                slotStatusMessage[slot.id] = "⚠️ \(error.localizedDescription)"
            }
        }
    }

    private func testSlot(_ slot: TranslationSlot) {
        guard var cfg = settings.providerConfigs[slot.providerID] else { return }
        cfg.model = slot.model.trimmingCharacters(in: .whitespacesAndNewlines)
        testingSlotID = slot.id
        slotStatusMessage[slot.id] = L10n.t("Testing…", zh: "正在测试...")
        Task {
            defer { if testingSlotID == slot.id { testingSlotID = nil } }
            do {
                let res = try await TranslationService.translate(text: "Hello world", target: .zhHans, overrideConfig: cfg)
                guard settings.translationSlots.contains(slot) else { return }
                slotStatusMessage[slot.id] = L10n.t("✅ Available (\(res.durationMs) ms) → \(res.translatedText)", zh: "✅ 可用（\(res.durationMs)ms）→ \(res.translatedText)")
            } catch {
                guard settings.translationSlots.contains(slot) else { return }
                slotStatusMessage[slot.id] = "⚠️ \(error.localizedDescription)"
            }
        }
    }

    private func checkApplePackStatus() {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            Task {
                let avail = LanguageAvailability()
                let st = await avail.status(
                    from: Locale.Language(identifier: "en"),
                    to: Locale.Language(identifier: "zh-Hans")
                )
                await MainActor.run {
                    switch st {
                    case .installed:
                        applePackInstalled = true
                        applePackStatus = L10n.t("Languages installed. Configured cloud models can return a second result alongside the on-device translation.", zh: "已安装就绪！若下方配置了云端顺位，将本地 + 云端并发展示。")
                    case .supported:
                        applePackInstalled = false
                        applePackStatus = L10n.t("Download English and Simplified Chinese in System Settings → General → Language & Region → Translation Languages.", zh: "尚未下载语言包（系统设置 → 通用 → 语言与地区 → 翻译语言 中下载中/英文）。")
                    default:
                        applePackInstalled = false
                        applePackStatus = L10n.t("On-device languages are unavailable. Translation uses the configured cloud models.", zh: "当前系统暂不支持离线包，将自动使用下方云端翻译队列。")
                    }
                }
            }
            return
        }
        #endif
        applePackInstalled = false
        applePackStatus = L10n.t("This version of macOS uses the configured cloud models.", zh: "当前 macOS 版本将直接使用下方云端翻译队列。")
    }
}
