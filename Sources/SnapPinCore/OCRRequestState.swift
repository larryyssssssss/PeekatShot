import Foundation

/// One generation per image load, even when the history ID is absent or reused.
public struct OCRRequestState: Sendable {
    public private(set) var loadGeneration: UInt64 = 0
    public private(set) var historyItemID: UUID?
    public private(set) var hasUserEditedText = false

    public init() {}

    @discardableResult
    public mutating func beginLoad(historyItemID: UUID?) -> UInt64 {
        loadGeneration &+= 1
        self.historyItemID = historyItemID
        hasUserEditedText = false
        return loadGeneration
    }

    public mutating func markUserEdited() {
        hasUserEditedText = true
    }

    public func shouldApplyReflow(for generation: UInt64) -> Bool {
        generation == loadGeneration && !hasUserEditedText
    }

    public func beginReRecognize() -> (generation: UInt64, historyItemID: UUID?) {
        (loadGeneration, historyItemID)
    }

    public func shouldApplyReRecognize(for generation: UInt64) -> Bool {
        generation == loadGeneration
    }
}
