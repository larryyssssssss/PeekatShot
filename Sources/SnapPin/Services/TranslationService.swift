import Foundation
import NaturalLanguage
import SnapPinCore

/// 截屏翻译服务：
/// - 优先级 1：自定义 OpenAI 兼容接口（智谱 glm-4-flash / DeepSeek / 本机 Ollama）
/// - 优先级 2：macOS 15+ Apple 原生 Translation.framework 本地离线神经引擎（由界面层直接调用，约 50~150ms、永不限流）
/// - Google 免 Key 仅在用户主动选择时调用。
enum TranslationService {
    enum TargetLanguage: String, CaseIterable, Identifiable, Sendable {
        case auto
        case zhHans = "zh-Hans"
        case en     = "en"
        case ja     = "ja"
        case ko     = "ko"
        case fr     = "fr"
        case de     = "de"

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .auto:   return "自动（英↔中）"
            case .zhHans: return "简体中文"
            case .en:     return "English"
            case .ja:     return "日本語"
            case .ko:     return "한국어"
            case .fr:     return "Français"
            case .de:     return "Deutsch"
            }
        }

        var googleCode: String {
            self == .zhHans ? "zh-CN" : rawValue
        }

        var localeLanguage: Locale.Language {
            switch self {
            case .auto, .zhHans: return Locale.Language(identifier: "zh-Hans")
            case .en:            return Locale.Language(identifier: "en")
            case .ja:            return Locale.Language(identifier: "ja")
            case .ko:            return Locale.Language(identifier: "ko")
            case .fr:            return Locale.Language(identifier: "fr")
            case .de:            return Locale.Language(identifier: "de")
            }
        }
    }

    struct TranslationResult: Sendable {
        let sourceText: String
        let translatedText: String
        let detectedSourceLanguage: String
        let resolvedTargetLanguage: TargetLanguage
        let engineName: String
        let durationMs: Int
    }

    enum TranslationError: LocalizedError {
        case emptyText
        case networkFailed(String)

        var errorDescription: String? {
            switch self {
            case .emptyText:            return "未识别到可翻译的文字"
            case .networkFailed(let m): return "翻译请求失败：\(m)"
            }
        }
    }

    struct ProviderPreset: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let baseURL: String
        let apiKeyURL: String?
        let note: String
        /// 部分平台 /models 接口会隐藏官方免费轻量模型，拉取成功后自动补齐合并并标为「免费高速」
        let supplementalFreeModels: [String]

        static let all: [ProviderPreset] = [
            ProviderPreset(id: "zhipu",       name: "智谱清言 (BigModel)",      baseURL: "https://open.bigmodel.cn/api/paas/v4",                   apiKeyURL: "https://open.bigmodel.cn/usercenter/apikeys",                           note: "国内直连，含免费轻量模型",           supplementalFreeModels: ["glm-4-flash", "glm-4.5-flash"]),
            ProviderPreset(id: "deepseek",    name: "DeepSeek (深度求索)",       baseURL: "https://api.deepseek.com/v1",                            apiKeyURL: "https://platform.deepseek.com/api_keys",                                note: "国内直连，性价比极高",              supplementalFreeModels: []),
            ProviderPreset(id: "gemini",      name: "Google Gemini",            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", apiKeyURL: "https://aistudio.google.com/apikey",                                    note: "含免费额度，多语言能力强",           supplementalFreeModels: []),
            ProviderPreset(id: "openai",      name: "OpenAI",                   baseURL: "https://api.openai.com/v1",                              apiKeyURL: "https://platform.openai.com/api-keys",                                  note: "官方标准接口",                     supplementalFreeModels: []),
            ProviderPreset(id: "claude",      name: "Anthropic Claude",         baseURL: "https://api.anthropic.com/v1",                           apiKeyURL: "https://console.anthropic.com/settings/keys",                           note: "已内置原生 Claude 接口适配",        supplementalFreeModels: []),
            ProviderPreset(id: "qwen",        name: "通义千问 (阿里云百炼)",      baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",      apiKeyURL: "https://bailian.console.aliyun.com/?apiKey=1",                          note: "国内直连，中英互译精准",             supplementalFreeModels: []),
            ProviderPreset(id: "volcengine",  name: "火山引擎 (豆包 Ark)",       baseURL: "https://ark.cn-beijing.volces.com/api/v3",               apiKeyURL: "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey",       note: "国内直连，需在控制台开通模型",        supplementalFreeModels: []),
            ProviderPreset(id: "kimi",        name: "Kimi (月之暗面)",           baseURL: "https://api.moonshot.cn/v1",                             apiKeyURL: "https://platform.moonshot.cn/console/api-keys",                         note: "国内直连，长文本流畅",               supplementalFreeModels: []),
            ProviderPreset(id: "siliconflow", name: "硅基流动 (SiliconFlow)",    baseURL: "https://api.siliconflow.cn/v1",                          apiKeyURL: "https://cloud.siliconflow.cn/account/ak",                               note: "国内直连，聚合多款免费小模型",        supplementalFreeModels: ["Qwen/Qwen2.5-7B-Instruct", "THUDM/glm-4-9b-chat"]),
            ProviderPreset(id: "openrouter",  name: "OpenRouter (多模型聚合)",    baseURL: "https://openrouter.ai/api/v1",                           apiKeyURL: "https://openrouter.ai/keys",                                            note: "聚合全球模型，含 :free 免费模型",     supplementalFreeModels: []),
            ProviderPreset(id: "groq",        name: "Groq (极速推理)",           baseURL: "https://api.groq.com/openai/v1",                         apiKeyURL: "https://console.groq.com/keys",                                         note: "LPU 硬件超低延迟",                  supplementalFreeModels: []),
            ProviderPreset(id: "ollama",      name: "本机 Ollama (免 Key)",      baseURL: "http://127.0.0.1:11434/v1",                              apiKeyURL: "https://ollama.com/download",                                           note: "100% 本地运行，无需 API Key",       supplementalFreeModels: []),
            ProviderPreset(id: "custom",      name: "自定义接口 (手动填写)",      baseURL: "",                                                       apiKeyURL: nil,                                                                     note: "任意 OpenAI 兼容中转或自建服务",      supplementalFreeModels: [])
        ]

        static func match(baseURL: String) -> ProviderPreset {
            let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return all.last! }
            let clean = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
            return all.first(where: { !$0.baseURL.isEmpty && clean.caseInsensitiveCompare($0.baseURL) == .orderedSame }) ?? all.last!
        }
    }

    struct ModelCandidate: Identifiable, Equatable, Sendable {
        enum Tier: Int, Comparable, Sendable {
            case freeRecommended = 0 // 官方免费高速模型
            case recommended     = 1 // 极速/轻量翻译优选
            case suitable        = 2 // 通用高质量精翻
            case slow            = 3 // 深度推理思考型，实时翻译偏慢

            static func < (lhs: Tier, rhs: Tier) -> Bool { lhs.rawValue < rhs.rawValue }

            var badge: String {
                switch self {
                case .freeRecommended: return "★ 免费高速"
                case .recommended:     return "★ 极速"
                case .suitable:        return "通用"
                case .slow:            return "较慢"
                }
            }
        }

        let id: String
        let tier: Tier
        let reason: String

        var displayLabel: String {
            "\(id)  —  \(tier.badge)"
        }
    }

    /// 根据用户填写的 Base URL 与 API Key 调用 OpenAI 兼容 `/models` 接口拉取可用模型，
    /// 自动剔除非对话模型，并按翻译场景（响应速度、轻量低成本、多语言能力）智能分级推荐
    static func fetchAvailableModels(baseURL: String, apiKey: String) async throws -> [ModelCandidate] {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else {
            throw TranslationError.networkFailed("请先填写接口地址 (Base URL)")
        }
        var cleanBase = trimmedBase.hasSuffix("/") ? String(trimmedBase.dropLast()) : trimmedBase
        if cleanBase.hasSuffix("/chat/completions") {
            cleanBase = String(cleanBase.dropLast("/chat/completions".count))
        }
        // 自动兼容用户填成 generativelanguage.googleapis.com/v1beta（漏写 /openai）的情况
        let lowerBase = cleanBase.lowercased()
        if lowerBase.contains("generativelanguage.googleapis.com") && !lowerBase.contains("/openai") {
            cleanBase += "/openai"
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = cleanBase.hasSuffix("/models") ? cleanBase : "\(cleanBase)/models"
        guard let url = URL(string: endpoint) else {
            throw TranslationError.networkFailed("Base URL 格式无效")
        }

        var req = URLRequest(url: url, timeoutInterval: 10.0)
        req.httpMethod = "GET"
        if cleanBase.lowercased().contains("api.anthropic.com") {
            if !trimmedKey.isEmpty {
                req.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            }
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else if !trimmedKey.isEmpty {
            req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, resp) = try await PrivateRequestSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw TranslationError.networkFailed("无有效网络响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw TranslationError.networkFailed(extractAPIErrorMessage(from: data, statusCode: http.statusCode, baseURL: cleanBase))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]]
        else {
            throw TranslationError.networkFailed("接口未返回标准 OpenAI models 列表格式")
        }

        var ids = list.compactMap { item -> String? in
            guard let raw = item["id"] as? String else { return nil }
            if lowerBase.contains("generativelanguage.googleapis.com") && raw.hasPrefix("models/") {
                return String(raw.dropFirst("models/".count))
            }
            return raw
        }
        let matchedPreset = ProviderPreset.match(baseURL: cleanBase)
        let knownFree = Set(matchedPreset.supplementalFreeModels.map { $0.lowercased() })
        for freeID in matchedPreset.supplementalFreeModels where !ids.contains(where: { $0.caseInsensitiveCompare(freeID) == .orderedSame }) {
            ids.append(freeID)
        }
        return rankTranslationModels(ids, knownFreeIDs: knownFree)
    }

    static func rankTranslationModels(_ rawIDs: [String], knownFreeIDs: Set<String> = []) -> [ModelCandidate] {
        let excludedKeywords = [
            "embed", "embedding", "rerank", "whisper", "tts", "audio", "speech",
            "dall-e", "cogview", "cogvideo", "video", "image", "flux", "sdxl",
            "moderation", "realtime", "transcribe", "vision-only", "ocr", "bge-",
            "charglm", "emohaa", "codegeex", "codex", "-legal",
            // 过滤音乐/图像/实时语音/机器人/科研/停用专用模型，避免干扰翻译选型
            "lyria", "nano-banana", "genie", "-live", "robotics", "computer-use",
            "deep-research", "decision", "customtools", "antigravity-preview",
            "omni", "veo", "imagen", "learnlm", "bison", "gecko", "palm"
        ]
        let fastKeywords = ["flash", "mini", "lite", "nano", "turbo", "air", "haiku", "small", "7b", "8b", "9b", "4b", "3b", "fast"]
        let slowReasoningKeywords = ["-r1", "reasoner", "thinking", "qwq", "o1-", "o3-", "o1", "o3", "glm-z1", "glm-zero"]

        // 若接口已返回新版 Gemini 3.x/4.x，自动过滤掉官方对新用户已停用的旧版 Gemini 1.x/2.x（防止选中后报 404）
        let hasNewerGemini = rawIDs.contains {
            let l = $0.lowercased()
            return l.hasPrefix("gemini-3") || l.hasPrefix("gemini-4")
        }
        let retiredGeminiPrefixes = ["gemini-1.0", "gemini-1.5", "gemini-2.0", "gemini-2.5", "gemini-pro-vision"]

        var seen = Set<String>()
        var candidates: [ModelCandidate] = []

        for id in rawIDs {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)

            let lower = trimmed.lowercased()
            if lower == "aqa" || excludedKeywords.contains(where: { lower.contains($0) }) {
                continue
            }
            if hasNewerGemini && retiredGeminiPrefixes.contains(where: { lower.hasPrefix($0) }) {
                continue
            }

            if knownFreeIDs.contains(lower) || lower.contains(":free") {
                candidates.append(ModelCandidate(id: trimmed, tier: .freeRecommended, reason: "官方免费高速模型，适合日常实时翻译"))
            } else if slowReasoningKeywords.contains(where: { lower.contains($0) }) {
                candidates.append(ModelCandidate(id: trimmed, tier: .slow, reason: "思考推理型模型，首字延迟较长"))
            } else if fastKeywords.contains(where: { lower.contains($0) }) {
                candidates.append(ModelCandidate(id: trimmed, tier: .recommended, reason: "轻量高速，适合实时截屏翻译"))
            } else {
                candidates.append(ModelCandidate(id: trimmed, tier: .suitable, reason: "通用对话模型，适合高质量精翻"))
            }
        }

        // 同等级内优先排「flash-lite / 非 preview 稳定版」，避免默认选中容易限流或停用的 preview
        func stabilityScore(_ id: String) -> Int {
            let l = id.lowercased()
            var s = 0
            if l.contains("flash-lite") { s -= 30 }
            else if l.contains("flash") { s -= 15 }
            if l.contains("preview") || l.contains("exp") { s += 20 }
            if l.contains("latest") { s += 5 }
            return s
        }

        candidates.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            let sl = stabilityScore(lhs.id)
            let sr = stabilityScore(rhs.id)
            if sl != sr { return sl < sr }
            return lhs.id.localizedCaseInsensitiveCompare(rhs.id) == .orderedAscending
        }
        return candidates
    }

    static func detectDominantLanguage(of text: String) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage
    }

    static func detectedLanguageLabel(for lang: NLLanguage?) -> String {
        switch lang {
        case .simplifiedChinese:  return "简体中文"
        case .traditionalChinese: return "繁体中文"
        case .english:            return "英文"
        case .japanese:           return "日文"
        case .korean:             return "韩文"
        case .french:             return "法文"
        case .german:             return "德文"
        default:                  return "自动检测"
        }
    }

    static func sourceLocaleLanguage(for lang: NLLanguage?) -> Locale.Language {
        switch lang {
        case .simplifiedChinese:  return Locale.Language(identifier: "zh-Hans")
        case .traditionalChinese: return Locale.Language(identifier: "zh-Hant")
        case .japanese:           return Locale.Language(identifier: "ja")
        case .korean:             return Locale.Language(identifier: "ko")
        case .french:             return Locale.Language(identifier: "fr")
        case .german:             return Locale.Language(identifier: "de")
        default:                  return Locale.Language(identifier: "en")
        }
    }

    static func resolveTargetLanguage(for text: String, requested: TargetLanguage) -> TargetLanguage {
        guard requested == .auto else { return requested }
        let dominant = detectDominantLanguage(of: text)
        if dominant == .simplifiedChinese || dominant == .traditionalChinese {
            return .en
        }
        return .zhHans
    }

    static func hasCustomLLMConfigured() async -> Bool {
        await MainActor.run {
            !AppSettings.shared.activeCloudFailoverChain.isEmpty
        }
    }

    /// 按优先级顺序依次尝试最多 3 个云端模型：第 1 个成功立即返回不再请求后续，全部失败则抛出聚合错误由本地兜底
    static func translateWithCloudFailover(
        text: String,
        target: TargetLanguage = .auto
    ) async throws -> TranslationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslationError.emptyText }

        let chain = await MainActor.run { AppSettings.shared.activeCloudFailoverChain }
        guard !chain.isEmpty else {
            throw TranslationError.networkFailed("未配置可用的云端翻译模型")
        }

        let resolvedTarget = resolveTargetLanguage(for: trimmed, requested: target)
        let dominant = detectDominantLanguage(of: trimmed)
        let detectedLabel = detectedLanguageLabel(for: dominant)

        var lastErrorMsg = "请求失败"
        let maxAttempts = min(chain.count, 3)

        for index in 0..<maxAttempts {
            try Task.checkCancellation()
            let entry = chain[index]
            let cfg = entry.config
            let model = cfg.model.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = cfg.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = CFAbsoluteTimeGetCurrent()

            do {
                let translated = try await translateViaOpenAICompatible(
                    text: trimmed,
                    targetName: resolvedTarget.displayName,
                    baseURL: base,
                    apiKey: key,
                    model: model,
                    timeout: 10.0
                )
                let ms = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
                let tag = maxAttempts > 1 && index > 0 ? "\(model)（顺位 #\(index + 1)）" : model
                return TranslationResult(
                    sourceText: trimmed,
                    translatedText: translated,
                    detectedSourceLanguage: detectedLabel,
                    resolvedTargetLanguage: resolvedTarget,
                    engineName: tag,
                    durationMs: ms
                )
            } catch {
                try Task.checkCancellation()
                lastErrorMsg = error.localizedDescription
                // 失败则自动继续尝试队列中的下一个云端模型（最多 3 个）
            }
        }

        if maxAttempts > 1 {
            throw TranslationError.networkFailed("已按序尝试 \(maxAttempts) 个云端模型均失败（最后：\(lastErrorMsg)）")
        }
        throw TranslationError.networkFailed(lastErrorMsg)
    }

    /// 选中单个词/短语时的轻量极速查词接口（不消耗大模型额度、不弹余额报错，毫秒级返回释义）
    static func quickLookup(text: String, target: TargetLanguage = .auto) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 120 else { return nil }
        return try? await googleTranslation(text: trimmed, target: target).translatedText
    }

    static func translate(
        text: String,
        target: TargetLanguage = .auto,
        overrideConfig: TranslationProviderConfig? = nil
    ) async throws -> TranslationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TranslationError.emptyText
        }

        let start = CFAbsoluteTimeGetCurrent()
        let resolvedTarget = resolveTargetLanguage(for: trimmed, requested: target)
        let dominant = detectDominantLanguage(of: trimmed)
        let detectedLabel = detectedLanguageLabel(for: dominant)

        // 1. 显式传入的平台测试配置，或当前已启用的云端平台配置
        let activeCfg: TranslationProviderConfig?
        if let overrideConfig {
            activeCfg = overrideConfig
        } else {
            activeCfg = await MainActor.run { AppSettings.shared.activeCloudConfig }
        }

        if let cfg = activeCfg, !cfg.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let model = cfg.model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty else {
                throw TranslationError.networkFailed("请先拉取并选择或填写一个模型 ID")
            }
            let translated = try await translateViaOpenAICompatible(
                text: trimmed,
                targetName: resolvedTarget.displayName,
                baseURL: cfg.baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                apiKey: cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                model: model
            )
            let ms = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
            return TranslationResult(
                sourceText: trimmed,
                translatedText: translated,
                detectedSourceLanguage: detectedLabel,
                resolvedTargetLanguage: resolvedTarget,
                engineName: model,
                durationMs: ms
            )
        }

        throw TranslationError.networkFailed("未配置翻译服务地址")
    }

    static func googleTranslation(text: String, target: TargetLanguage) async throws -> TranslationResult {
        try Task.checkCancellation()
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw TranslationError.emptyText }
        let start = CFAbsoluteTimeGetCurrent()
        let resolved = resolveTargetLanguage(for: input, requested: target)
        let translated: String
        do {
            translated = try await translateViaGoogleDict(text: input, targetCode: resolved.googleCode)
        } catch {
            try Task.checkCancellation()
            translated = try await translateViaGoogleGTX(text: input, targetCode: resolved.googleCode)
        }
        return TranslationResult(sourceText: input, translatedText: translated,
            detectedSourceLanguage: detectedLanguageLabel(for: detectDominantLanguage(of: input)),
            resolvedTargetLanguage: resolved, engineName: "Google",
            durationMs: Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded()))
    }

    // MARK: - Network Engines

    private static func translateViaGoogleDict(text: String, targetCode: String) async throws -> String {
        var comps = URLComponents(string: "https://clients5.google.com/translate_a/t")!
        comps.queryItems = [
            URLQueryItem(name: "client", value: "dict-chrome-ex"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: targetCode),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = comps.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 5.0)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await PrivateRequestSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [Any]
        else {
            throw TranslationError.networkFailed("在线翻译服务不可达")
        }

        // 返回形态为 [["译文", "源语种"]] 或 ["译文"]
        if let firstArr = json.first as? [Any], let translated = firstArr.first as? String, !translated.isEmpty {
            return translated
        }
        if let translated = json.first as? String, !translated.isEmpty {
            return translated
        }
        throw TranslationError.networkFailed("在线翻译解析失败")
    }

    private static func translateViaGoogleGTX(text: String, targetCode: String) async throws -> String {
        var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        comps.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: targetCode),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = comps.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 4.5)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await PrivateRequestSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = root.first as? [Any]
        else {
            throw TranslationError.networkFailed("备用接口不可达")
        }
        let joined = segments.compactMap { ($0 as? [Any])?.first as? String }.joined()
        guard !joined.isEmpty else { throw TranslationError.networkFailed("译文为空") }
        return joined
    }

    private static func translateViaOpenAICompatible(
        text: String,
        targetName: String,
        baseURL: String,
        apiKey: String,
        model: String,
        timeout: TimeInterval = 12.0
    ) async throws -> String {
        var normalizedBase = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        let lowerBase = normalizedBase.lowercased()
        if lowerBase.contains("generativelanguage.googleapis.com") && !lowerBase.contains("/openai") {
            normalizedBase += "/openai"
        }

        // 原生适配 Anthropic Claude /v1/messages
        if normalizedBase.lowercased().contains("api.anthropic.com") {
            return try await translateViaAnthropic(
                text: text,
                targetName: targetName,
                baseURL: normalizedBase,
                apiKey: apiKey,
                model: model
            )
        }

        let endpoint = normalizedBase.hasSuffix("/chat/completions")
            ? normalizedBase
            : "\(normalizedBase)/chat/completions"
        guard let url = URL(string: endpoint) else {
            throw TranslationError.networkFailed("自定义接口地址无效")
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = [
            "model": model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": "你是精准自然的翻译引擎。请将用户文本翻译为\(targetName)。注意：保持自然的句子与段落结构，不要因为排版折行而把完整句子拆成多行，只在真正分段或列表处换行；保留专业术语，只输出译文，不要任何解释。"],
                ["role": "user", "content": text]
            ]
        ]
        let lowerModel = model.lowercased()
        if normalizedBase.lowercased().contains("open.bigmodel.cn"),
           (lowerModel.hasPrefix("glm-4.5") || lowerModel.hasPrefix("glm-4.6") || lowerModel.hasPrefix("glm-4.7") || lowerModel.hasPrefix("glm-5")) {
            body["thinking"] = ["type": "disabled"]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await PrivateRequestSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw TranslationError.networkFailed("无有效网络响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw TranslationError.networkFailed(extractAPIErrorMessage(from: data, statusCode: http.statusCode, baseURL: normalizedBase))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String,
              !content.isEmpty
        else {
            throw TranslationError.networkFailed("大模型返回内容为空或格式异常")
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractAPIErrorMessage(from data: Data, statusCode: Int, baseURL: String) -> String {
        var detail = ""
        var code = ""
        if let parsed = try? JSONSerialization.jsonObject(with: data) {
            let rootObj: [String: Any]?
            if let dict = parsed as? [String: Any] {
                rootObj = dict
            } else if let arr = parsed as? [[String: Any]] {
                // Google Gemini OpenAI 兼容层报错常包裹在 JSON 数组中：[{"error": {...}}]
                rootObj = arr.first
            } else {
                rootObj = nil
            }
            if let json = rootObj {
                if let errObj = json["error"] as? [String: Any] {
                    detail = (errObj["message"] as? String) ?? ""
                    if let c = errObj["code"] as? String { code = c }
                    else if let c = errObj["code"] as? Int { code = String(c) }
                } else if let msg = json["message"] as? String {
                    detail = msg
                }
            }
        }
        if detail.isEmpty, let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            detail = String(raw.prefix(160))
        }
        var msg = detail.isEmpty ? "HTTP \(statusCode)" : "HTTP \(statusCode)：\(detail)"
        if baseURL.lowercased().contains("open.bigmodel.cn"),
           (code == "1113" || detail.contains("余额") || detail.contains("资源包")) {
            msg += "（智谱免费模型为 glm-4-flash 或 glm-4.5-flash，可直接填入下方模型 ID）"
        }
        return msg
    }

    private static func translateViaAnthropic(
        text: String,
        targetName: String,
        baseURL: String,
        apiKey: String,
        model: String
    ) async throws -> String {
        let endpoint = baseURL.hasSuffix("/messages") ? baseURL : "\(baseURL)/messages"
        guard let url = URL(string: endpoint) else {
            throw TranslationError.networkFailed("Claude 接口地址无效")
        }
        var req = URLRequest(url: url, timeoutInterval: 15.0)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "system": "你是精准自然的翻译引擎。请将用户文本翻译为\(targetName)。注意：保持自然的句子与段落结构，不要因为排版折行而把完整句子拆成多行，只在真正分段或列表处换行；保留专业术语，只输出译文，不要任何解释。",
            "messages": [
                ["role": "user", "content": text]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await PrivateRequestSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw TranslationError.networkFailed("Claude 无有效网络响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw TranslationError.networkFailed(extractAPIErrorMessage(from: data, statusCode: http.statusCode, baseURL: baseURL))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contents = json["content"] as? [[String: Any]],
              let textOut = contents.first?["text"] as? String,
              !textOut.isEmpty
        else {
            throw TranslationError.networkFailed("Claude 返回内容为空或格式异常")
        }
        return textOut.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
