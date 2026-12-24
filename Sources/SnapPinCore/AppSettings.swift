import Foundation

public enum ImageSaveFormat: String, CaseIterable, Codable, Sendable {
    case png
    case jpeg
    case tiff

    public var fileExtension: String {
        switch self {
        case .png:  return "png"
        case .jpeg: return "jpg"
        case .tiff: return "tiff"
        }
    }

    public var displayName: String {
        switch self {
        case .png:  return L10n.t("PNG (Lossless)", zh: "PNG（无损）")
        case .jpeg: return L10n.t("JPEG (Smaller Size)", zh: "JPEG（更小体积）")
        case .tiff: return L10n.t("TIFF (High Quality)", zh: "TIFF（高质量）")
        }
    }
}

/// 截屏快捷悬浮卡片（Quick Access）停靠角落：默认左上角并向下堆叠，避免遮挡左下角常用操作
public enum QuickAccessCorner: String, CaseIterable, Codable, Identifiable, Sendable {
    case topLeft
    case bottomLeft
    case topRight
    case bottomRight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .topLeft:     return L10n.t("Top Left (Default)", zh: "左上角（默认）")
        case .bottomLeft:  return L10n.t("Bottom Left", zh: "左下角")
        case .topRight:    return L10n.t("Top Right", zh: "右上角")
        case .bottomRight: return L10n.t("Bottom Right", zh: "右下角")
        }
    }

    public var isTop: Bool { self == .topLeft || self == .topRight }
    public var isLeft: Bool { self == .topLeft || self == .bottomLeft }
}

public enum PinDoubleClickAction: String, CaseIterable, Codable, Sendable {
    case close
    case toggleThumbnail
    case copyImage

    public var displayName: String {
        switch self {
        case .close:           return L10n.t("Close Pin", zh: "关闭贴图")
        case .toggleThumbnail: return L10n.t("Toggle Thumbnail", zh: "折叠/展开缩略图")
        case .copyImage:       return L10n.t("Copy Pinned Image", zh: "复制贴图到剪贴板")
        }
    }
}

/// 单个翻译容灾槽位（从「AI 服务商」已配置平台中任选一个平台 + 指定该平台下的具体翻译模型）
public struct TranslationSlot: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var providerID: String
    public var model: String

    public init(id: UUID = UUID(), providerID: String, model: String) {
        self.id = id
        self.providerID = providerID
        self.model = model
    }
}

/// AI 对话思考强度配置
public enum AIReasoningEffort: String, CaseIterable, Codable, Identifiable, Sendable {
    case off    = "off"
    case low    = "low"
    case medium = "medium"
    case high   = "high"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off:    return L10n.t("Off (Fastest)", zh: "关闭（极速）")
        case .low:    return L10n.t("Low", zh: "低")
        case .medium: return L10n.t("Medium", zh: "中")
        case .high:   return L10n.t("High (Thorough)", zh: "高（深度）")
        }
    }

    public var shortTitle: String {
        switch self {
        case .off:    return L10n.t("Reasoning: Off", zh: "思考:关")
        case .low:    return L10n.t("Reasoning: Low", zh: "思考:低")
        case .medium: return L10n.t("Reasoning: Medium", zh: "思考:中")
        case .high:   return L10n.t("Reasoning: High", zh: "思考:高")
        }
    }
}

/// 用户新增的自定义平台元数据（支持同时配置多个自定义 OpenAI 兼容中转或自建服务）
public struct CustomProviderEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String

    public init(id: String = "custom_\(UUID().uuidString.prefix(6))", name: String) {
        self.id = id
        self.name = name
    }
}

/// 单个翻译服务平台的独立持久化配置
public struct TranslationProviderConfig: Codable, Equatable, Sendable {
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var isVerified: Bool

    public init(baseURL: String = "", apiKey: String = "", model: String = "", isVerified: Bool = false) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.isVerified = isVerified
    }

    public var isConfigured: Bool {
        let hasURL = !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasKeyOrLocal = !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || ["localhost", "127.0.0.1", "[::1]", "::1"].contains(URL(string: baseURL)?.host?.lowercased() ?? "")
        return hasURL && hasKeyOrLocal
    }
}

/// 全局应用配置。首次使用时预设开始截屏快捷键。
public final class AppSettings: ObservableObject {
    public static let onboardingCompletionKey = "com.snappin.didCompleteOnboarding.v1"
    #if NATIVE_GUIDE
    private struct GuideVault: ProviderVault {
        func read() throws -> Data? { nil }
        func write(_ data: Data) throws {}
        func remove() throws {}
    }
    public static let shared = AppSettings(defaults: .standard, vault: GuideVault())
    #else
    public static let shared = AppSettings()
    #endif

    private let defaults: UserDefaults
    private let keyPrefix = "com.snappin.settings."

    @Published public var appLanguage: AppLanguage {
        didSet {
            L10n.currentSetting = appLanguage
            defaults.set(appLanguage.rawValue, forKey: L10n.languageKey)
        }
    }
    @Published public var hotKeys: [HotKeyAction: KeyCombo] {
        didSet { saveHotKeys() }
    }
    @Published public var enableWindowSnapping: Bool {
        didSet { defaults.set(enableWindowSnapping, forKey: keyPrefix + "enableWindowSnapping") }
    }
    @Published public var enableElementSnapping: Bool {
        didSet { defaults.set(enableElementSnapping, forKey: keyPrefix + "enableElementSnapping") }
    }
    @Published public var includeCursorInCapture: Bool {
        didSet { defaults.set(includeCursorInCapture, forKey: keyPrefix + "includeCursorInCapture") }
    }
    public var lastShapeTool: AnnotationTool {
        get {
            defaults.string(forKey: keyPrefix + "lastShapeTool") == AnnotationTool.ellipse.rawValue ? .ellipse : .rectangle
        }
        set {
            guard newValue == .rectangle || newValue == .ellipse else { return }
            defaults.set(newValue.rawValue, forKey: keyPrefix + "lastShapeTool")
        }
    }

    @Published public var defaultColorFormat: ColorFormat {
        didSet { defaults.set(defaultColorFormat.rawValue, forKey: keyPrefix + "defaultColorFormat") }
    }
    @Published public var playFeedbackSound: Bool {
        didSet { defaults.set(playFeedbackSound, forKey: keyPrefix + "playFeedbackSound") }
    }
    @Published public var defaultSaveFormat: ImageSaveFormat {
        didSet { defaults.set(defaultSaveFormat.rawValue, forKey: keyPrefix + "defaultSaveFormat") }
    }
    @Published public var jpegQuality: Double {
        didSet { defaults.set(jpegQuality, forKey: keyPrefix + "jpegQuality") }
    }
    @Published public var defaultSaveDirectory: String {
        didSet { defaults.set(defaultSaveDirectory, forKey: keyPrefix + "defaultSaveDirectory") }
    }
    @Published public var maxHistoryCount: Int {
        didSet { defaults.set(maxHistoryCount, forKey: keyPrefix + "maxHistoryCount") }
    }
    @Published public var autoIndexHistoryOCR: Bool {
        didSet { defaults.set(autoIndexHistoryOCR, forKey: keyPrefix + "autoIndexHistoryOCR") }
    }
    @Published public var pinDefaultShadow: Bool {
        didSet { defaults.set(pinDefaultShadow, forKey: keyPrefix + "pinDefaultShadow") }
    }
    @Published public var pinDoubleClickAction: PinDoubleClickAction {
        didSet { defaults.set(pinDoubleClickAction.rawValue, forKey: keyPrefix + "pinDoubleClickAction") }
    }
    @Published public var autoCopyOCRResult: Bool {
        didSet { defaults.set(autoCopyOCRResult, forKey: keyPrefix + "autoCopyOCRResult") }
    }
    @Published public var showQuickAccessOverlay: Bool {
        didSet { defaults.set(showQuickAccessOverlay, forKey: keyPrefix + "showQuickAccessOverlay") }
    }
    @Published public var menuBarIcon: MenuBarIcon {
        didSet { defaults.set(menuBarIcon.rawValue, forKey: keyPrefix + "menuBarIcon") }
    }

    @Published public var quickAccessCorner: QuickAccessCorner {
        didSet { defaults.set(quickAccessCorner.rawValue, forKey: keyPrefix + "quickAccessCorner") }
    }
    /// 是否已完成首次「隐私自动打码」规则配置（首次点击时引导配置，配置好后后续直接使用）
    @Published public var hasConfiguredPrivacyRedaction: Bool {
        didSet { defaults.set(hasConfiguredPrivacyRedaction, forKey: keyPrefix + "hasConfiguredPrivacyRedaction") }
    }
    /// 隐私自动打码启用的敏感类别集合
    @Published public var enabledSensitiveCategories: Set<SensitiveCategory> {
        didSet {
            let raw = enabledSensitiveCategories.map(\.rawValue)
            defaults.set(raw, forKey: keyPrefix + "enabledSensitiveCategories")
        }
    }
    /// 用户自定义敏感词（逗号或换行分隔，命中即自动打码）
    @Published public var customSensitiveKeywords: String {
        didSet { defaults.set(customSensitiveKeywords, forKey: keyPrefix + "customSensitiveKeywords") }
    }
    /// 「向 AI 提问（多模态识图）」复用的服务平台 ID（与翻译共享 API Key & Base URL，但模型独立选择）
    @Published public var aiVisionProviderID: String? {
        didSet { defaults.set(aiVisionProviderID, forKey: keyPrefix + "aiVisionProviderID") }
    }
    /// 「向 AI 提问」独立选用的多模态模型 ID
    @Published public var aiVisionModel: String {
        didSet { defaults.set(aiVisionModel, forKey: keyPrefix + "aiVisionModel") }
    }
    /// 「向 AI 提问」独立思考强度（关闭/低/中/高）
    @Published public var aiVisionReasoningEffort: AIReasoningEffort {
        didSet { defaults.set(aiVisionReasoningEffort.rawValue, forKey: keyPrefix + "aiVisionReasoningEffort") }
    }

    /// 解析当前「向 AI 提问」实际使用的配置，只允许明确选择的服务商
    public var resolvedAIVisionConfig: (providerID: String, baseURL: String, apiKey: String, model: String)? {
        if let pid = aiVisionProviderID, let cfg = providerConfigs[pid], cfg.isConfigured {
            let model = aiVisionModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalModel = model.isEmpty ? cfg.model.trimmingCharacters(in: .whitespacesAndNewlines) : model
            if !finalModel.isEmpty {
                return (pid, cfg.baseURL.trimmingCharacters(in: .whitespacesAndNewlines), cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines), finalModel)
            }
        }
        return nil
    }
    /// 按平台 ID 独立持久化每个厂商的 Base URL / API Key / Model / 可用状态
    private let vault: ProviderVault
    private var vaultUnavailable = false
    @Published public private(set) var credentialWarning: String?
    @Published public private(set) var providerConfigs: [String: TranslationProviderConfig] {
        didSet { if oldValue != providerConfigs { saveProviderConfigs() } }
    }
    /// 用户创建的多个自定义服务平台列表（每个独立保存名称、Base URL、API Key、模型，可用于翻译或单独用于 AI 提问）
    @Published public var customProviders: [CustomProviderEntry] {
        didSet { saveCustomProviders() }
    }
    /// 翻译专属云端容灾槽位列表（最多 3 个，每个槽位独立指定服务商与具体模型，按序尝试、首成功即停）
    @Published public var translationSlots: [TranslationSlot] {
        didSet {
            let trimmed = Array(translationSlots.prefix(3))
            if trimmed != translationSlots {
                translationSlots = trimmed
                return
            }
            if let data = try? JSONEncoder().encode(translationSlots) {
                defaults.set(data, forKey: keyPrefix + "translationSlots")
            }
            let syncedIDs = translationSlots.map(\.providerID)
            if cloudProviderPriority != syncedIDs {
                cloudProviderPriority = syncedIDs
            }
        }
    }
    /// 当前启用的云端翻译平台优先级队列（与 translationSlots 同步，保持兼容）
    @Published public var cloudProviderPriority: [String] {
        didSet {
            let trimmed = Array(cloudProviderPriority.prefix(3))
            if trimmed != cloudProviderPriority {
                cloudProviderPriority = trimmed
                return
            }
            defaults.set(cloudProviderPriority, forKey: keyPrefix + "cloudProviderPriority")
            if activeCloudProviderID != cloudProviderPriority.first {
                activeCloudProviderID = cloudProviderPriority.first
            }
        }
    }
    /// 当前首选云端翻译平台 ID（与 cloudProviderPriority.first 同步，保持兼容）
    @Published public var activeCloudProviderID: String? {
        didSet { defaults.set(activeCloudProviderID, forKey: keyPrefix + "activeCloudProviderID") }
    }

    /// 最多 3 个已配置完整的云端平台容灾链（严格读取 translationSlots，每槽位使用独立指定的翻译模型）
    public var activeCloudFailoverChain: [(providerID: String, config: TranslationProviderConfig)] {
        var result: [(String, TranslationProviderConfig)] = []
        for slot in translationSlots.prefix(3) {
            if var cfg = providerConfigs[slot.providerID], cfg.isConfigured {
                let slotModel = slot.model.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalModel = slotModel.isEmpty ? cfg.model.trimmingCharacters(in: .whitespacesAndNewlines) : slotModel
                guard !finalModel.isEmpty else { continue }
                cfg.model = finalModel
                result.append((slot.providerID, cfg))
            }
        }
        return result
    }

    /// 兼容属性：读取首选启用云端平台的配置
    public var activeCloudConfig: TranslationProviderConfig? {
        if let first = activeCloudFailoverChain.first {
            return first.config
        }
        guard let id = activeCloudProviderID,
              let cfg = providerConfigs[id],
              cfg.isConfigured
        else { return nil }
        return cfg
    }

    public var customTranslateBaseURL: String {
        activeCloudConfig?.baseURL ?? ""
    }
    public var customTranslateAPIKey: String {
        activeCloudConfig?.apiKey ?? ""
    }
    public var customTranslateModel: String {
        activeCloudConfig?.model ?? ""
    }

    public convenience init(defaults: UserDefaults = .standard) {
        let key = "com.snappin.settings.vaultID"
        let account = defaults.string(forKey: key) ?? UUID().uuidString
        defaults.set(account, forKey: key)
        self.init(defaults: defaults, vault: KeychainProviderVault(account: account))
    }

    init(defaults: UserDefaults, vault: ProviderVault) {
        self.vault = vault
        self.defaults = defaults

        let hotKeysKey = keyPrefix + "hotKeys"
        // Older builds write the language preference on launch, even if the welcome guide is dismissed.
        let needsDefaultCapture = defaults.object(forKey: hotKeysKey) == nil
            && defaults.object(forKey: L10n.languageKey) == nil
            && !defaults.bool(forKey: Self.onboardingCompletionKey)
        let storedHotKeys = defaults.data(forKey: hotKeysKey)
        let decodedHotKeys = storedHotKeys.flatMap { try? JSONDecoder().decode(StoredHotKeys.self, from: $0) }
        if let values = decodedHotKeys?.values {
            var bindings = Dictionary(uniqueKeysWithValues: values.compactMap { key, combo in
                HotKeyAction(rawValue: key).map { ($0, combo) }
            })
            if bindings[.recentHistory] == nil {
                bindings[.recentHistory] = values["manageHistory"]
            }
            self.hotKeys = bindings
        } else {
            self.hotKeys = needsDefaultCapture ? [.capture: .defaultCapture] : [:]
        }

        self.enableWindowSnapping = defaults.object(forKey: keyPrefix + "enableWindowSnapping") as? Bool ?? true
        self.enableElementSnapping = defaults.object(forKey: keyPrefix + "enableElementSnapping") as? Bool ?? true
        self.includeCursorInCapture = defaults.object(forKey: keyPrefix + "includeCursorInCapture") as? Bool ?? false
        self.defaultColorFormat = ColorFormat(rawValue: defaults.string(forKey: keyPrefix + "defaultColorFormat") ?? "") ?? .hex
        self.playFeedbackSound = defaults.object(forKey: keyPrefix + "playFeedbackSound") as? Bool ?? true
        self.defaultSaveFormat = ImageSaveFormat(rawValue: defaults.string(forKey: keyPrefix + "defaultSaveFormat") ?? "") ?? .png
        self.jpegQuality = defaults.object(forKey: keyPrefix + "jpegQuality") as? Double ?? 0.92

        let desktopPath = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
        let downloadsPath = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
        let storedSaveDir = defaults.string(forKey: keyPrefix + "defaultSaveDirectory")
        // 手动保存默认指向「下载」目录（若沿用旧默认桌面路径则自动迁移到下载目录）
        if let storedSaveDir, !storedSaveDir.isEmpty, storedSaveDir != desktopPath {
            self.defaultSaveDirectory = storedSaveDir
        } else {
            self.defaultSaveDirectory = downloadsPath
        }
        let loadedLanguage = AppLanguage(rawValue: defaults.string(forKey: L10n.languageKey) ?? "") ?? .system
        self.appLanguage = loadedLanguage
        L10n.currentSetting = loadedLanguage
        self.maxHistoryCount = defaults.object(forKey: keyPrefix + "maxHistoryCount") as? Int ?? 50
        self.autoIndexHistoryOCR = defaults.object(forKey: keyPrefix + "autoIndexHistoryOCR") as? Bool ?? true
        self.pinDefaultShadow = defaults.object(forKey: keyPrefix + "pinDefaultShadow") as? Bool ?? true
        self.pinDoubleClickAction = PinDoubleClickAction(rawValue: defaults.string(forKey: keyPrefix + "pinDoubleClickAction") ?? "") ?? .close
        self.autoCopyOCRResult = defaults.object(forKey: keyPrefix + "autoCopyOCRResult") as? Bool ?? true
        self.showQuickAccessOverlay = defaults.object(forKey: keyPrefix + "showQuickAccessOverlay") as? Bool ?? true
        self.menuBarIcon = MenuBarIcon(rawValue: defaults.string(forKey: keyPrefix + "menuBarIcon") ?? "") ?? .watch
        self.quickAccessCorner = QuickAccessCorner(rawValue: defaults.string(forKey: keyPrefix + "quickAccessCorner") ?? "") ?? .topLeft
        self.hasConfiguredPrivacyRedaction = defaults.object(forKey: keyPrefix + "hasConfiguredPrivacyRedaction") as? Bool ?? false
        if let rawCats = defaults.stringArray(forKey: keyPrefix + "enabledSensitiveCategories") {
            self.enabledSensitiveCategories = Set(rawCats.compactMap { SensitiveCategory(rawValue: $0) })
        } else {
            self.enabledSensitiveCategories = SensitiveCategory.defaultEnabled
        }
        self.customSensitiveKeywords = defaults.string(forKey: keyPrefix + "customSensitiveKeywords") ?? ""
        self.aiVisionProviderID = defaults.string(forKey: keyPrefix + "aiVisionProviderID")
        self.aiVisionModel = defaults.string(forKey: keyPrefix + "aiVisionModel") ?? ""
        self.aiVisionReasoningEffort = AIReasoningEffort(rawValue: defaults.string(forKey: keyPrefix + "aiVisionReasoningEffort") ?? "") ?? .low

        var loadedCustomProviders: [CustomProviderEntry] = []
        if let customData = defaults.data(forKey: keyPrefix + "customProviders"),
           let decodedCustom = try? JSONDecoder().decode([CustomProviderEntry].self, from: customData) {
            loadedCustomProviders = decodedCustom
        }

        let secured = defaults.bool(forKey: keyPrefix + "securedProviders")
        var loaded: [String: TranslationProviderConfig]?
        do {
            if secured {
                guard let data = try vault.read() else { throw CocoaError(.fileReadNoSuchFile) }
                loaded = try JSONDecoder().decode([String: TranslationProviderConfig].self, from: data)
            } else if let data = defaults.data(forKey: keyPrefix + "providerConfigs") {
                loaded = try JSONDecoder().decode([String: TranslationProviderConfig].self, from: data)
            }
        } catch {
            vaultUnavailable = true
            loaded = [:]
            credentialWarning = L10n.t("Could not read provider settings. Check Keychain permissions and restart the app.", zh: "无法读取服务商配置。已保留原数据，请检查钥匙串权限后重启。")
        }
        if let decoded = loaded {
            self.providerConfigs = decoded
            // 若旧版存在单一 "custom" 配置，自动同步到 customProviders 列表以便多自定义统一管理
            if decoded["custom"] != nil && !loadedCustomProviders.contains(where: { $0.id == "custom" }) {
                loadedCustomProviders.insert(CustomProviderEntry(id: "custom", name: L10n.t("Custom Endpoint 1", zh: "自定义接口 1")), at: 0)
            }
            self.customProviders = loadedCustomProviders
            let legacyActive = defaults.string(forKey: keyPrefix + "activeCloudProviderID")
            self.activeCloudProviderID = legacyActive
            let loadedPriority: [String]
            if let savedPriority = defaults.stringArray(forKey: keyPrefix + "cloudProviderPriority") {
                loadedPriority = Array(savedPriority.filter { decoded[$0] != nil }.prefix(3))
            } else if let legacyActive, decoded[legacyActive] != nil {
                loadedPriority = [legacyActive]
            } else {
                loadedPriority = []
            }
            self.cloudProviderPriority = loadedPriority
            if let slotData = defaults.data(forKey: keyPrefix + "translationSlots"),
               let decodedSlots = try? JSONDecoder().decode([TranslationSlot].self, from: slotData) {
                self.translationSlots = Array(decodedSlots.filter { decoded[$0.providerID] != nil }.prefix(3))
            } else {
                // 自动从旧版 cloudProviderPriority 迁移为独立翻译槽位
                self.translationSlots = loadedPriority.compactMap { pid in
                    guard let cfg = decoded[pid] else { return nil }
                    return TranslationSlot(providerID: pid, model: cfg.model)
                }
            }
        } else {
            self.customProviders = loadedCustomProviders
            // 平滑迁移旧版单一配置到对应平台，不丢失用户刚填好的 API Key 与模型！
            var migrated: [String: TranslationProviderConfig] = [:]
            var activeID: String? = nil
            let legacyURL = (defaults.string(forKey: keyPrefix + "customTranslateBaseURL") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let legacyKey = (defaults.string(forKey: keyPrefix + "customTranslateAPIKey") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let legacyModel = (defaults.string(forKey: keyPrefix + "customTranslateModel") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !legacyURL.isEmpty || !legacyKey.isEmpty {
                let guessedID: String
                let lower = legacyURL.lowercased()
                if lower.contains("bigmodel.cn") { guessedID = "zhipu" }
                else if lower.contains("deepseek.com") { guessedID = "deepseek" }
                else if lower.contains("googleapis.com") { guessedID = "gemini" }
                else if lower.contains("openai.com") { guessedID = "openai" }
                else if lower.contains("anthropic.com") { guessedID = "claude" }
                else if lower.contains("dashscope") { guessedID = "qwen" }
                else if lower.contains("volces.com") { guessedID = "volcengine" }
                else if lower.contains("moonshot.cn") { guessedID = "kimi" }
                else if lower.contains("siliconflow.cn") { guessedID = "siliconflow" }
                else if lower.contains("openrouter.ai") { guessedID = "openrouter" }
                else if lower.contains("groq.com") { guessedID = "groq" }
                else if lower.contains("127.0.0.1") || lower.contains("localhost") { guessedID = "ollama" }
                else { guessedID = "custom" }

                let cfg = TranslationProviderConfig(baseURL: legacyURL, apiKey: legacyKey, model: legacyModel, isVerified: false)
                migrated[guessedID] = cfg
                if cfg.isConfigured {
                    activeID = guessedID
                }
            }
            self.providerConfigs = migrated
            self.activeCloudProviderID = activeID
            self.cloudProviderPriority = activeID.map { [$0] } ?? []
            if let aid = activeID, let cfg = migrated[aid] {
                self.translationSlots = [TranslationSlot(providerID: aid, model: cfg.model)]
            } else {
                self.translationSlots = []
            }
            if !migrated.isEmpty {
                defaults.set(activeID, forKey: keyPrefix + "activeCloudProviderID")
                defaults.set(self.cloudProviderPriority, forKey: keyPrefix + "cloudProviderPriority")
            }
        }
        if !secured && !vaultUnavailable && (!providerConfigs.isEmpty || defaults.object(forKey: keyPrefix + "customTranslateAPIKey") != nil) {
            saveProviderConfigs()
        }
        if needsDefaultCapture || decodedHotKeys?.values["manageHistory"] != nil { saveHotKeys() }
    }

    public func config(for providerID: String, defaultBaseURL: String) -> TranslationProviderConfig {
        if let existing = providerConfigs[providerID] {
            return existing
        }
        return TranslationProviderConfig(baseURL: defaultBaseURL, apiKey: "", model: "", isVerified: false)
    }

    public func updateConfig(_ config: TranslationProviderConfig, for providerID: String) {
        providerConfigs[providerID] = config
        if !config.isConfigured {
            translationSlots.removeAll { $0.providerID == providerID }
            cloudProviderPriority.removeAll { $0 == providerID }
        }
    }

    public func clearConfig(for providerID: String) {
        providerConfigs.removeValue(forKey: providerID)
        translationSlots.removeAll { $0.providerID == providerID }
        cloudProviderPriority.removeAll { $0 == providerID }
    }

    @discardableResult
    public func addTranslationSlot(providerID: String, model: String? = nil) -> Bool {
        guard translationSlots.count < 3 else { return false }
        let defaultModel = model ?? providerConfigs[providerID]?.model ?? ""
        translationSlots.append(TranslationSlot(providerID: providerID, model: defaultModel))
        return true
    }

    public func updateTranslationSlot(id: UUID, providerID: String? = nil, model: String? = nil) {
        guard let idx = translationSlots.firstIndex(where: { $0.id == id }) else { return }
        if let providerID { translationSlots[idx].providerID = providerID }
        if let model { translationSlots[idx].model = model }
    }

    public func removeTranslationSlot(id: UUID) {
        translationSlots.removeAll { $0.id == id }
    }

    public func moveTranslationSlot(id: UUID, delta: Int) {
        guard let idx = translationSlots.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + delta
        guard target >= 0 && target < translationSlots.count else { return }
        var copy = translationSlots
        copy.swapAt(idx, target)
        translationSlots = copy
    }

    @discardableResult
    public func addCustomProvider(name: String? = nil) -> CustomProviderEntry {
        let nextNum = customProviders.count + 1
        let title = (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? name!.trimmingCharacters(in: .whitespacesAndNewlines)
            : L10n.t("Custom Endpoint \(nextNum)", zh: "自定义接口 \(nextNum)")
        let entry = CustomProviderEntry(name: title)
        customProviders.append(entry)
        return entry
    }

    public func renameCustomProvider(id: String, name: String) {
        guard let idx = customProviders.firstIndex(where: { $0.id == id }) else { return }
        customProviders[idx].name = name
    }

    public func removeCustomProvider(id: String) {
        customProviders.removeAll { $0.id == id }
        clearConfig(for: id)
        if aiVisionProviderID == id {
            aiVisionProviderID = nil
        }
    }

    private func saveCustomProviders() {
        if let data = try? JSONEncoder().encode(customProviders) {
            defaults.set(data, forKey: keyPrefix + "customProviders")
        }
    }

    /// 将平台加入或移出云端容灾顺序队列（最多 3 个）
    @discardableResult
    public func toggleProviderInPriority(_ providerID: String) -> Bool {
        if let idx = cloudProviderPriority.firstIndex(of: providerID) {
            cloudProviderPriority.remove(at: idx)
            return false
        }
        guard cloudProviderPriority.count < 3 else { return false }
        cloudProviderPriority.append(providerID)
        return true
    }

    /// 调整平台在云端容灾队列中的顺序（delta: -1 提前，+1 延后）
    public func moveProviderInPriority(_ providerID: String, delta: Int) {
        guard let idx = cloudProviderPriority.firstIndex(of: providerID) else { return }
        let target = idx + delta
        guard target >= 0 && target < cloudProviderPriority.count else { return }
        var copy = cloudProviderPriority
        copy.swapAt(idx, target)
        cloudProviderPriority = copy
    }

    private func saveProviderConfigs() {
        guard !vaultUnavailable else { return }
        let secured = keyPrefix + "securedProviders"
        let prefs = keyPrefix + "providerConfigs"
        do {
            let data = try JSONEncoder().encode(providerConfigs)
            if providerConfigs.values.contains(where: { !$0.apiKey.isEmpty }) {
                try vault.write(data)
                guard try vault.read() == data else { throw CocoaError(.fileWriteUnknown) }
                defaults.set(true, forKey: secured)
                defaults.removeObject(forKey: prefs)
            } else {
                if defaults.bool(forKey: secured) { try vault.remove() }
                defaults.set(data, forKey: prefs)
                defaults.set(false, forKey: secured)
            }
            defaults.removeObject(forKey: keyPrefix + "customTranslateAPIKey")
            credentialWarning = nil
        } catch {
            credentialWarning = L10n.t("Could not save to Keychain. Changes may last only until the app closes. Previous settings are preserved.", zh: "钥匙串保存失败。请检查权限，当前修改可能仅在本次运行有效，旧配置尚未清理。")
        }
    }

    public func setHotKey(_ combo: KeyCombo?, for action: HotKeyAction) {
        if let combo {
            // 自动解除与其他动作冲突的同一键位
            for (otherAction, otherCombo) in hotKeys where otherAction != action && otherCombo == combo {
                hotKeys.removeValue(forKey: otherAction)
            }
            hotKeys[action] = combo
        } else {
            hotKeys.removeValue(forKey: action)
        }
    }

    private func saveHotKeys() {
        if let data = try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: hotKeys.map { ($0.key.rawValue, $0.value) })) {
            defaults.set(data, forKey: keyPrefix + "hotKeys")
        }
    }
}


private struct StoredHotKeys: Decodable {
    let values: [String: KeyCombo]

    init(from decoder: Decoder) throws {
        if let keyed = try? decoder.singleValueContainer().decode([String: KeyCombo].self) {
            values = keyed
            return
        }

        // Codable dictionaries with enum keys used alternating keys and values.
        var legacy = try decoder.unkeyedContainer()
        var bindings: [String: KeyCombo] = [:]
        while !legacy.isAtEnd {
            let action = try legacy.decode(String.self)
            bindings[action] = try legacy.decodeIfPresent(KeyCombo.self)
        }
        values = bindings
    }
}
