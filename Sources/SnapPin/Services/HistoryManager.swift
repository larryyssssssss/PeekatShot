import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers
import SnapPinCore

struct HistoryItem: Identifiable, Codable, Equatable {
    enum SourceKind: String, Codable {
        case screenshot
        case pin
        case ocr

        var badgeTitle: String {
            switch self {
            case .screenshot: return "截图"
            case .pin:        return "贴图"
            case .ocr:        return "OCR"
            }
        }
    }

    let id: UUID
    let createdAt: Date
    let pixelWidth: Int
    let pixelHeight: Int
    let imageFileName: String
    let source: SourceKind
    var ocrText: String?
}

/// 本地截图自动缓存与历史管理（默认保存在系统「图片」目录下的 Screenshots 文件夹：~/Pictures/Screenshots）
@MainActor
final class HistoryManager: ObservableObject {
    static let shared = HistoryManager()

    @Published private(set) var items: [HistoryItem] = []

    let baseDirectory: URL
    private let metadataURL: URL
    private let fileManager = FileManager.default
    private var thumbnailCache: [UUID: NSImage] = [:]

    // PNG、删除与索引共用 FIFO，避免旧快照覆盖 OCR 更新或清空操作。
    private let storage = DispatchQueue(label: "SnapPin.history.storage", qos: .utility)
    private var pending: [UUID: CGImage] = [:]

    func flush() { storage.sync {} }

    init(directory: URL? = nil) {
        let pictures = fileManager.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Pictures")
        self.baseDirectory = directory ?? pictures.appendingPathComponent("Screenshots", isDirectory: true)
        self.metadataURL = baseDirectory.appendingPathComponent(".snappin_history.json")
        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        loadMetadata()
    }

    @discardableResult
    func record(cgImage: CGImage, source: HistoryItem.SourceKind, ocrText: String? = nil) -> HistoryItem? {
        let id = UUID()
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let shortID = id.uuidString
        let fileName = "SnapPin_\(df.string(from: Date()))_\(shortID).png"
        let fileURL = baseDirectory.appendingPathComponent(fileName)

        let item = HistoryItem(
            id: id,
            createdAt: Date(),
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            imageFileName: fileName,
            source: source,
            ocrText: ocrText
        )

        // 先立即入内存列表，高分辨率 PNG 编码落盘放后台队列执行，彻底消除截屏后主线程卡顿
        pending[id] = cgImage
        items.insert(item, at: 0)
        storage.async { [weak self] in
            let saved = Self.writePNG(cgImage: cgImage, to: fileURL)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pending.removeValue(forKey: id) != nil else { return }
                if !saved {
                    NSLog("SnapPin: history PNG write failed (%@)", fileName)
                    self.delete(item)
                }
            }
        }
        pruneIfNeeded(save: false)
        saveMetadata()
        return item
    }

    func updateOCRText(_ text: String, for id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].ocrText = text
        saveMetadata()
    }

    func imageURL(for item: HistoryItem) -> URL {
        baseDirectory.appendingPathComponent(item.imageFileName)
    }

    func loadCGImage(for item: HistoryItem) -> CGImage? {
        if let image = pending[item.id] { return image }
        let url = imageURL(for: item)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    func loadNSImage(for item: HistoryItem) -> NSImage? {
        if let image = pending[item.id] {
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
        return NSImage(contentsOf: imageURL(for: item))
    }

    func loadThumbnail(for item: HistoryItem, maxPixelSize: CGFloat = 420) -> NSImage? {
        if pending[item.id] != nil { return loadNSImage(for: item) }
        if let cached = thumbnailCache[item.id] {
            return cached
        }
        let url = imageURL(for: item)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let thumbCG = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return loadNSImage(for: item)
        }
        let img = NSImage(cgImage: thumbCG, size: NSSize(width: thumbCG.width, height: thumbCG.height))
        if thumbnailCache.count >= 80 {
            thumbnailCache.removeAll()
        }
        thumbnailCache[item.id] = img
        return img
    }

    private func removeFile(_ item: HistoryItem) {
        pending.removeValue(forKey: item.id)
        let url = imageURL(for: item)
        storage.async {
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { }
            catch { NSLog("SnapPin: history deletion failed: %@", error.localizedDescription) }
        }
    }

    func delete(_ item: HistoryItem) {
        guard let item = items.first(where: { $0.id == item.id }) else { return }
        removeFile(item)
        thumbnailCache.removeValue(forKey: item.id)
        items.removeAll { $0.id == item.id }
        saveMetadata()
    }

    func clearAll() {
        for item in items {
            removeFile(item)
        }
        thumbnailCache.removeAll()
        items.removeAll()
        saveMetadata()
    }

    func pruneIfNeeded(save: Bool = true) {
        let maxCount = max(AppSettings.shared.maxHistoryCount, 5)
        guard items.count > maxCount else { return }
        while items.count > maxCount {
            let removed = items.removeLast()
            removeFile(removed)
            thumbnailCache.removeValue(forKey: removed.id)
        }
        if save { saveMetadata() }
    }

    private func loadMetadata() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([HistoryItem].self, from: data)
        else { return }
        items = decoded.filter { item in
            let name = item.imageFileName
            guard name.hasPrefix("SnapPin_"), name.hasSuffix(".png"), !name.contains("/") else { return false }
            let url = imageURL(for: item)
            return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    private func saveMetadata() {
        storage.async { [items, metadataURL] in
            do { try JSONEncoder().encode(items).write(to: metadataURL, options: .atomic) }
            catch { NSLog("SnapPin: history index write failed: %@", error.localizedDescription) }
        }
    }

    nonisolated static func writePNG(cgImage: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        return CGImageDestinationFinalize(dest)
    }

    nonisolated static func writeImage(cgImage: CGImage, to url: URL, format: ImageSaveFormat, jpegQuality: Double) -> Bool {
        let utType: UTType
        var props: [CFString: Any] = [:]
        switch format {
        case .png:
            utType = .png
        case .jpeg:
            utType = .jpeg
            props[kCGImageDestinationLossyCompressionQuality] = jpegQuality
        case .tiff:
            utType = .tiff
        }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, cgImage, props.isEmpty ? nil : props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}
