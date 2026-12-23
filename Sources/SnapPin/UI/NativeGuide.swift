#if NATIVE_GUIDE
  import AppKit
  import SwiftUI
  import JavaScriptCore
  import SnapPinCore

  // Only the documentation build hosts these views. The actual canvas and its
  // toolbar are installed unchanged inside the center area of the window.
  @MainActor
  final class GuideModel: ObservableObject {
    @Published var current = "mosaic"
    @Published var note = ""
    @Published var detail = ""
    @Published var page = "capture"
    @Published var query = ""
    var pages = [String:GuidePage]()
    var activate: (String) -> Void = { _ in }
    var rows: [String: [String]] = [:]
    var history: [String: [[String]]] = [:]
    let groups = [
      ("选区", ["region", "size", "color"]),
      (
        "标注",
        [
          "rectangle", "ellipse", "arrow", "pen", "highlighter", "text", "stepNumber", "spotlight",
          "ruler", "eraser",
        ]
      ),
      ("隐私", ["mosaic", "mask"]),
      ("编辑", ["undo", "redo", "copy"]),
    ]
    init() {
      // Read the same bundled, project-owned catalog as the HTML guide.
      let ctx = JSContext()!
      let source = try! String(
        contentsOf: Bundle.main.url(forResource: "features", withExtension: "js")!, encoding: .utf8)
      ctx.evaluateScript(source)
      let data = ctx.evaluateScript("JSON.stringify(nativeCatalog())")!.toString()!
      pages = try! JSONDecoder().decode([String:GuidePage].self,from:Data(data.utf8))
      let changes = ctx.evaluateScript("changes")?.toDictionary() as? [String: [[String]]] ?? [:]
      let keys = [
        "rectangle", "arrow", "pen", "highlighter", "mosaic", "text", "stepNumber", "spotlight",
        "ruler", "eraser", "mask", "undo", "redo", "ai", "translate", "ocr", "qr", "scroll",
        "record", "beauty", "save", "pin", "cancel", "copy",
      ]
      for (page, ids) in [
        ("capture", keys),
        ("region", ["region", "snap", "lock", "reuse", "size", "color", "selection"]),
      ] {
        let entries = ctx.evaluateScript("pages." + page + ".actions")!.toArray() as! [[String]]
        precondition(entries.count == ids.count, "Update NativeGuide catalog mapping")
        for (key, row) in zip(ids, entries) {
          rows[key] = row
          history[key] = changes[page + "/" + row[0]]
        }
      }
      for (id,page) in pages {
        for (i,row) in page.rows.enumerated() {
          let key = id+"."+String(i)
          rows[key] = row
          let inherited = (id == "edit" || (id == "capture" && i>=30)) ? changes["capture/"+(i>=30 ? "马赛克 6":row[0])] : nil
          history[key] = changes[id+"/"+row[0]] ?? inherited
        }
      }
      rows["ellipse"] = rows["rectangle"]
      history["ellipse"] = history["rectangle"]
    }
    func title(_ key: String) -> String {
      if key.contains(".") { return rows[key]?[0] ?? key }
      switch key {
      case "rectangle": return "方框"
      case "ellipse": return "椭圆"
      case "region": return "重新框选"
      case "color": return "放大镜与取色"
      case "selection": return "移动与缩放"
      case "copy": return "成图预览"
      case "size": return "选区尺寸"
      case "mask": return "自动打码"
      default:
        return AnnotationTool(rawValue: key)?.label ?? rows[key]?[0].components(separatedBy: " ")
          .first ?? key
      }
    }
    func show(_ key: String) {
      note = ""
      detail = ""
      if let style = MosaicStyle(rawValue: key) {
        current = "mosaic"
        detail = style.label
      } else {
        current = key == "select" ? "selection" : key
      }
    }
  }

  private struct GuideInfo: View {
    @ObservedObject var model: GuideModel
    @State private var expanded = false
    var body: some View {
      let key = model.current
      let row = model.rows[key] ?? ["", "", ""]
      let page = model.pages[key.split(separator:".").count == 2 ? String(key.split(separator:".")[0]) : model.page]
      let history = model.history[key] ?? []
      let source = page?.file ?? "Capture/CaptureCanvasView"
      ScrollView {
        VStack(alignment: .leading, spacing: 13) {
          Text("当前工作区   /   原生演示").font(.caption.bold()).foregroundStyle(.secondary)
          Text(model.title(key)).font(.title.bold())
          if !model.detail.isEmpty { Text(model.detail).foregroundStyle(.teal).bold() }
          if !model.note.isEmpty {
            Text(model.note).foregroundStyle(.secondary).padding(9).background(
              .quaternary, in: RoundedRectangle(cornerRadius: 8))
          }
          Text(page?.goal ?? "").foregroundStyle(.secondary)
          Divider()
          Text("操作步骤").bold()
          Text(key == "selection" ? "拖动选区内部移动位置，拖动八个控制点改大小。方向键微调，按住 ⇧ 每次移动 10 点。右键可重新框选。" : row[1])
          Text("实现逻辑与限制").bold()
          Text(key == "selection" ? "工具栏随选区定位，底部空间不足时会自动避让。按 D 可输入精确像素尺寸。" : row[2])
          if key == "mosaic" {
            Text("试一试").bold()
            Text("在行程单的邮箱上拖出一个框。点选遮挡，再切换第二排样式或尺寸，观察原框的变化。")
          }
          Divider()
          DisclosureGroup("变更历史（\(max(1,history.count))）", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 9) {
              if history.isEmpty {
                  Text("当前工作区 · 首次归档").bold()
                  Text(row[0]+" · "+row[2])
                  Text("尚未核实更早版本的具体变化。").foregroundStyle(.secondary)
                }
              ForEach(history.indices, id: \.self) { i in
                let item = history[i]
                Text(item[0]).bold()
                if !item[1].isEmpty { Text(item[1]).strikethrough().foregroundStyle(.secondary) }
                Text(item[2])
                Text(item[3]).font(.caption).foregroundStyle(.secondary)
              }
            }.padding(.top, 8)
          }
          Divider()
          Text("Sources/SnapPin/"+source+".swift").font(.caption.monospaced()).foregroundStyle(.secondary)
          Text("示例环境 · 不读真实历史、不录屏、不联网。输出仅在手册内预览。").font(.caption).foregroundStyle(.secondary)
        }.lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading).padding(17)
      }.id(key).onChange(of: key) { expanded = false }
    }
  }

  @MainActor
  final class NativeGuide: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = GuideModel()
    var window: NSWindow!
    var canvas: CaptureCanvasView!
    private let sampleRect = CGRect(x: 123, y: 88, width: 734, height: 425)
    private var side: NSView!
    private var info: NSView!
    var stage = NSView()
    var hosted:NSView?
    var hostedSize = CGSize.zero
    var demoImage:CGImage!
    var pinned:PinWindowController?
    var previousPages = [String]()
    var sceneTimer:Timer?
    var recordAlert:NSAlert?
    var menuOwner = AppDelegate()
    var preview: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
      NSApp.setActivationPolicy(.regular)
      L10n.currentSetting = .zhHans
      AppSettings.shared.enableElementSnapping = false
      AppSettings.shared.enableWindowSnapping = true
      AppSettings.shared.hasConfiguredPrivacyRedaction = true
      if let url = Bundle.main.url(forResource: "PeekatIcon", withExtension: "png") {
        NSApp.applicationIconImage = NSImage(contentsOf: url)
      }
      let screen = NSScreen.main!
      let size = NSSize(
        width: min(1400, screen.visibleFrame.width - 10),
        height: min(804, screen.visibleFrame.height - 52))
      window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
        defer: false)
      window.title = "PeekatShot   ·   原生功能手册"
      window.contentMinSize = NSSize(width: 980, height: 560)
      window.isReleasedWhenClosed = false
      window.acceptsMouseMovedEvents = true
      side = NSHostingView(rootView: GuideList(model: model))
      info = NSHostingView(rootView: GuideInfo(model: model))
      let root = window.contentView!
      root.wantsLayer = true
      root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
      for child in [side!, stage, info!] { root.addSubview(child) }
      let sizeOfCanvas = CGSize(width: 980, height: 720)
      let frame = CGRect(origin: .zero, size: sizeOfCanvas)
      let image = Self.sample()
      let capture = DisplayCapture(
        screen: screen, displayID: 0, screenFrame: frame, scaleFactor: 2, cgImage: image,
        nsImage: NSImage(cgImage: image, size: sizeOfCanvas),
        pixelBuffer: PixelBuffer(cgImage: image))
      let example = DetectedWindowInfo(
        windowID: 1, ownerPID: 0, ownerName: "周末行程", title: "湖区徒步", quartzRect: sampleRect, layer: 0
      )
      canvas = CaptureCanvasView(
        frame: frame, capture: capture,
        detector: WindowDetector(windows: [example], primaryScreenHeight: frame.height),
        mode: .standard)
      stage.addSubview(canvas)
      window.delegate = self
      Book.host = self
      demoImage = image.cropping(to:CGRect(x:246,y:176,width:1468,height:850))!
      setupBook()
      layout()
      model.activate = { [weak self] in self?.activate($0) }
      canvas.guideEvent = { [weak self] in self?.model.show($0) }
      canvas.onComplete = { [weak self] in self?.complete($0) }
      canvas.onQuickOCR = { image in Book.open("ocr", image) }
      window.center()
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      activate("mosaic")
      if !CommandLine.arguments.contains("--verify") { showPage("beauty") }
      if CommandLine.arguments.contains("--verify") {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.verify() }
      }
    }
    private func layout() {
      let bounds = window.contentView!.bounds
      let left: CGFloat = bounds.width < 1120 ? 162 : 185
      let right: CGFloat = min(285, max(221, bounds.width * 0.185))
      side.frame = CGRect(x: 0, y: 0, width: left, height: bounds.height)
      info.frame = CGRect(x: bounds.width - right, y: 0, width: right, height: bounds.height)
      stage.frame = CGRect(x: left, y: 0, width: bounds.width - left - right, height: bounds.height)
      stage.wantsLayer = true
      stage.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1).cgColor
      layoutHosted()
      let scale = min(stage.bounds.width / 980, stage.bounds.height / 720)
      let w = 980 * scale
      let h = 720 * scale
      canvas.frame = CGRect(
        x: (stage.bounds.width - w) / 2, y: (stage.bounds.height - h) / 2, width: w, height: h)
      canvas.bounds = CGRect(x: 0, y: 0, width: 980, height: 720)
    }
    func windowDidResize(_ notification: Notification) { layout() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func activate(_ key: String) {
      window.makeFirstResponder(canvas)
      if let tool = AnnotationTool(rawValue: key) {
        canvas.guideSelect(tool, in: sampleRect)
        return
      }
      switch key {
      case "region", "color": canvas.resetToIdleHover()
      case "size", "mask":
        canvas.guideSelect(.select, in: sampleRect)
        if key == "size" { canvas.guideSize() } else { canvas.guideMask() }
      case "undo", "redo", "copy":
        if canvas.isChoosingRegion {
          model.show(key)
          model.note = "请先拖动框选行程单。"
          return
        }
        let copy = key == "copy"
        let e = NSEvent.keyEvent(
          with: .keyDown, location: .zero,
          modifierFlags: key == "redo" ? [.command, .shift] : .command, timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: copy ? "c" : "z",
          charactersIgnoringModifiers: copy ? "c" : "z", isARepeat: false, keyCode: copy ? 8 : 6)!
        canvas.keyDown(with: e)
        return
      default: break
      }
      model.show(key)
    }
    func complete(_ action: CaptureCompletionAction) {
      let key: String
      switch action {
      case .cancel:
        activate("region")
        return
      case .copyColor(let value):
        model.show("color")
        model.note = value
        return
      case .pin(let image,_):Book.pin(image);return
      case .copy(let image), .save(let image):
        switch action {
        case .save: key = "save"
        case .pin: key = "pin"
        default: key = "copy"
        }
        model.show(key)
        let size = CGSize(width: image.width / 2, height: image.height / 2)
        let panel = NSPanel(
          contentRect: NSRect(origin: .zero, size: size),
          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "成图预览  ·  \(image.width) × \(image.height) px  ·  仅在内存中"
        let view = NSImageView(frame: NSRect(origin: .zero, size: size))
        view.image = NSImage(cgImage: image, size: size)
        view.imageScaling = .scaleProportionallyUpOrDown
        panel.contentView = view
        preview?.close()
        preview = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        return
      case .ocr(let img): Book.open("ocr",img)
      case .translate(let img,_): Book.open("translate",img)
      case .askAI(let img): Book.open("ai",img)
      case .qrCode(let img): Book.open("qr",img)
      case .beautify(let img): Book.open("beauty",img)
      case .scrollCapture: Book.open("scroll")
      case .recordRegion: Book.open("record")
      case .selectedRegion:return
      }
    }

    private static func sample() -> CGImage {
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1960, pixelsHigh: 1440, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
      let c = NSGraphicsContext.current!.cgContext
      c.scaleBy(x: 2, y: 2)
      func ink(_ hex: Int) -> NSColor {
        NSColor(
          srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
          blue: CGFloat(hex & 255) / 255, alpha: 1)
      }
      func box(
        _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Int, _ r: CGFloat = 0
      ) {
        ink(color).setFill()
        NSBezierPath(
          roundedRect: NSRect(x: x, y: 720 - y - h, width: w, height: h), xRadius: r, yRadius: r
        ).fill()
      }
      func label(
        _ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: Int,
        _ weight: NSFont.Weight = .regular
      ) {
        (s as NSString).draw(
          at: CGPoint(x: x, y: 720 - y - size * 1.3),
          withAttributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: ink(color),
          ])
      }
      NSGradient(starting: ink(0x92b6b0), ending: ink(0xdde8df))!.draw(
        in: CGRect(x: 0, y: 0, width: 980, height: 720), angle: 70)
      box(123, 88, 734, 425, 0xfffcf5, 13)
      box(139, 104, 273, 393, 0xb7dcd2, 9)
      ink(0xffedc1).setFill()
      NSBezierPath(ovalIn: NSRect(x: 277, y: 472, width: 90, height: 90)).fill()
      for (i, color) in [0x82b7ab, 0x498d88, 0x286566].enumerated() {
        ink(color).setFill()
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 139, y: 359))
        for x in 139...412 {
          let delta = sin(Double(x) / 63 + Double(i) * 2.4) * 36 + cos(Double(x) / 28) * 10
          path.line(to: CGPoint(x: Double(x), y: 469 - Double(i) * 36 + delta))
        }
        path.line(to: CGPoint(x: 412, y: 359))
        path.close()
        path.fill()
      }
      box(139, 343, 273, 143, 0x83c1ba)
      box(139, 461, 273, 36, 0x83c1ba, 9)
      for i in 0..<36 {
        box(
          CGFloat(148 + i * 51 % 220), CGFloat(350 + i * 31 % 134), CGFloat(8 + i % 24), 1, 0xc3e3d9
        )
      }
      label("LAKE DISTRICT", 160, 126, 13, 0x205856, .bold)
      label("WEEKEND    /    02", 451, 133, 13, 0x32766c, .bold)
      label("湖区徒步计划", 449, 161, 35, 0x153f39, .bold)
      label("周六  ·  轻徒步  ·  全程 8.5 公里", 451, 223, 15, 0x536a64)
      for (i, row) in ["09:30     湖畔集合，领取路线图", "11:00     沿松林小径前往观景台", "14:00     返回码头，乘船游湖"]
        .enumerated()
      {
        label(row, 451, 270 + CGFloat(i) * 35, 17, 0x264941, .medium)
      }
      box(451, 389, 362, 1, 0xd9e3da)
      label("联系邮箱", 451, 407, 13, 0x648379)
      label("hello@example.com", 451, 433, 21, 0x194e47, .semibold)
      NSGraphicsContext.restoreGraphicsState()
      return rep.cgImage!
    }

    private func verify() {
      let root = window.contentView!
      func drag(_ from: CGPoint, _ to: CGPoint) {
        var events: [(NSEvent.EventType, CGPoint)] = [(.leftMouseDown, from)]
        if from != to { events.append((.leftMouseDragged, to)) }
        events.append((.leftMouseUp, to))
        for (type, point) in events {
          let event = NSEvent.mouseEvent(
            with: type, location: canvas.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
          switch type {
          case .leftMouseDown: canvas.mouseDown(with: event)
          case .leftMouseDragged: canvas.mouseDragged(with: event)
          default: canvas.mouseUp(with: event)
          }
        }
      }
      func click(_ title: String, inPopover: Bool = false) {
        func find(_ v: NSView) -> NSButton? {
          if let b = v as? NSButton, b.accessibilityLabel() == title { return b }
          for sub in v.subviews { if let found = find(sub) { return found } }
          return nil
        }
        let views = inPopover ? NSApp.windows.filter(\.isVisible).compactMap(\.contentView) : [canvas!]
        guard let button = views.lazy.compactMap(find).first, let host = button.window?.contentView else {
          fatalError("Missing button: " + title)
        }
        host.layoutSubtreeIfNeeded()
        let center = button.convert(CGPoint(x:button.bounds.midX,y:button.bounds.midY),to:host)
        let hit = host.hitTest(center)
        precondition(hit === button || hit?.isDescendant(of:button) == true, "Unreachable: "+title)
        button.performClick(nil)
      }
      activate("region")
      drag(sampleRect.origin, CGPoint(x: 857, y: 513))
      click("箭头")
      drag(CGPoint(x: 350, y: 150), CGPoint(x: 450, y: 180))
      precondition(canvas.guideItems.last?.tool == .arrow)
      click("马赛克")
      click("磨砂")
      drag(CGPoint(x: 443, y: 426), CGPoint(x: 675, y: 470))
      precondition(canvas.guideItems.last?.mosaicStyle == .blur && model.current == "mosaic")
      precondition(model.history["mosaic"]?.isEmpty == false)
      precondition(model.rows["mosaic"]?[0].contains("马赛克") == true)
      activate("undo")
      precondition(canvas.guideItems.count == 1)
      activate("redo")
      precondition(canvas.guideItems.count == 2)
      drag(CGPoint(x: 550, y: 448), CGPoint(x: 550, y: 448))
      click("猫猫")
      precondition(canvas.guideItems.last?.mosaicStyle == .cat)
      click("更多贴纸")
      click("草莓", inPopover: true)
      precondition(canvas.guideItems.last?.mosaicStyle == .strawberry)
      click("马赛克尺寸 1 档")
      precondition(canvas.guideItems.last?.mosaicPatternSize == 8)
      let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
      root.cacheDisplay(in: root.bounds, to: rep)
      try! rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: CommandLine.arguments.last!))
      activate("copy")
      precondition(preview?.isVisible == true)
      preview?.close()
      activate("size")
      precondition(model.current == "size")
      canvas.handleEscapeKey()
      print("PASS size, history, native selection, arrow, frosted and sticker mosaics, sticker picker, resize, undo/redo, output preview")
      verifyPages(0)
    }
  }
#endif
