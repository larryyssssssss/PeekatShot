import CoreGraphics
import Foundation
import SnapPinCore

@MainActor
final class HistoryOCRIndexer {
    static let shared = HistoryOCRIndexer()

    typealias Recognizer = @MainActor (CGImage) async throws -> String
    private let recognize: Recognizer
    private let isEnabled: @MainActor () -> Bool
    private let writeBack: @MainActor (String, UUID) -> Void
    private var queue: [(id: UUID, image: CGImage)] = []
    private var active: (id: UUID, task: Task<Void, Never>)?

    init(recognizer: @escaping Recognizer = { image in
        try await OCRService.recognizeText(in: image, accurate: true).fullText
    }, isEnabled: @escaping @MainActor () -> Bool = { AppSettings.shared.autoIndexHistoryOCR },
       writeBack: @escaping @MainActor (String, UUID) -> Void = { text, id in
           HistoryManager.shared.updateAutoOCRText(text, for: id)
       }) {
        self.recognize = recognizer
        self.isEnabled = isEnabled
        self.writeBack = writeBack
    }

    func enqueue(id: UUID, cgImage: CGImage) {
        guard isEnabled(), !CapturePrivacy.isPrivate(cgImage),
              active?.id != id, !queue.contains(where: { $0.id == id }) else { return }
        queue.append((id, cgImage))
        startNext()
    }

    func cancel(id: UUID) {
        queue.removeAll { $0.id == id }
        if active?.id == id { active?.task.cancel() }
    }

    func cancelAll() {
        queue.removeAll()
        active?.task.cancel()
    }

    private func startNext() {
        guard active == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        let task = Task(priority: .utility) {
            // Vision 不保证响应取消，必须等调用返回才能释放串行槽位。
            defer {
                active = nil
                startNext()
            }
            guard !Task.isCancelled, isEnabled(), !CapturePrivacy.isPrivate(job.image),
                  let text = try? await recognize(job.image),
                  !Task.isCancelled, isEnabled(), !CapturePrivacy.isPrivate(job.image) else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { writeBack(trimmed, job.id) }
        }
        active = (job.id, task)
    }
}
