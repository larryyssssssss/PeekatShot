import Foundation

/// 每次识别独立保存启动时的剪贴板版本。只有通过检查才调用写入闭包。
public struct OCRClipboardPolicy: Sendable {
    public enum Outcome: Equatable, Sendable {
        case copied, skippedEmpty, skippedDisabled, skippedPasteboardChanged, writeFailed
    }

    private let initialChangeCount: Int

    public init(initialChangeCount: Int) {
        self.initialChangeCount = initialChangeCount
    }

    @discardableResult
    public func copy(
        _ text: String,
        autoCopyEnabled: Bool,
        forceCopy: Bool = false,
        currentChangeCount: Int,
        write: (String) -> Bool
    ) -> Outcome {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .skippedEmpty }
        guard forceCopy || autoCopyEnabled else { return .skippedDisabled }
        guard currentChangeCount == initialChangeCount else { return .skippedPasteboardChanged }
        return write(text) ? .copied : .writeFailed
    }
}
