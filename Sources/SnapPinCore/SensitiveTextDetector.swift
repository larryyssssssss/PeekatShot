import Foundation
import CoreGraphics
import NaturalLanguage

/// 敏感信息类别（可按项自由开关，用于一键隐私自动打码）
public enum SensitiveCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case phone      = "手机号/座机"
    case personName = "姓名/称呼"
    case address    = "地址"
    case email      = "邮箱"
    case apiKey     = "AI API Key / Token"
    case baseURL    = "AI 接口 Base URL"
    case websiteURL = "网站 / 网址"
    case password   = "密码 / 密钥字段"
    case idOrCard   = "身份证/银行卡/车牌"
    case ipv4       = "IP 地址"
    case custom     = "自定义敏感词"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .phone: return L10n.t("Phone Numbers", zh: rawValue)
        case .personName: return L10n.t("Names", zh: rawValue)
        case .address: return L10n.t("Addresses", zh: rawValue)
        case .email: return L10n.t("Email Addresses", zh: rawValue)
        case .apiKey: return L10n.t("AI API Keys and Tokens", zh: rawValue)
        case .baseURL: return L10n.t("AI Endpoint URLs", zh: rawValue)
        case .websiteURL: return L10n.t("Website URLs", zh: rawValue)
        case .password: return L10n.t("Passwords and Secrets", zh: rawValue)
        case .idOrCard: return L10n.t("IDs, Bank Cards, and License Plates", zh: rawValue)
        case .ipv4: return L10n.t("IP Addresses", zh: rawValue)
        case .custom: return L10n.t("Custom Terms", zh: rawValue)
        }
    }

    /// 首次配置时的推荐默认勾选集（高危隐私全开，普通网址可选）
    public static let defaultEnabled: Set<SensitiveCategory> = [
        .phone, .personName, .address, .email, .apiKey, .baseURL, .password, .idOrCard, .ipv4, .custom
    ]
}

/// 敏感信息检测引擎（正则 + Apple NaturalLanguage 离线实体识别 + 用户自定义词库）
public enum SensitiveTextDetector {
    /// 正则规则：(类别, pattern, 捕获组索引 0=全匹配 / 1=仅打码值部分保留标签)
    private static let patterns: [(SensitiveCategory, String, Int)] = [
        // 1. AI API Key / Token（OpenAI / GitHub / AWS / Slack / Google AIza & AQ.）
        (.apiKey, #"(?i)\b(?:sk-[a-z0-9_-]{16,}|gh[pousr]_[a-z0-9]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[a-z0-9-]{10,}|AIza[0-9A-Za-z\-_]{25,}|AQ\.[0-9A-Za-z\-_.]{20,})\b"#, 0),
        (.apiKey, #"(?i)(?:api[_-]?key|access[_-]?token|bearer|secret[_-]?key)\s*[:=\s]\s*['\"]?([A-Za-z0-9._\-]{10,})['\"]?"#, 1),

        // 2. AI 接口 Base URL（常见大模型 API 端点与本机 Ollama 地址）
        (.baseURL, #"(?i)https?://[^\s'\"<>]+(?:/v\d+(?:beta\d*)?(?:/openai)?|/api/paas/v\d+|/compatible-mode/v\d+|/chat/completions|/messages|/models)[^\s'\"<>]*"#, 0),
        (.baseURL, #"(?i)https?://(?:127\.0\.0\.1|localhost):\d{2,5}(?:/[^\s'\"<>]*)?"#, 0),

        // 3. 普通网站 / 网址
        (.websiteURL, #"(?i)(?:https?://|www\.)[^\s'\"<>，。；！？、)）\]】]{4,}"#, 0),

        // 4. 密码 / 密钥字段（支持中英文标签）
        (.password, #"(?i)(?:密码|口令|登录密码|初始密码|password|passwd|pwd|secret)(?:是|为)?\s*[:=：]\s*['\"]?([^\s'\"，。；！？、]{4,40})['\"]?"#, 1),

        // 5. 电子邮箱
        (.email, #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, 0),

        // 6. 中国大陆手机号与固定电话
        (.phone, #"(?<!\d)1[3-9]\d[\s\-]?\d{4}[\s\-]?\d{4}(?!\d)"#, 0),
        (.phone, #"(?<!\d)0\d{2,3}[\-\s]\d{7,8}(?!\d)"#, 0),

        // 7. 18 位身份证号 / 16~19 位银行卡号 / 中国车牌号
        (.idOrCard, #"(?<!\d)(?:\d{17}[\dXx]|\d{16,19})(?!\d)"#, 0),
        (.idOrCard, #"[京津沪渝冀豫云辽黑湘皖鲁新苏浙赣鄂桂甘晋蒙陕吉闽贵粤青藏川宁琼][A-Z][\s·\-]?[A-HJ-NP-Z0-9]{5,6}"#, 0),

        // 8. IPv4 地址
        (.ipv4, #"(?<!\d)(?:(?:25[0-5]|2[0-4]\d|1?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|1?\d\d?)(?!\d)"#, 0),

        // 9. 中文地址（标签后地址 + 独立行政区划地址链）
        (.address, #"(?:地址|住址|收货地址|联系地址|家庭住址|所在地)(?:是|为)?[：:\s]+([^\s，。；！？、]{4,40})"#, 1),
        (.address, #"(?:[\u4e00-\u9fa5]{2,6}(?:省|自治区|市|特别行政区))(?:[\u4e00-\u9fa50-9]{1,10}(?:市|区|县|旗|镇|乡|街道|路|街|道|巷|弄|号|小区|大厦|广场|花园|栋|单元|室)){1,6}"#, 0),

        // 10. 中文称呼与带标签姓名
        (.personName, #"[\u4e00-\u9fa5]{1,2}(?:先生|女士|小姐|老师|经理|总监|老板|博士|教授|医生|师傅)"#, 0),
        (.personName, #"(?:姓名|联系人|收件人|收货人|户名|客户名)(?:是|为)?[：:\s]+([\u4e00-\u9fa5]{2,4})"#, 1)
    ]

    /// 返回字符串中命中的所有敏感片段的字符 Range 与类别（按用户启用类别与自定义词过滤，自动合并重叠区间）
    public static func detectMatches(
        in text: String,
        enabledCategories: Set<SensitiveCategory> = Set(SensitiveCategory.allCases),
        customKeywords: [String] = []
    ) -> [(category: SensitiveCategory, range: Range<String.Index>)] {
        guard !text.isEmpty else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var rawHits: [(category: SensitiveCategory, range: Range<String.Index>)] = []

        for (category, pattern, groupIdx) in patterns {
            guard enabledCategories.contains(category) else { continue }
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: nsRange) {
                let targetNS = (groupIdx < match.numberOfRanges && match.range(at: groupIdx).location != NSNotFound)
                    ? match.range(at: groupIdx)
                    : match.range
                if let r = Range(targetNS, in: text) {
                    rawHits.append((category, r))
                }
            }
        }

        // Apple 原生离线 NLTagger 补充识别中文人名
        if enabledCategories.contains(.personName) {
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = text
            let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
            tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: options) { tag, tokenRange in
                if tag == .personalName {
                    let token = String(text[tokenRange])
                    if token.count >= 2 && token.count <= 4 {
                        rawHits.append((.personName, tokenRange))
                    }
                }
                return true
            }
        }

        // 自定义敏感词（不区分大小写）
        if enabledCategories.contains(.custom) {
            for kw in customKeywords {
                let trimmed = kw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.count >= 2 else { continue }
                var searchStart = text.startIndex
                while searchStart < text.endIndex,
                      let found = text.range(of: trimmed, options: .caseInsensitive, range: searchStart..<text.endIndex) {
                    rawHits.append((.custom, found))
                    searchStart = found.upperBound
                }
            }
        }

        // 去重与合并重叠区间
        let sorted = rawHits.sorted {
            if $0.range.lowerBound != $1.range.lowerBound {
                return $0.range.lowerBound < $1.range.lowerBound
            }
            return $0.range.upperBound > $1.range.upperBound
        }
        var merged: [(category: SensitiveCategory, range: Range<String.Index>)] = []
        for hit in sorted {
            if let last = merged.last, hit.range.lowerBound < last.range.upperBound {
                if hit.range.upperBound > last.range.upperBound {
                    merged[merged.count - 1].range = last.range.lowerBound..<hit.range.upperBound
                }
            } else {
                merged.append(hit)
            }
        }
        return merged
    }

    public static func parseCustomKeywords(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",，;\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
    }

    public static func containsSensitiveInfo(_ text: String) -> Bool {
        !detectMatches(in: text).isEmpty
    }
}
