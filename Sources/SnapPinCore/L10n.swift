import Foundation

/// 应用界面语言选项：默认跟随 macOS 系统语言（中文系统自动简体中文，其余系统默认英文），可随时在设置中手动切换
public enum AppLanguage: String, Codable, CaseIterable, Sendable, Identifiable {
    case system = "system"
    case en = "en"
    case zhHans = "zh-Hans"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return L10n.t("Follow System", zh: "跟随系统语言")
        case .en:     return "English"
        case .zhHans: return "简体中文"
        }
    }

    /// 解析当前实际生效的语言（非中文系统一律回落到 English）
    public var resolvedCode: String {
        switch self {
        case .en:
            return "en"
        case .zhHans:
            return "zh-Hans"
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("zh") ? "zh-Hans" : "en"
        }
    }

    public var isChinese: Bool {
        resolvedCode == "zh-Hans"
    }
}

/// 轻量双语本地化工具（默认英文 + 简体中文，随系统语言自动匹配并支持热切换）
public enum L10n {
    public static let languageKey = "com.snappin.appLanguage.v1"

    public static var currentSetting: AppLanguage {
        get {
            if let raw = UserDefaults.standard.string(forKey: languageKey),
               let parsed = AppLanguage(rawValue: raw) {
                return parsed
            }
            return .system
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: languageKey)
        }
    }

    public static var isChinese: Bool {
        currentSetting.isChinese
    }

    /// 根据当前生效语言返回对应文案（英文为基准，中文系统或切换中文后返回 zh）
    public static func t(_ en: String, zh: String) -> String {
        isChinese ? zh : en
    }
}
