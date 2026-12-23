import AppKit
import SnapPinCore

extension MenuBarIcon {
  var title: String {
    switch self {
    case .mask: return L10n.t("01A · Eye patches", zh: "01A · 歪头眼斑")
    case .tilt: return L10n.t("01B · Head tilt", zh: "01B · 歪头直立")
    case .peek: return L10n.t("04A · Peeking", zh: "04A · 探头张望")
    case .paws: return L10n.t("04B · Paws", zh: "04B · 抱爪侧倾")
    case .watch: return L10n.t("05A · On watch (default)", zh: "05A · 平视警戒（默认）")
    case .lookUp: return L10n.t("05B · Looking up", zh: "05B · 抬头望风")
    case .camera: return L10n.t("Camera viewfinder", zh: "取景框相机")
    }
  }

  func image(privateMode: Bool = false) -> NSImage {
    if privateMode || self == .camera {
      let symbol = privateMode ? "eye.slash.fill" : MenuBarIcon.camera.rawValue
      if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "PeekatShot") {
        image.isTemplate = true
        return image
      }
      return MenuBarIcon.watch.image()
    }
    // Each silhouette is drawn directly on an 18 pt canvas. Clear areas follow the menu bar background.
    let im = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      let c = NSGraphicsContext.current!.cgContext
      c.setFillColor(NSColor.black.cgColor)

      func cut(_ b: Bool) { c.setBlendMode(b ? .clear : .normal) }
      func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ a: CGFloat = 0) {
        c.saveGState()
        c.translateBy(x: x, y: y)
        c.rotate(by: a)
        c.fillEllipse(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        c.restoreGState()
      }
      func shape(_ coords: [CGFloat]) {
        c.beginPath()
        c.move(to: .init(x: coords[0], y: coords[1]))
        for i in stride(from: 2, to: coords.count, by: 6) {
          c.addCurve(
            to: .init(x: coords[i + 4], y: coords[i + 5]),
            control1: .init(x: coords[i], y: coords[i + 1]),
            control2: .init(x: coords[i + 2], y: coords[i + 3]))
        }
        c.fillPath()
      }
      func tilt(_ a: CGFloat) {
        c.translateBy(x: 9, y: 9)
        c.rotate(by: a)
        c.translateBy(x: -9, y: -9)
      }
      func face(_ a: CGFloat, _ style: Int) {
        c.saveGState()
        tilt(a)
        for x: CGFloat in [3.25, 14.75] { oval(x, 9.45, 2.85, 3.95) }
        shape([
          3, 10, 3, 13.75, 5.45, 15.7, 9, 15.7, 12.55, 15.7, 15, 13.75, 15, 10, 15, 7.4, 12.95,
          7.65, 11.25, 5.55, 10.05, 4.05, 7.95, 4.05, 6.75, 5.55, 5.05, 7.65, 3, 7.4, 3, 10,
        ])
        cut(true)
        shape([7.65, 6.75, 7.65, 7.65, 10.35, 7.65, 10.35, 6.75, 10.35, 5.3, 7.65, 5.3, 7.65, 6.75])
        for s: CGFloat in [-1, 1] {
          c.saveGState()
          c.translateBy(x: 9, y: 0)
          c.scaleBy(x: s, y: 1)
          if style == 1 {
            shape([
              1.05, 10, 1, 12.8, 4.85, 12.5, 5.15, 9.1, 5.28, 7.85, 3.4, 8.46, 2.5, 8.5, 1.68, 8.55,
              1.05, 9.12, 1.05, 10,
            ])
            cut(false)
            oval(2.82, 10.18, 1.48, 1.52)
          } else {
            oval(2.91, 10.15, 3.15, 2.8, -0.27)
          }
          c.restoreGState()
        }
        c.restoreGState()
      }
      func neck() {
        shape([
          5, 1.45, 6.35, 4.15, 6.1, 6, 5, 8, 7, 8, 11, 8, 13, 8, 11.9, 6, 11.65, 4.15, 13, 1.45, 11,
          1.45, 7, 1.45, 5, 1.45,
        ])
      }
      switch self {
      case .mask:
        c.translateBy(x: 0, y: -1)
        tilt(0.22)
        c.translateBy(x: -0.9, y: -0.9)
        c.scaleBy(x: 1.1, y: 1.1)
        face(0, 1)
      case .tilt:
        neck()
        face(0.27, 2)
      case .peek, .paws:
        if self == .peek {
          face(0.13, 1)
        } else {
          oval(9, 5, 5.25, 6.9)
          face(-0.18, 2)
        }
        for s: CGFloat in [-1, 1] {
          let x = 9 + s * (self == .peek ? 4.8 : 4.25)
          cut(true)
          oval(x, 3.35, 6.1, 5.45, s * 0.35)
          cut(false)
          oval(x, 3.35, 4.15, 3.25, s * 0.35)
        }
      case .watch:
        shape([
          3.35, 1.5, 5.35, 5.75, 3.2, 8.6, 3.45, 11.7, 3.65, 14.45, 6.65, 16.5, 10.3, 15.7, 12.45,
          15.2, 12.85, 13.3, 15.85, 12.45, 16.85, 11.95, 14.35, 9.95, 11.35, 9.55, 9.15, 9.25,
          10.35, 4.5, 12.05, 1.5, 9.55, 1.5, 6, 1.5, 3.35, 1.5,
        ])
        oval(3.95, 11.15, 3.35, 3.95)
        cut(true)
        oval(4.55, 11.15, 1.5, 2.3, 0.25)
        oval(10.15, 12.75, 4.55, 3.35, 0.3)
        cut(false)
        oval(10.72, 12.98, 1.6, 1.55)
      case .lookUp:
        shape([
          2.55, 1.55, 5.5, 5.25, 5.6, 7.25, 4.45, 9.35, 2.75, 12.55, 5.25, 15.5, 8.2, 15.85, 11.3,
          16.25, 12.15, 14, 15.45, 14.55, 16.9, 14.65, 15.95, 11.7, 12.2, 10.4, 9.75, 9.4, 10.8,
          4.05, 12.55, 1.55, 10, 1.55, 5, 1.55, 2.55, 1.55,
        ])
        oval(4.6, 11.3, 3.35, 3.7)
        cut(true)
        oval(5, 11.35, 1.8, 2.15, 0.35)
        oval(10.4, 13.05, 3.15, 2.55, 0.52)
        shape([
          8.1, 0, 10.65, 4, 7.75, 8.6, 11.8, 9.7, 12.2, 6, 13.3, 3, 14, 0, 11, 0, 9, 0, 8.1, 0,
        ])
      case .camera: return false
      }
      return true
    }
    im.isTemplate = true
    return im
  }
}
