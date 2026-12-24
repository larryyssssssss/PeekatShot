import Foundation

/// 全局快捷键动作标识（滚动长截图与区域录屏直接在截屏后工具栏一键触发）
public enum HotKeyAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case capture
    case pinClipboard
    case toggleAllPins
    case recentHistory
    case manageHistory
    case restoreClosedPin
    case ocrCapture

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .capture:       return L10n.t("Start Capture", zh: "开始截屏")
        case .pinClipboard:  return L10n.t("Pin from Clipboard", zh: "剪贴板贴图")
        case .toggleAllPins: return L10n.t("Show or Hide All Pins", zh: "显示/隐藏全部贴图")
        case .recentHistory: return L10n.t("Recent captures", zh: "最近截图")
        case .manageHistory: return L10n.t("Screenshot History", zh: "截图历史管理")
        case .restoreClosedPin: return L10n.t("Restore Closed Pin", zh: "恢复刚关闭的贴图")
        case .ocrCapture: return L10n.t("Capture & OCR", zh: "截屏并直接识字")
        }
    }

    public var subtitle: String {
        switch self {
        case .capture:       return L10n.t("Select a window or region, then annotate, sample colors, recognize text, translate, scroll, or record", zh: "冻结屏幕、智能对焦锁定窗口/控件、取色、标注、OCR/翻译、滚动长截图或录屏")
        case .pinClipboard:  return L10n.t("Pin a clipboard image, text note, or color above other windows", zh: "将剪贴板中的图片、文本或色值直接贴在屏幕最前")
        case .toggleAllPins: return L10n.t("Hide or restore all pinned windows", zh: "一键隐藏或恢复所有已置顶的贴图浮窗")
        case .recentHistory: return L10n.t("Browse, pin or copy recent captures", zh: "浏览、贴回或复制最近截图")
        case .manageHistory: return L10n.t("Open full screenshot history with search, favorites, and batch collage", zh: "打开完整截图历史，支持全文搜索、收藏筛选、继续编辑与多选拼图")
        case .restoreClosedPin: return L10n.t("Restore the most recently closed pinned image at its previous position", zh: "在原位置恢复最近一次关闭的桌面贴图")
        case .ocrCapture: return L10n.t("Start capture and immediately run offline OCR after selecting a region", zh: "框选区域后直接执行离线 OCR 识别文字")
        }
    }

    public var numericID: UInt32 {
        switch self {
        case .capture:       return 1
        case .pinClipboard:  return 2
        case .toggleAllPins: return 3
        case .recentHistory: return 4
        case .manageHistory: return 5
        case .restoreClosedPin: return 6
        case .ocrCapture: return 7
        }
    }
}

/// 独立于 AppKit 的快捷键描述模型（使用 Carbon 虚拟键码与标准修饰键位掩码）
public struct KeyCombo: Equatable, Hashable, Codable, Sendable {
    public var keyCode: UInt32
    /// Carbon 修饰键掩码：cmdKey=256, shiftKey=512, optionKey=2048, controlKey=4096
    public var carbonModifiers: UInt32

    public static let cmdMask: UInt32     = 1 << 8   // 256
    public static let shiftMask: UInt32   = 1 << 9   // 512
    public static let optionMask: UInt32  = 1 << 11  // 2048
    public static let controlMask: UInt32 = 1 << 12  // 4096

    // Carbon kVK_ANSI_4 is the number-row 4, independent of the active input source.
    public static let defaultCapture = KeyCombo(keyCode: 21, carbonModifiers: controlMask | shiftMask)

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    /// 是否允许作为合法全局快捷键（支持单按功能键 F1-F19，或普通键配至少一个修饰键）
    public var isValidGlobalShortcut: Bool {
        if Self.functionKeyCodes.contains(keyCode) {
            return true
        }
        return carbonModifiers != 0
    }

    public var displayString: String {
        var parts = ""
        if carbonModifiers & Self.controlMask != 0 { parts += "⌃" }
        if carbonModifiers & Self.optionMask != 0  { parts += "⌥" }
        if carbonModifiers & Self.shiftMask != 0   { parts += "⇧" }
        if carbonModifiers & Self.cmdMask != 0     { parts += "⌘" }
        parts += Self.keyName(for: keyCode)
        return parts
    }

    public static let functionKeyCodes: Set<UInt32> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, // F1-F12
        105, 107, 113, 106, 64, 79, 80                          // F13-F19
    ]

    public static func keyName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 0: return "A"; case 1: return "S"; case 2: return "D"; case 3: return "F"
        case 4: return "H"; case 5: return "G"; case 6: return "Z"; case 7: return "X"
        case 8: return "C"; case 9: return "V"; case 11: return "B"; case 12: return "Q"
        case 13: return "W"; case 14: return "E"; case 15: return "R"; case 16: return "Y"
        case 17: return "T"; case 18: return "1"; case 19: return "2"; case 20: return "3"
        case 21: return "4"; case 22: return "6"; case 23: return "5"; case 24: return "="
        case 25: return "9"; case 26: return "7"; case 27: return "-"; case 28: return "8"
        case 29: return "0"; case 30: return "]"; case 31: return "O"; case 32: return "U"
        case 33: return "["; case 34: return "I"; case 35: return "P"; case 36: return "↩"
        case 37: return "L"; case 38: return "J"; case 39: return "'"; case 40: return "K"
        case 41: return ";"; case 42: return "\\"; case 43: return ","; case 44: return "/"
        case 45: return "N"; case 46: return "M"; case 47: return "."; case 48: return "⇥"
        case 49: return "Space"; case 50: return "`"; case 51: return "⌫"; case 53: return "⎋"
        case 122: return "F1"; case 120: return "F2"; case 99: return "F3"; case 118: return "F4"
        case 96: return "F5"; case 97: return "F6"; case 98: return "F7"; case 100: return "F8"
        case 101: return "F9"; case 109: return "F10"; case 103: return "F11"; case 111: return "F12"
        case 105: return "F13"; case 107: return "F14"; case 113: return "F15"; case 106: return "F16"
        case 64: return "F17"; case 79: return "F18"; case 80: return "F19"
        case 123: return "←"; case 124: return "→"; case 125: return "↓"; case 126: return "↑"
        default: return "Key(\(keyCode))"
        }
    }
}
