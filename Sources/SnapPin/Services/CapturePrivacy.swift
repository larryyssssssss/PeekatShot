import AppKit
import SnapPinCore
import ImageIO
import UniformTypeIdentifiers

/// Weak identity tracking follows derived images even after the user leaves private mode.
@MainActor
enum CapturePrivacy {
    static var enabled = false
    private static let images = NSHashTable<CGImage>(options: [.weakMemory, .objectPointerPersonality])
    static func mark(_ image: CGImage) { images.add(image) }
    static func isPrivate(_ image: CGImage) -> Bool { enabled || images.contains(image) }
    static func inherit(_ source: CGImage, to result: CGImage) {
        if isPrivate(source) { mark(result) }
    }
}

struct EditableCapture: Sendable {
    let base: CGImage
    let items: [AnnotationItem]

    @MainActor static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "keepEditableProjects") }
        set { UserDefaults.standard.set(newValue, forKey: "keepEditableProjects") }
    }

    // The composite remains the sole drag/export representation.
    @MainActor private static let drafts = NSMapTable<CGImage, Box>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    private final class Box { let value: EditableCapture; init(_ value: EditableCapture) { self.value = value } }
    @MainActor static func draft(_ image: CGImage) -> EditableCapture? { drafts.object(forKey: image)?.value }

    @MainActor static func render(source: CGImage, crop: CGRect, scale: CGFloat, items: [AnnotationItem],
                                  keepLiveAnnotations: Bool = false) -> CGImage? {
        guard let result = AnnotationRenderer.exportCompositeImage(sourceImage: source, cropLocalRect: crop, scaleFactor: scale, items: items) else { return nil }
        CapturePrivacy.inherit(source, to: result)
        if keepLiveAnnotations || (enabled && !CapturePrivacy.isPrivate(result)),
           let project = make(source: source, crop: crop, scale: scale, items: items) {
            CapturePrivacy.inherit(source, to: project.base)
            drafts.setObject(Box(project), forKey: result)
        }
        return result
    }

    static func make(source: CGImage, crop: CGRect, scale: CGFloat, items: [AnnotationItem]) -> EditableCapture? {
        // Never serialize a removable mask or annotations underneath it.
        let split = items.lastIndex(where: { $0.tool == .mosaic }).map { $0 + 1 } ?? 0
        let visible = items.dropFirst(split).filter { $0.boundingRect.intersects(crop) }
        guard !visible.isEmpty,
              let base = AnnotationRenderer.exportCompositeImage(sourceImage: source, cropLocalRect: crop, scaleFactor: scale, items: Array(items.prefix(split))) else { return nil }
        let rect = CoordinateConverter.viewLocalToImagePixelRect(localRect: crop, scaleFactor: scale, imagePixelWidth: source.width, imagePixelHeight: source.height)
        func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale - rect.minX, y: p.y * scale - rect.minY) }
        return EditableCapture(base: base, items: visible.map { item in
            var copy = item
            copy.startPoint = pixel(item.startPoint)
            copy.endPoint = pixel(item.endPoint)
            copy.points = item.points.map(pixel)
            copy.lineWidth *= scale
            copy.highlighterHeight = item.highlighterHeight.map { $0 * scale }
            copy.fontSize *= scale
            copy.mosaicPatternSize = item.mosaicPatternSize.map { $0 * scale }
            copy.spotlightOutlineWidth = item.spotlightOutlineWidth.map { $0 * scale }
            if item.tool == .stepNumber { copy.stepRadius = item.badgeRadius * scale }
            copy.transformErasures(scaleX: scale, scaleY: scale, point: pixel)
            return copy
        })
    }

    private struct Archive: Codable { let version: Int; let png: Data; let items: [AnnotationItem] }
    func save(to url: URL) throws {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dest, base, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(Archive(version: 1, png: data as Data, items: items)).write(to: url, options: .atomic)
    }
    static func load(_ url: URL) -> EditableCapture? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let archive = try? PropertyListDecoder().decode(Archive.self, from: data), archive.version == 1,
              let src = CGImageSourceCreateWithData(archive.png as CFData, nil),
              let base = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return EditableCapture(base: base, items: archive.items)
    }
}
