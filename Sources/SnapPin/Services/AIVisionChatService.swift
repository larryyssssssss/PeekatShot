import Foundation
import SnapPinCore

/// 多模态 AI 识图对话服务：
/// - 复用偏好设置中各平台已配置的 API Key 与 Base URL，但使用「AI 提问」独立选定的多模态模型
/// - 原生支持 OpenAI 兼容多模态（Gemini / OpenAI / 智谱 / 硅基流动 / OpenRouter / Ollama / 自定义中转）与 Anthropic Claude
enum AIVisionChatService {
    struct ReplyResult: Sendable {
        let content: String
        let modelName: String
        let durationMs: Int
    }

    enum ChatError: LocalizedError {
        case notConfigured
        case requestFailed(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured:
                return "尚未配置可用的 AI 服务平台与识图模型，请先在「偏好设置 → AI 提问」选择平台和模型。"
            case .requestFailed(let msg):
                return msg
            }
        }
    }

    /// 当用户不输入任何文字直接回车时的默认智能提问指令
    static let defaultBlankPrompt = "请结合这张截图中的核心内容，用简洁清晰的中文提炼重点并给出实用解答或建议。"

    static func sendConversation(
        messages: [AIChatMessage],
        imageBase64Loader: @MainActor (String) -> String?
    ) async throws -> ReplyResult {
        guard let resolved = await MainActor.run(body: { AppSettings.shared.resolvedAIVisionConfig }) else {
            throw ChatError.notConfigured
        }
        let effort = await MainActor.run { AppSettings.shared.aiVisionReasoningEffort }

        // 只附带最近 3 张图片，兼顾多轮上下文与请求速度
        let imageMsgIDs = Set(messages.filter { $0.imageFileName != nil }.suffix(3).map(\.id))
        var loadedImages: [UUID: String] = [:]
        for msg in messages where imageMsgIDs.contains(msg.id) {
            if let fn = msg.imageFileName, let b64 = await imageBase64Loader(fn) {
                loadedImages[msg.id] = b64
            }
        }

        var normalizedBase = resolved.baseURL.hasSuffix("/") ? String(resolved.baseURL.dropLast()) : resolved.baseURL
        let lowerBase = normalizedBase.lowercased()
        if lowerBase.contains("generativelanguage.googleapis.com") && !lowerBase.contains("/openai") {
            normalizedBase += "/openai"
        }

        let start = CFAbsoluteTimeGetCurrent()
        let replyText: String
        if lowerBase.contains("api.anthropic.com") {
            replyText = try await sendViaAnthropic(
                messages: messages,
                loadedImages: loadedImages,
                baseURL: normalizedBase,
                apiKey: resolved.apiKey,
                model: resolved.model,
                reasoningEffort: effort
            )
        } else {
            replyText = try await sendViaOpenAICompatible(
                messages: messages,
                loadedImages: loadedImages,
                baseURL: normalizedBase,
                apiKey: resolved.apiKey,
                model: resolved.model,
                reasoningEffort: effort
            )
        }

        let ms = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
        return ReplyResult(content: replyText, modelName: resolved.model, durationMs: ms)
    }

    // MARK: - OpenAI Compatible Multimodal

    private static func sendViaOpenAICompatible(
        messages: [AIChatMessage],
        loadedImages: [UUID: String],
        baseURL: String,
        apiKey: String,
        model: String,
        reasoningEffort: AIReasoningEffort
    ) async throws -> String {
        let endpoint = baseURL.hasSuffix("/chat/completions") ? baseURL : "\(baseURL)/chat/completions"
        guard let url = URL(string: endpoint) else {
            throw ChatError.requestFailed("接口地址无效：\(endpoint)")
        }

        var apiMessages: [[String: Any]] = [
            [
                "role": "system",
                "content": "你是高效、精准的桌面截屏 AI 助手。请用简体中文清晰回答用户针对截图提出的问题；重点分点呈现，不废话，保留代码/命令/专业术语原文。"
            ]
        ]

        for msg in messages {
            let promptText = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if msg.role == .user, let b64 = loadedImages[msg.id] {
                let effectiveText = promptText.isEmpty ? defaultBlankPrompt : promptText
                let parts: [[String: Any]] = [
                    ["type": "text", "text": effectiveText],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
                ]
                apiMessages.append(["role": "user", "content": parts])
            } else {
                let effectiveText = promptText.isEmpty ? defaultBlankPrompt : promptText
                apiMessages.append(["role": msg.role.rawValue, "content": effectiveText])
            }
        }

        var req = URLRequest(url: url, timeoutInterval: 45.0)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        var body: [String: Any] = [
            "model": model,
            "temperature": 0.3,
            "messages": apiMessages
        ]
        let lowerBase = baseURL.lowercased()
        let lowerModel = model.lowercased()
        // 按平台与模型协议精准映射思考强度
        if lowerBase.contains("open.bigmodel.cn") {
            if lowerModel.hasPrefix("glm-4.5") || lowerModel.hasPrefix("glm-4.6") || lowerModel.hasPrefix("glm-4.7") || lowerModel.hasPrefix("glm-5") {
                body["thinking"] = ["type": reasoningEffort == .off ? "disabled" : "enabled"]
            }
        } else if lowerBase.contains("generativelanguage.googleapis.com") || lowerBase.contains("api.openai.com") {
            let effortVal: String = (reasoningEffort == .off) ? "none" : reasoningEffort.rawValue
            body["reasoning_effort"] = effortVal
        } else if reasoningEffort != .off && (lowerModel.contains("o1") || lowerModel.contains("o3") || lowerModel.contains("gpt-5") || lowerModel.contains("gemini-3") || lowerModel.contains("thinking") || lowerModel.contains("reasoner")) {
            body["reasoning_effort"] = reasoningEffort.rawValue
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await PrivateRequestSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ChatError.requestFailed("无有效网络响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw ChatError.requestFailed(extractError(from: data, statusCode: http.statusCode))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw ChatError.requestFailed("模型返回内容为空，请确认当前所选模型支持图片输入（多模态）。")
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Anthropic Claude Native Multimodal

    private static func sendViaAnthropic(
        messages: [AIChatMessage],
        loadedImages: [UUID: String],
        baseURL: String,
        apiKey: String,
        model: String,
        reasoningEffort: AIReasoningEffort
    ) async throws -> String {
        let endpoint = baseURL.hasSuffix("/messages") ? baseURL : "\(baseURL)/messages"
        guard let url = URL(string: endpoint) else {
            throw ChatError.requestFailed("Claude 接口地址无效")
        }

        var apiMessages: [[String: Any]] = []
        for msg in messages {
            let promptText = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveText = promptText.isEmpty ? defaultBlankPrompt : promptText
            if msg.role == .user, let b64 = loadedImages[msg.id] {
                let blocks: [[String: Any]] = [
                    [
                        "type": "image",
                        "source": [
                            "type": "base64",
                            "media_type": "image/jpeg",
                            "data": b64
                        ]
                    ],
                    ["type": "text", "text": effectiveText]
                ]
                apiMessages.append(["role": "user", "content": blocks])
            } else {
                apiMessages.append(["role": msg.role.rawValue, "content": effectiveText])
            }
        }

        var req = URLRequest(url: url, timeoutInterval: 45.0)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 2048,
            "system": "你是高效、精准的桌面截屏 AI 助手。请用简体中文清晰回答用户针对截图提出的问题；重点分点呈现，不废话。",
            "messages": apiMessages
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await PrivateRequestSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ChatError.requestFailed("Claude 无有效网络响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw ChatError.requestFailed(extractError(from: data, statusCode: http.statusCode))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contents = json["content"] as? [[String: Any]],
              let textOut = contents.first?["text"] as? String,
              !textOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw ChatError.requestFailed("Claude 返回内容为空")
        }
        return textOut.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractError(from data: Data, statusCode: Int) -> String {
        var detail = ""
        if let parsed = try? JSONSerialization.jsonObject(with: data) {
            let root: [String: Any]? = (parsed as? [String: Any]) ?? (parsed as? [[String: Any]])?.first
            if let errObj = root?["error"] as? [String: Any], let m = errObj["message"] as? String {
                detail = m
            } else if let m = root?["message"] as? String {
                detail = m
            }
        }
        if detail.isEmpty, let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) {
            detail = String(raw.prefix(180))
        }
        return detail.isEmpty ? "HTTP \(statusCode) 请求失败" : "HTTP \(statusCode)：\(detail)"
    }
}
