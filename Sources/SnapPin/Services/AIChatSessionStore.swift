import Foundation
import AppKit
import ImageIO
import SnapPinCore
import UniformTypeIdentifiers

/// 单条 AI 识图对话消息
struct AIChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    var text: String
    /// 关联截图文件名（存在 ai_attachments 目录下，仅 user 消息可能携带）
    let imageFileName: String?
    let createdAt: Date

    init(id: UUID = UUID(), role: Role, text: String, imageFileName: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.imageFileName = imageFileName
        self.createdAt = createdAt
    }
}

/// 单个 AI 识图会话
struct AIChatSession: Identifiable, Codable, Equatable {
    fileprivate static let defaultTitle = "新截图提问"

    let id: UUID
    var title: String
    var modelName: String

    var displayTitle: String {
        title == Self.defaultTitle ? L10n.t("New Screenshot Question", zh: title) : title
    }
    let createdAt: Date
    var lastActiveAt: Date
    var messages: [AIChatMessage]

    init(
        id: UUID = UUID(),
        title: String = AIChatSession.defaultTitle,
        modelName: String = "",
        createdAt: Date = Date(),
        lastActiveAt: Date = Date(),
        messages: [AIChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.modelName = modelName
        self.createdAt = createdAt
        self.lastActiveAt = lastActiveAt
        self.messages = messages
    }
}

/// AI 识图对话本地会话管理器：
/// - 持久化到 ~/Library/Application Support/SnapPin/ai_sessions.json（截图以压缩 JPEG 存于 ai_attachments/）
/// - 支持 5 分钟热延续：距上次活跃 < 5 分钟自动延续上次会话，>= 5 分钟自动开启全新会话
@MainActor
final class AIChatSessionStore: ObservableObject {
    static let shared = AIChatSessionStore()

    /// 5 分钟内无追问则下次自动新建会话
    static let sessionReuseInterval: TimeInterval = 5 * 60

    @Published private(set) var sessions: [AIChatSession] = []

    private let baseDir: URL
    private let attachmentsDir: URL
    private let metadataURL: URL
    private let fm = FileManager.default
    private var imageCache: [String: NSImage] = [:]

    let ephemeral: Bool
    private var memory: [String: Data] = [:]

    init(directory: URL? = nil, ephemeral: Bool = false) {
        self.ephemeral = ephemeral
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        self.baseDir = directory ?? appSupport.appendingPathComponent("SnapPin", isDirectory: true)
        self.attachmentsDir = baseDir.appendingPathComponent("ai_attachments", isDirectory: true)
        self.metadataURL = baseDir.appendingPathComponent("ai_sessions.json")
        if ephemeral { return }
        try? fm.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        load()
    }

    /// 根据 5 分钟规则决定复用最近会话还是新建会话
    func resolveSessionForNewCapture(modelName: String) -> AIChatSession {
        if let latest = sessions.first,
           Date().timeIntervalSince(latest.lastActiveAt) < Self.sessionReuseInterval {
            return latest
        }
        return createNewSession(modelName: modelName)
    }

    @discardableResult
    func createNewSession(modelName: String = "") -> AIChatSession {
        let session = AIChatSession(modelName: modelName)
        sessions.insert(session, at: 0)
        pruneIfNeeded()
        save()
        return session
    }

    func session(withID id: UUID) -> AIChatSession? {
        sessions.first(where: { $0.id == id })
    }

    func appendMessage(_ msg: AIChatMessage, to sessionID: UUID, modelName: String? = nil) {
        guard let idx = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[idx].messages.append(msg)
        sessions[idx].lastActiveAt = Date()
        if let modelName, !modelName.isEmpty {
            sessions[idx].modelName = modelName
        }
        // 自动用首条有文字的用户提问或首条 AI 摘要命名会话
        if sessions[idx].title == AIChatSession.defaultTitle {
            let trimmed = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let oneLine = trimmed.replacingOccurrences(of: "\n", with: " ")
                sessions[idx].title = oneLine.count > 22 ? String(oneLine.prefix(22)) + "…" : oneLine
            }
        }
        // 将最新活跃会话置顶
        let updated = sessions.remove(at: idx)
        sessions.insert(updated, at: 0)
        save()
    }

    func deleteSession(_ id: UUID) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        let removed = sessions.remove(at: idx)
        for msg in removed.messages {
            if let fn = msg.imageFileName { memory.removeValue(forKey: fn) }
            if let fn = msg.imageFileName, let url = attachmentURL(fn) {
                try? fm.removeItem(at: url)
                imageCache.removeValue(forKey: fn)
            }
        }
        save()
    }

    func clearAll() {
        memory.removeAll()
        for s in sessions {
            for msg in s.messages {
                if let fn = msg.imageFileName, let url = attachmentURL(fn) {
                    try? fm.removeItem(at: url)
                }
            }
        }
        imageCache.removeAll()
        sessions.removeAll()
        save()
    }

    /// 将截屏缩放并压缩为 JPEG 附件存入本地，仅在构建请求时编码为 Base64
    func saveAttachment(cgImage: CGImage) -> String? {
        guard let jpegData = Self.encodeResizedJPEG(cgImage: cgImage, maxEdge: 1280, quality: 0.82) else {
            return nil
        }
        let fileName = "ai_\(UUID().uuidString).jpg"
        if ephemeral { memory[fileName] = jpegData; return fileName }
        let url = attachmentsDir.appendingPathComponent(fileName)
        do { try jpegData.write(to: url, options: .atomic) }
        catch { return nil }
        if let nsImg = NSImage(data: jpegData) {
            if imageCache.count >= 60 { imageCache.removeAll() }
            imageCache[fileName] = nsImg
        }
        return fileName
    }

    private func attachmentURL(_ name: String) -> URL? {
        guard !ephemeral, name.hasPrefix("ai_"), name.hasSuffix(".jpg"), !name.contains("/") else { return nil }
        let url = attachmentsDir.appendingPathComponent(name)
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return url
    }

    func loadAttachmentImage(fileName: String) -> NSImage? {
        if ephemeral { return memory[fileName].flatMap { NSImage(data: $0) } }
        if let cached = imageCache[fileName] { return cached }
        guard let url = attachmentURL(fileName) else { return nil }
        guard let img = NSImage(contentsOf: url) else { return nil }
        if imageCache.count >= 60 { imageCache.removeAll() }
        imageCache[fileName] = img
        return img
    }

    func loadAttachmentBase64(fileName: String) -> String? {
        if ephemeral { return memory[fileName]?.base64EncodedString() }
        guard let url = attachmentURL(fileName) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return data.base64EncodedString()
    }

    private func pruneIfNeeded() {
        let maxSessions = 80
        while sessions.count > maxSessions {
            let removed = sessions.removeLast()
            for msg in removed.messages {
            if let fn = msg.imageFileName { memory.removeValue(forKey: fn) }
                if let fn = msg.imageFileName, let url = attachmentURL(fn) {
                    try? fm.removeItem(at: url)
                    imageCache.removeValue(forKey: fn)
                }
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([AIChatSession].self, from: data)
        else { return }
        sessions = decoded.sorted { $0.lastActiveAt > $1.lastActiveAt }
    }

    private func save() {
        if ephemeral { return }
        if let data = try? JSONEncoder().encode(sessions) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }

    nonisolated static func encodeResizedJPEG(cgImage: CGImage, maxEdge: CGFloat, quality: CGFloat) -> Data? {
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        guard w > 0, h > 0 else { return nil }
        let scale = max(w, h) > maxEdge ? (maxEdge / max(w, h)) : 1.0
        let targetW = max(Int((w * scale).rounded()), 1)
        let targetH = max(Int((h * scale).rounded()), 1)

        let finalImage: CGImage
        if scale < 0.999,
           let ctx = CGContext(
               data: nil,
               width: targetW,
               height: targetH,
               bitsPerComponent: 8,
               bytesPerRow: 0,
               space: CGColorSpaceCreateDeviceRGB(),
               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
           ) {
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            finalImage = ctx.makeImage() ?? cgImage
        } else {
            finalImage = cgImage
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, finalImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }
}
