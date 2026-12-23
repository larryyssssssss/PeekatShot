import Foundation
import CoreGraphics

public enum ColorFormat: String, CaseIterable, Codable, Sendable {
    case hex
    case rgb
    case hsl

    public var displayName: String {
        switch self {
        case .hex: return "HEX"
        case .rgb: return "RGB"
        case .hsl: return "HSL"
        }
    }

    public func next() -> ColorFormat {
        switch self {
        case .hex: return .rgb
        case .rgb: return .hsl
        case .hsl: return .hex
        }
    }
}

public struct RGBAColor: Equatable, Codable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8
    public var a: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }

    public var rgbString: String {
        "rgb(\(r), \(g), \(b))"
    }

    public var hslString: String {
        let rf = Double(r) / 255.0
        let gf = Double(g) / 255.0
        let bf = Double(b) / 255.0
        let maxV = max(rf, gf, bf)
        let minV = min(rf, gf, bf)
        let delta = maxV - minV
        let l = (maxV + minV) / 2.0

        var h: Double = 0
        var s: Double = 0
        if delta > 0.0001 {
            s = l > 0.5 ? delta / (2.0 - maxV - minV) : delta / (maxV + minV)
            if maxV == rf {
                h = ((gf - bf) / delta) + (gf < bf ? 6 : 0)
            } else if maxV == gf {
                h = ((bf - rf) / delta) + 2
            } else {
                h = ((rf - gf) / delta) + 4
            }
            h *= 60.0
        }
        return "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
    }

    public func formatted(as format: ColorFormat) -> String {
        switch format {
        case .hex: return hexString
        case .rgb: return rgbString
        case .hsl: return hslString
        }
    }

    public var cgColor: CGColor {
        CGColor(
            srgbRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: CGFloat(a) / 255.0
        )
    }

    /// 解析形如 `#RRGGBB`、`RRGGBB`、`#RGB`、`rgb(r,g,b)` 的色值（用于剪贴板贴色卡）
    public static func parse(from text: String) -> RGBAColor? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("#") {
            let hex = String(trimmed.dropFirst())
            if hex.count == 6, let val = UInt32(hex, radix: 16) {
                return RGBAColor(
                    r: UInt8((val >> 16) & 0xFF),
                    g: UInt8((val >> 8) & 0xFF),
                    b: UInt8(val & 0xFF)
                )
            } else if hex.count == 3, let val = UInt32(hex, radix: 16) {
                let r = UInt8((val >> 8) & 0xF) * 17
                let g = UInt8((val >> 4) & 0xF) * 17
                let b = UInt8(val & 0xF) * 17
                return RGBAColor(r: r, g: g, b: b)
            }
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("rgb(") && lower.hasSuffix(")") {
            let inner = lower.dropFirst(4).dropLast()
            let parts = inner.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 3 && parts.allSatisfy({ (0...255).contains($0) }) {
                return RGBAColor(r: UInt8(parts[0]), g: UInt8(parts[1]), b: UInt8(parts[2]))
            }
        }
        return nil
    }
}

/// 零开销像素缓冲区，用于 120fps 实时放大镜与像素取色
public final class PixelBuffer: @unchecked Sendable {
    public let width: Int
    public let height: Int
    private let bytesPerRow: Int
    private let data: Data

    public init?(cgImage: CGImage) {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        let bpr = w * 4
        var raw = Data(count: bpr * h)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        let ok: Bool = raw.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: bpr,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  )
            else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        self.width = w
        self.height = h
        self.bytesPerRow = bpr
        self.data = raw
    }

    /// 读取 (x, y) 处的像素颜色，原点为图像左上角
    public func colorAt(x: Int, y: Int) -> RGBAColor {
        guard width > 0, height > 0 else { return RGBAColor(r: 0, g: 0, b: 0) }
        let cx = min(max(x, 0), width - 1)
        let cy = min(max(y, 0), height - 1)
        let offset = cy * bytesPerRow + cx * 4
        return data.withUnsafeBytes { ptr in
            let p = ptr.bindMemory(to: UInt8.self)
            return RGBAColor(r: p[offset], g: p[offset + 1], b: p[offset + 2], a: p[offset + 3])
        }
    }
}
