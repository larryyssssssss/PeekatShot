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
            case .screenshot: return L10n.t("Screenshot", zh: "截图")
            case .pin:        return L10n.t("Pin Image", zh: "贴图")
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
    var isFavorite: Bool
    let sourceAppName: String?
    let sourceAppBundleID: String?

    init(id: UUID, createdAt: Date, pixelWidth: Int, pixelHeight: Int, imageFileName: String,
         source: SourceKind, ocrText: String? = nil, isFavorite: Bool = false,
         sourceAppName: String? = nil, sourceAppBundleID: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.imageFileName = imageFileName
        self.source = source
        self.ocrText = ocrText
        self.isFavorite = isFavorite
        self.sourceAppName = sourceAppName
        self.sourceAppBundleID = sourceAppBundleID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        pixelWidth = try values.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try values.decode(Int.self, forKey: .pixelHeight)
        imageFileName = try values.decode(String.self, forKey: .imageFileName)
        source = try values.decode(SourceKind.self, forKey: .source)
        ocrText = try values.decodeIfPresent(String.self, forKey: .ocrText)
        isFavorite = try values.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        sourceAppName = try values.decodeIfPresent(String.self, forKey: .sourceAppName)
        sourceAppBundleID = try values.decodeIfPresent(String.self, forKey: .sourceAppBundleID)
    }
}

/// 本地截图自动缓存与历史管理（默认保存在系统「图片」目录下的 Screenshots 文件夹：~/Pictures/Screenshots）
@MainActor
final class HistoryManager: ObservableObject {
    static let shared = HistoryManager()

    @Published private(set) var items: [HistoryItem] = []

    let baseDirectory: URL
    private let metadataURL: URL
    private let fileManager = FileManager.default
    private var thumbnailSizes: [UUID: Set<CGFloat>] = [:]
    private let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.countLimit = 100
        return cache
    }()

    // PNG、删除与索引共用 FIFO，避免旧快照覆盖 OCR 更新或清空操作。
    private let storage = DispatchQueue(label: "SnapPin.history.storage", qos: .utility)
    private var pending: [UUID: CGImage] = [:]

    func flush() { storage.sync {} }

    private let indexer: HistoryOCRIndexer?
    private let historyLimit: @MainActor () -> Int

    init(directory: URL? = nil, indexer: HistoryOCRIndexer? = nil,
         historyLimit: @escaping @MainActor () -> Int = { AppSettings.shared.maxHistoryCount }) {
        // 独立目录不能将识别结果写回正式历史。
        self.indexer = indexer ?? (directory == nil ? HistoryOCRIndexer.shared : nil)
        self.historyLimit = historyLimit
        let pictures = fileManager.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Pictures")
        self.baseDirectory = directory ?? pictures.appendingPathComponent("Screenshots", isDirectory: true)
        self.metadataURL = baseDirectory.appendingPathComponent(".snappin_history.json")
        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        loadMetadata()
    }

    @discardableResult
    func record(cgImage: CGImage, source: HistoryItem.SourceKind, ocrText: String? = nil,
                sourceAppName: String? = nil, sourceAppBundleID: String? = nil) -> HistoryItem? {
        guard !CapturePrivacy.isPrivate(cgImage) else { CapturePrivacy.mark(cgImage); return nil }
        let project = EditableCapture.enabled ? EditableCapture.draft(cgImage) : nil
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
            ocrText: ocrText,
            sourceAppName: sourceAppName,
            sourceAppBundleID: sourceAppBundleID
        )

        // 先立即入内存列表，高分辨率 PNG 编码落盘放后台队列执行，彻底消除截屏后主线程卡顿
        pending[id] = cgImage
        items.insert(item, at: 0)
        storage.async { [weak self] in
            let saved = Self.writePNG(cgImage: cgImage, to: fileURL)
            if saved, let project {
                do { try project.save(to: Self.projectURL(id, in: fileURL.deletingLastPathComponent())) }
                catch { DispatchQueue.main.async { ToastHUD.shared.show(L10n.t("Saved the image. Could not save the editable project.", zh: "已保存成图，工程写入失败")) } }
            }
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
        if ocrText == nil, pending[id] != nil {
            indexer?.enqueue(id: item.id, cgImage: cgImage)
        }
        return item
    }

    func toggleFavorite(for id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        setFavorite(!item.isFavorite, for: id)
    }

    func setFavorite(_ isFavorite: Bool, for id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              items[idx].isFavorite != isFavorite else { return }
        items[idx].isFavorite = isFavorite
        saveMetadata()
    }

    func availableSourceApps() -> [String] {
        let names = items.compactMap { $0.sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Set(names.filter { !$0.isEmpty }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func updateAutoOCRText(_ text: String, for id: UUID) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = items.firstIndex(where: { $0.id == id }),
              items[idx].ocrText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false else { return }
        items[idx].ocrText = trimmed
        saveMetadata()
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
        let key = "\(item.id.uuidString)-\(maxPixelSize)" as NSString
        if let cached = thumbnailCache.object(forKey: key) {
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
        thumbnailSizes[item.id, default: []].insert(maxPixelSize)
        thumbnailCache.setObject(img, forKey: key, cost: thumbCG.bytesPerRow * thumbCG.height)
        return img
    }

    nonisolated static func projectURL(_ id: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent(".peekat-\(id.uuidString).project")
    }

    func project(for item: HistoryItem) -> EditableCapture? {
        guard items.contains(where: { $0.id == item.id }) else { return nil }
        if let image = pending[item.id] { return EditableCapture.draft(image) }
        return EditableCapture.load(Self.projectURL(item.id, in: baseDirectory))
    }

    private func removeFile(_ item: HistoryItem) {
        indexer?.cancel(id: item.id)
        for size in thumbnailSizes.removeValue(forKey: item.id) ?? [] {
            thumbnailCache.removeObject(forKey: "\(item.id.uuidString)-\(size)" as NSString)
        }
        pending.removeValue(forKey: item.id)
        let url = imageURL(for: item)
        storage.async {
            let archive = Self.projectURL(item.id, in: url.deletingLastPathComponent())
            do { try FileManager.default.removeItem(at: archive) }
            catch CocoaError.fileNoSuchFile { }
            catch { NSLog("PeekatShot: project deletion failed: %@", error.localizedDescription) }
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { }
            catch { NSLog("SnapPin: history deletion failed: %@", error.localizedDescription) }
        }
    }

    func delete(_ item: HistoryItem) {
        guard let item = items.first(where: { $0.id == item.id }) else { return }
        removeFile(item)
        items.removeAll { $0.id == item.id }
        saveMetadata()
    }

    func clearAll(includeFavorites: Bool = false) {
        for item in items where includeFavorites || !item.isFavorite {
            removeFile(item)
        }
        items.removeAll { includeFavorites || !$0.isFavorite }
        saveMetadata()
    }

    func pruneIfNeeded(save: Bool = true) {
        let maxCount = max(historyLimit(), 5)
        guard items.count > maxCount else { return }
        let victims = items.reversed().lazy.filter { !$0.isFavorite }.prefix(items.count - maxCount)
        let ids = Set(victims.map { $0.id })
        guard !ids.isEmpty else { return }
        for item in victims { removeFile(item) }
        items.removeAll { ids.contains($0.id) }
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
        let staging = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: staging) }
        guard let dest = CGImageDestinationCreateWithURL(staging as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return false }
        return rename(staging.path, url.path) == 0
    }

}
