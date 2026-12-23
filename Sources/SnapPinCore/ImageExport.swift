import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public extension ImageSaveFormat {
    var contentType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .tiff: .tiff
        }
    }
}

public enum ImageExport {
    public enum Size: Equatable, Sendable {
        case original
        case width(Int)
        case height(Int)
        case fixed(width: Int, height: Int, crop: Bool)
    }

    public struct Options: Equatable, Sendable {
        public var size: Size
        public var format: ImageSaveFormat
        public var maximumBytes: Int?

        public init(size: Size, format: ImageSaveFormat, maximumBytes: Int?) {
            self.size = size
            self.format = format
            self.maximumBytes = maximumBytes
        }
    }

    public struct Result: Sendable {
        public let data: Data
        public let width: Int
        public let height: Int
    }

    public enum Failure: Error {
        case invalidDimensions
        case unachievableLimit
        case encoding
    }

    public static func prepare(_ original: CGImage, options: Options, jpegQuality: Double) throws -> Result {
        let maximumBytes = options.maximumBytes
        if let maximumBytes, maximumBytes <= 0 { throw Failure.unachievableLimit }
        let dimensions = try dimensions(for: options.size, image: original)
        let preferredQuality = min(max(jpegQuality, 0), 1)
        var (width, height) = dimensions
        let mayResize = options.size == .original
        while true {
            try Task.checkCancellation()
            let image = try render(original, width: width, height: height, options: options)
            let data = try encode(image, format: options.format, quality: preferredQuality)
            guard let maximumBytes, data.count > maximumBytes else {
                return Result(data: data, width: width, height: height)
            }

            var smallest = data.count
            if options.format == .jpeg {
                // Keep text readable when pixels can be reduced. Fixed dimensions may need lower quality.
                let minimumQuality = mayResize ? min(0.55, preferredQuality) : 0
                if minimumQuality < preferredQuality {
                    let minimum = try encode(image, format: .jpeg, quality: minimumQuality)
                    smallest = minimum.count
                    if minimum.count <= maximumBytes {
                        var best = minimum
                        var low = minimumQuality
                        var high = preferredQuality
                        for _ in 0..<8 {
                            try Task.checkCancellation()
                            let middle = (low + high) / 2
                            let candidate = try encode(image, format: .jpeg, quality: middle)
                            if candidate.count <= maximumBytes {
                                best = candidate
                                low = middle
                            } else {
                                high = middle
                            }
                        }
                        return Result(data: best, width: width, height: height)
                    }
                }
            }

            guard mayResize, width > 1 || height > 1 else { throw Failure.unachievableLimit }
            let scale = min(0.85, sqrt(Double(maximumBytes) / Double(smallest)) * 0.96)
            let longEdge = max(1, Int(Double(max(width, height)) * scale))
            let ratio = Double(longEdge) / Double(max(original.width, original.height))
            width = max(1, Int((Double(original.width) * ratio).rounded()))
            height = max(1, Int((Double(original.height) * ratio).rounded()))
        }
    }

    public static func writeOriginal(_ image: CGImage, to url: URL, format: ImageSaveFormat, jpegQuality: Double) throws {
        let staging = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: staging) }
        let destination = CGImageDestinationCreateWithURL(staging as CFURL, format.contentType.identifier as CFString, 1, nil)
        try finish(destination, image: image, format: format, quality: jpegQuality)
        guard rename(staging.path, url.path) == 0 else { throw Failure.encoding }
    }

    public static func dimensions(for size: Size, image: CGImage) throws -> (width: Int, height: Int) {
        let width: Int
        let height: Int
        switch size {
        case .original:
            return (image.width, image.height)
        case .width(let target):
            guard (1...64_000_000).contains(target) else { throw Failure.invalidDimensions }
            width = target
            height = proportional(target, from: image.width, to: image.height)
        case .height(let target):
            guard (1...64_000_000).contains(target) else { throw Failure.invalidDimensions }
            width = proportional(target, from: image.height, to: image.width)
            height = target
        case .fixed(let targetWidth, let targetHeight, _):
            width = targetWidth
            height = targetHeight
        }
        guard width > 0, height > 0, width <= 64_000_000 / height else { throw Failure.invalidDimensions }
        return (width, height)
    }

    private static func proportional(_ size: Int, from: Int, to: Int) -> Int {
        let result = (Double(size) * Double(to) / Double(from)).rounded()
        return max(1, Int(min(64_000_001, result)))
    }

    private static func render(_ image: CGImage, width: Int, height: Int, options: Options) throws -> CGImage {
        let hasAlpha: Bool = switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
        let flatten = options.format == .jpeg && hasAlpha
        if width == image.width, height == image.height, !flatten { return image }

        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure.encoding
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if options.format == .jpeg {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(bounds)
        }
        var drawingRect = bounds
        if case .fixed(_, _, let crop) = options.size {
            let horizontal = bounds.width / CGFloat(image.width)
            let vertical = bounds.height / CGFloat(image.height)
            let scale = crop ? max(horizontal, vertical) : min(horizontal, vertical)
            let drawingWidth = CGFloat(image.width) * scale
            let drawingHeight = CGFloat(image.height) * scale
            drawingRect = CGRect(x: (bounds.width - drawingWidth) / 2, y: (bounds.height - drawingHeight) / 2,
                                 width: drawingWidth, height: drawingHeight)
        }
        context.interpolationQuality = .high
        context.draw(image, in: drawingRect)
        guard let rendered = context.makeImage() else { throw Failure.encoding }
        return rendered
    }

    private static func encode(_ image: CGImage, format: ImageSaveFormat, quality: Double) throws -> Data {
        try Task.checkCancellation()
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, format.contentType.identifier as CFString, 1, nil)
        try finish(destination, image: image, format: format, quality: quality)
        return data as Data
    }

    private static func finish(_ destination: CGImageDestination?, image: CGImage, format: ImageSaveFormat, quality: Double) throws {
        guard let destination else { throw Failure.encoding }
        let properties = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary : nil
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { throw Failure.encoding }
    }
}
