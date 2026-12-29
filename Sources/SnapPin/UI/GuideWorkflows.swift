#if NATIVE_GUIDE
  import AppKit
  import SwiftUI
  import SnapPinCore

  /// The native button keeps its original label, environment and action.
  /// An invisible background supplies its current position to the demo pointer.
  struct TourButton<Label: View>: View {
    let key: String
    let action: () -> Void
    let label: Label
    @Environment(\.isEnabled) var enabled
    init(_ key: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
      self.key = key
      self.action = action
      self.label = label()
    }
    init(_ key: String, _ title: String, action: @escaping () -> Void) where Label == Text {
      self.init(key, action: action) { Text(title) }
    }
    var body: some View {
      Button(action: action) { label }.background(
        TourAnchor(key: key, action: enabled ? action : nil))
    }
  }
  struct TourAnchor: NSViewRepresentable {
    let key: String
    let action: (() -> Void)?
    final class Anchor: NSView {
      var key = ""
      var action: (() -> Void)?
      override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
      view.key = key
      view.action = action
    }
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.action = nil }
  }

  extension GuidePlayer {
    func anchor(_ key: String, at index: Int = 0, in root: NSView? = nil) -> TourAnchor.Anchor? {
      var list = [TourAnchor.Anchor]()
      func collect(_ view: NSView) {
        if let v = view as? TourAnchor.Anchor, v.key == key, v.action != nil,
          !v.isHiddenOrHasHiddenAncestor, !v.visibleRect.isEmpty
        {
          list.append(v)
        }
        for child in view.subviews { collect(child) }
      }
      let container = root ?? target
      container.layoutSubtreeIfNeeded()
      collect(container)
      list.sort {
        let a = $0.convert($0.bounds, to: nil)
        let b = $1.convert($1.bounds, to: nil)
        return abs(a.midY - b.midY) < 5 ? a.midX < b.midX : a.midY > b.midY
      }
      return list.indices.contains(index) ? list[index] : nil
    }
    func tap(_ key: String, _ text: String, at index: Int = 0) async throws {
      say(text)
      Book.hit(key)
      for _ in 0..<20 {
        if let v = anchor(key, at: index) {
          try await point(v)
          guard let action = v.action else { continue }
          try await pulse(action)
          return
        }
        try await Task.sleep(nanoseconds: 25_000_000)
      }
      throw TourError.missingControl(key)
    }
  }
#endif

#if NATIVE_GUIDE
  extension GuidePlayer {
    // Keep the selected tour stable when its real buttons open another page.
    func visit(_ page: String, _ image: CGImage? = nil) {
      clearResult()
      host.showPage(page, image, remember: false, playback: true)
      host.stage.addSubview(cursor, positioned: .above, relativeTo: nil)
      cursor.frame = host.stage.bounds
      host.window.contentView?.layoutSubtreeIfNeeded()
    }
    func settle() async throws {
      try await Task.sleep(nanoseconds: testing ? 110_000_000 : 230_000_000)
      try await wait(0.2)
    }
    func perform(_ action: () -> Void) {
      routing = true
      defer { routing = false }
      action()
    }
    func follow(_ page: String) async throws {
      try Task.checkCancellation()
      guard let (next, image) = pending, next == page else {
        throw TourError.missingControl("destination " + page)
      }
      pending = nil
      visit(next, image)
      try await settle()
      guard model.page == page, target.window === host.window else {
        throw TourError.missingControl("mount " + page)
      }
    }
    func link(_ key: String, _ page: String, _ text: String) async throws {
      try await tap(key, text)
      try await follow(page)
    }
    func moreTool(_ bar: CaptureToolbarView, _ selector: String, _ text: String) async throws {
      guard let button = bar.tourActions["more"] else { throw TourError.missingControl(text) }
      try await menuItem(bar.tourMoreMenu(), selector, in: button, text)
    }
    func command(_ key: String, _ text: String) async throws {
      let bar = (host.hosted as? PinAnnotationEditorView)?.toolbarView ?? host.canvas.toolbarView
      if let bar, key == "qr" || key == "beauty" {
        try await moreTool(bar, key == "qr" ? "handleMoreQRCode" : "handleMoreBeautify", text)
      } else {
        try await press(bar?.tourActions[key], text)
      }
      try await follow(key)
    }
    func drawing(_ index: Int) async throws {
      try await drawingTour(model.page, choice: index)
    }
    func freshSheet(_ id: String = "capture") async throws {
      if model.page != id {
        visit(id)
        try await settle()
      }
      if id == "capture" {
        host.canvas.resetToIdleHover()
        host.activate("select")
      } else {
        (host.hosted as? PinAnnotationEditorView)?.tourClear()
      }
      try await wait(0.5)
    }
    func recordingPreview(_ format: String) async throws {
      let size = CGSize(width: 734, height: 425)
      let background = NSImage(cgImage: host.demoImage, size: size)
      let view = NSImageView()
      view.imageScaling = .scaleProportionallyUpOrDown
      showResult(view, size)
      say(format + " 动效示例 · 未录屏或写入文件")
      try await animate(1.3) { progress in
        view.image = NSImage(size: size, flipped: true) { bounds in
          background.draw(
            in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil
          )
          let rect = NSBezierPath(
            rect: CGRect(x: 315, y: 173, width: 312 * progress, height: 70 * progress))
          rect.lineWidth = 4
          NSColor.systemRed.setStroke()
          rect.stroke()
          return true
        }
        view.needsDisplay = true
      }
      try await wait(0.6)
    }
    func output(_ text: String) throws {
      guard let image = outputImage else { throw TourError.missingControl(text) }
      outputImage = nil
      let view = NSImageView()
      let size = CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
      view.image = NSImage(cgImage: image, size: size)
      view.imageScaling = .scaleProportionallyUpOrDown
      showResult(view, size)
      say(text)
    }
    func key(_ chars: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = []) {
      guard
        let e = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: mods,
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.window.windowNumber,
          context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false,
          keyCode: code)
      else { return }
      host.canvas.keyDown(with: e)
    }
    func maskTour() async throws {
      try await freshSheet()
      let settings = AppSettings.shared
      let old = settings.enabledSensitiveCategories
      settings.enabledSensitiveCategories.insert(.email)
      defer { settings.enabledSensitiveCategories = old }
      try await press(host.canvas.toolbarView.tourButton(.mosaic), "选择马赛克，展开第二排工具")
      try await press(host.canvas.toolbarView.tourActions["mask"], "点眼睛图标，自动检查图片里的邮箱")
      // First use of Vision on a clean macOS runner may take longer than six seconds.
      let deadline = ContinuousClock.now.advanced(by: .seconds(testing ? 60 : 15))
      while host.canvas.tourScanning && ContinuousClock.now < deadline {
        try await Task.sleep(nanoseconds: 60_000_000)
      }
      guard !host.canvas.tourScanning else { throw TourError.missingControl("privacy scan") }
      if host.canvas.guideItems.isEmpty {
        say("没有命中时手动补框，避免漏掉邮箱", 10)
        try await wait(1.2)
        try await press(host.canvas.toolbarView.tourButton(.mosaic), "选择马赛克")
        try await stroke("完整盖住邮箱", [(441, 424), (690, 469)])
      } else {
        say("按 Tab 复核检测到的文字", 47)
        key("\t", 48)
        try await move(CGPoint(x: 570, y: 448), in: host.canvas)
      }
      try await wait(1.2)
      key("p", 35)
      say("按 P 隐藏工具栏，检查最终画面", 48)
      guard host.canvas.tourPreview else { throw TourError.missingControl("redaction preview") }
    }
    func toolbarFlow(_ id: String) async throws {
      try await freshSheet(id)
      switch (id, chosen) {
      case ("capture", 12): try await maskTour()
      case ("capture", 13):
        try await command("ocr", "点 OCR，提取行程文字")
        try await pageTour("ocr")
        try await link("ocr.9", "translate", "把编辑后的文字送入翻译卡片")
        try await pageTour("translate")
      case ("capture", 14):
        try await command("ai", "点 AI，带着当前截图提问")
        try await pageTour("ai")
        try await wait(1.5)
        try await freshSheet()
        try await command("qr", "在更多工具里选识别二维码")
        try await pageTour("qr")
      case ("capture", 15):
        try await command("scroll", "点卷轴，截取超出一屏的内容")
        try await pageTour("scroll")
        try await freshSheet()
        try await command("record", "点摄像机，查看录屏控制条")
        try await pageTour("record")
      case ("capture", 16), ("edit", 12):
        try await command("beauty", "在更多工具里选截图美化")
        try await pageTour("beauty")
        try await link("beauty.10", "export", "点保存，按成品尺寸设置导出参数")
        try await pageTour("export")
      case ("capture", 17), ("edit", 13):
        try await drawing(1)
        try await command("pin", "点图钉，把标注好的图片置顶")
        try await wait(1.9)
        if id == "capture" {
          visit("capture")
          try await settle()
          try await press(host.canvas.toolbarView.tourActions["copy"], "点绿色对勾，查看合成后的截图")
          try output("复制完成后的成图 · 仅在手册内预览")
        }
      default: throw TourError.missingControl(id)
      }
    }
    func shortcut(_ index: Int, _ to: String, _ text: String) async throws {
      guard let card = target as? QuickAccessCardView else {
        throw TourError.missingControl("quick")
      }
      try await press(card.tourButtons[index], text)
      try await follow(to)
    }
    func quickFlow() async throws {
      switch chosen {
      case 0:
        try await shortcut(1, "edit", "点铅笔，打开标注编辑器")
        try await drawing(0)
      case 1:
        try await shortcut(3, "ocr", "点 OCR，查看这张图里的文字")
        try await pageTour("ocr")
      case 2:
        try await shortcut(2, "translate", "点翻译，对照原文和译文")
        try await pageTour("translate")
      default:
        try await shortcut(0, "pin", "点图钉，把图片留在桌面上")
        try await wait(1.6)
        visit("quick")
        try await settle()
        try await shortcut(4, "export", "点保存，设置文件体积和尺寸")
        try await pageTour("export")
      }
    }
    func menuItem(_ menu: NSMenu, _ selector: String, in view: NSView, _ text: String) async throws
    {
      guard
        let item = menu.items.first(where: {
          (($0.representedObject as? String) ?? $0.action.map(NSStringFromSelector)) == selector
        })
      else { throw TourError.missingControl(selector) }
      say(text)
      if view.window === host.window { try await point(view) }
      if !testing && NSApp.isActive {
        // Dismiss only this training popup. A manual choice always wins.
        let timer = Timer(
          timeInterval: 1.65, target: menu, selector: #selector(NSMenu.cancelTracking),
          userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        let handled = menu.popUp(
          positioning: item, at: CGPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
        timer.invalidate()
        try Task.checkCancellation()
        if handled {
          stop()
          throw CancellationError()
        }
      }
      try await pulse {
        self.perform {
          if item.target is CaptureToolbarView || (self.host.pinned != nil && view.window === self.host.pinned?.window) {
            menu.performActionForItem(at: menu.index(of: item))
          } else {
            self.host.menuAction(item)
          }
        }
      }
    }
    func menuFlow(_ id: String) async throws {
      guard let b = target as? NSPopUpButton, let m = b.menu else {
        throw TourError.missingControl(id)
      }
      let entries = [
        ("actionStartCapture", "region", "开始截屏"), ("actionShowHistory", "history", "截图历史"),
        ("actionShowSettings", "general", "偏好设置"),
      ]
      let (selector, dest, title) = entries[chosen]
      try await menuItem(m, selector, in: b, "打开菜单，选择「" + title + "」")
      try await follow(dest)
      try await pageTour(dest)
    }
    func pinFlow() async throws {
      guard let pin = host.pinned, let view = pin.window?.contentView else {
        throw TourError.missingControl("pin")
      }
      let m = pin.makeContextMenu()
      cursor.isHidden = true
      defer { cursor.isHidden = false }
      switch chosen {
      case 0:
        try await menuItem(m, "menuFlipH", in: view, "右键选择水平翻转，对照方向")
        try await wait(1.2)
        pin.flipHorizontal()
        say("不透明度调到 40%，再恢复", 10)
        try await animate(1.2) { pin.setOpacity(1 - 0.6 * $0) }
        try await wait(0.7)
        try await animate(1.2) { pin.setOpacity(0.4 + 0.6 * $0) }
      case 1:
        let settings = AppSettings.shared
        let previous = settings.pinDoubleClickAction
        defer { settings.pinDoubleClickAction = previous }
        settings.pinDoubleClickAction = .toggleThumbnail
        say("双击动作为折叠时，双击贴图可暂时收小", 14)
        pin.handleDoubleClick()
        try await wait(1)
        pin.handleDoubleClick()
        say("展开后滚动鼠标，调整参考图大小", 9)
        pin.adjustZoom(delta: 1)
        try await wait(1)
        pin.adjustZoom(delta: -1)
      case 5:
        guard let panel = pin.window else { throw TourError.missingControl("贴图浮窗") }
        cursor.isHidden = false
        func pinPoint(_ offset: CGPoint) -> CGPoint {
          CGPoint(x: view.bounds.midX + offset.x, y: view.bounds.midY + offset.y)
        }
        func stagePoint(_ point: CGPoint) -> CGPoint {
          let screenPoint = panel.convertPoint(toScreen: view.convert(point, to: nil))
          return host.stage.convert(host.window.convertPoint(fromScreen: screenPoint), from: nil)
        }
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
          guard let event = NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
          else { throw TourError.missingControl("贴图拖拽") }
          return event
        }
        func gesture(from start: CGPoint, to end: CGPoint) throws {
          view.mouseDown(with: try mouse(.leftMouseDown, at: start))
          view.mouseDragged(with: try mouse(.leftMouseDragged, at: end))
          view.mouseUp(with: try mouse(.leftMouseUp, at: end))
        }
        let initial = pin.geometry
        let corner = CGPoint(x: initial.imageRect.maxX + 8, y: initial.imageRect.maxY + 8)
        let start = pinPoint(initial.screen(corner))
        let quarter: CGFloat = -.pi / 4
        let end = pinPoint(initial.screen(corner.applying(CGAffineTransform(rotationAngle: quarter))))
        say("在右上角外侧拖动，贴图随鼠标旋转", 11)
        try await move(stagePoint(start), in: host.stage)
        try gesture(from: start, to: end)
        let rotated = pin.geometry
        guard abs(rotated.angle - initial.angle - quarter) < 0.02, rotated.size == initial.size else {
          throw TourError.missingControl("贴图旋转结果")
        }
        try await wait(0.55)
        let edge = CGPoint(x: rotated.imageRect.maxX - 5, y: rotated.imageRect.maxY - 5)
        let larger = CGPoint(x: edge.x + rotated.size.width * 0.2, y: edge.y + rotated.size.height * 0.2)
        let resizeStart = pinPoint(rotated.screen(edge))
        say("回到角内拖动，按当前角度等比缩放", 9)
        try await move(stagePoint(resizeStart), in: host.stage)
        try gesture(from: resizeStart, to: pinPoint(rotated.screen(larger)))
        let resized = pin.geometry
        guard resized.size.width > rotated.size.width, resized.angle == rotated.angle,
              abs(resized.size.width / resized.size.height - rotated.size.width / rotated.size.height) < 0.02
        else { throw TourError.missingControl("旋转后的等比缩放结果") }
        try await wait(1)
      case 6:
        pin.prepareTourText()
        try await menuItem(m, "menuToggleTextSelect", in: view, "开启划词，在原图上选择文字")
        for _ in 0..<50 where !pin.tourTextReady {
          if testing { try await Task.sleep(for: .milliseconds(100)) }
          else { try await wait(0.1) }
        }
        guard pin.tourTextReady, let panel = pin.window,
          let select = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, characters: "a", charactersIgnoringModifiers: "a",
            isARepeat: false, keyCode: 0)
        else { throw TourError.missingControl("贴图文字图层") }
        view.keyDown(with: select)
        let splitButton = pin.tourSplitButton
        guard let splitButton, splitButton.window != nil else { throw TourError.missingControl("拆词") }
        say("选区工具条出现后点「拆词」", 19)
        try await pulse { splitButton.performClick(nil) }
        guard let splitView = pin.tourSplitView else { throw TourError.missingControl("拆词面板") }
        splitView.layoutSubtreeIfNeeded()
        say("按词或按字点选，预览后复制或翻译", 19)
        try await wait(1.8)
        guard let close = anchor("pin.23", in: splitView)?.action else {
          throw TourError.missingControl("拆词面板的关闭入口")
        }
        say("点拆词面板右上角的「关闭」", 23)
        try await pulse(close)
        guard pin.tourSplitView == nil, pin.tourTextReady else { throw TourError.missingControl("返回原图选区") }
        pin.setTextSelectionMode(false)
        say("退出划词后可继续拖动贴图", 22)
      case 7:
        pin.refreshActions()
        guard let close = pin.tourCloseButton, let toolbar = close.window, let panel = pin.window else {
          throw TourError.missingControl("关闭贴图")
        }
        cursor.isHidden = false
        let center = close.convert(CGPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil)
        let point = host.window.convertPoint(fromScreen: toolbar.convertPoint(toScreen: center))
        say("点工具条右端的「关闭贴图」", 18)
        try await move(host.stage.convert(point, from: nil), in: host.stage)
        try await pulse { close.performClick(nil) }
        guard !panel.isVisible else { throw TourError.missingControl("贴图关闭结果") }
        try await follow("menu")
      default:
        let (sel, page, title) = [
          ("menuAnnotate", "edit", "二次标注"), ("menuTable", "table", "识别为表格"),
          ("menuBeautify", "beauty", "截图美化"),
        ][chosen - 2]
        try await menuItem(m, sel, in: view, "右键选择「" + title + "」")
        try await follow(page)
        cursor.isHidden = false
        if page == "edit" { try await drawing(3) } else { try await pageTour(page) }
      }
    }
  }
#endif

#if NATIVE_GUIDE
  extension GuidePlayer {
    func workflow(_ id: String) async throws -> Bool {
      let s = AppSettings.shared
      switch (id, chosen) {
      case ("capture", _), ("edit", _): try await toolbarFlow(id)
      case ("menu", _): try await menuFlow(id)
      case ("quick", _): try await quickFlow()
      case ("pin", _): try await pinFlow()
      case ("history", 1...3):
        notify("history", 1)
        try await settle()
        if chosen == 1 {
          try await link("history.1", "edit", "点继续编辑，给这张历史截图加标记")
          try await drawing(2)
        } else if chosen == 2 {
          try await link("history.2", "pin", "把历史图片重新置顶")
        } else {
          try await link("history.6", "beauty", "点美化，设置外观")
          try await pageTour("beauty")
          try await link("beauty.10", "export", "另存为一份新图片")
        }
      case ("history", 4):
        try await tap("history.22", "切换到列表浏览")
        try await tap("history.22", "回到多列缩略图网格")
        try await tap("history.23", "展开当前截图")
        try await tap("history.26", "放大并查看细节")
        try await tap("history.25", "恢复整图预览")
        try await tap("history.23", "返回历史浏览")
        try await tap("history.21", "查看截图目录入口")
      case ("region", 2):
        let settings = AppSettings.shared
        let previous = settings.enableElementSnapping
        defer { settings.enableElementSnapping = previous }
        settings.enableElementSnapping = true
        host.canvas.resetToIdleHover()
        let point = CGPoint(x: 560, y: 281)
        say("悬停到行程文字，检查整张浅色卡片的边缘", 1)
        try await move(point, in: host.canvas)
        host.canvas.beginHover(atScreenPoint: CGPoint(x: point.x, y: host.canvas.bounds.height - point.y))
        try await wait(0.8)
        try await stroke("单击选中卡片，保留文字周围的留白", [(point.x, point.y)])
        let rect = host.canvas.tourRect
        guard abs(rect.minX - 430) <= 2, abs(rect.minY - 253) <= 2,
              abs(rect.width - 404) <= 3, abs(rect.height - 120) <= 3 else {
          throw TourError.missingControl("色块范围 " + String(describing: rect))
        }
        Book.hit("region.1")
      case ("region", 1):
        host.canvas.resetToIdleHover()
        try await move(CGPoint(x: 290, y: 376), in: host.canvas)
        guard
          let e = NSEvent.mouseEvent(
            with: .mouseMoved, location: host.canvas.convert(CGPoint(x: 290, y: 376), to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: host.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0,
            pressure: 0)
        else { throw TourError.missingControl(id) }
        host.canvas.mouseMoved(with: e)
        say("把指针移到湖面，放大查看像素", 5)
        try await wait(1)
        key("c", 8)
        caption = "按 C 取色 · " + model.note
        try await wait(1.3)
        key("a", 0, .command)
        say("按 ⌘A 选取整个屏幕", 7)
      case ("beauty", 2):
        try await pageTour("beauty")
        try await link("beauty.10", "export", "点保存，打开导出设置")
        try await pageTour("export")
      case ("ocr", 1):
        try await tap("ocr.0", "收起原图，展开文字区")
        try await wait(0.55)
        try await tap("ocr.0", "恢复原图，检查识别结果")
        try await link("ocr.8", "table", "把识别结果转为表格")
        try await pageTour("table")
      case ("ocr", 2):
        try await pageTour("ocr")
        try await link("ocr.9", "translate", "点一键翻译，查看示例译文")
      case ("translate", 1):
        apply?(0)
        try await tap("translate.9", "合并原文中多余的换行")
        try await tap("translate.3", "按整理后的内容重译，查看本地示例")
      case ("ai", 1):
        apply?(0)
        try await settle()
        try await tap("ai.12", "移除附件，改为纯文字输入")
        try await tap("ai.0", "展开会话侧栏，查看之前的问答")
        try await wait(0.8)
        try await tap("ai.0", "收起侧栏，回到当前对话")
      case ("collage", 1):
        let c = CollageController.shared
        let old = c.entries
        restore = { c.entries = old }
        try await tap("collage.5", "追加一张示例截图")
        try await tap("collage.8", "点复制拼图，检查最终合成结果")
        try output("合并后的图片 · 未写入系统剪贴板")
      case ("general", 1):
        let old = (s.defaultSaveFormat, s.jpegQuality)
        restore = {
          s.defaultSaveFormat = old.0
          s.jpegQuality = old.1
        }
        notify("general", 1)
        try await settle()
        guard let picker = anchor("format") else { throw TourError.missingControl("format") }
        say("选择 JPEG，展开压缩质量设置", 8)
        try await move(CGPoint(x: picker.bounds.width * 0.9, y: picker.bounds.midY), in: picker)
        try await pulse { s.defaultSaveFormat = .jpeg }
        try await settle()
        guard let slider = anchor("quality") else { throw TourError.missingControl("quality") }
        say("拖动质量滑块，减小文件体积", 9)
        let start = s.jpegQuality
        let finish = start > 0.75 ? 0.65 : 0.9
        let pos: (CGFloat) -> CGPoint = { value in
          slider.convert(
            CGPoint(x: 8 + (slider.bounds.width - 16) * (value - 0.5) * 2, y: slider.bounds.midY),
            to: self.host.stage)
        }
        try await move(pos(start), in: host.stage)
        cursor.pressed = true
        try await animate(1) { t in
          let value = start + (finish - start) * t
          self.cursor.tip = pos(value)
          s.jpegQuality = (value * 20).rounded() / 20
        }
        cursor.pressed = false
        try await wait(1)
        visit("export")
        say("保存时默认使用 JPEG", 7)
      case ("general", 2): try await link("general.2", "update", "检查更新，查看示例版本提示")
      case ("prefs", 1):
        let old = s.defaultColorFormat
        restore = { s.defaultColorFormat = old }
        try await mark(0.74, 0.56, 3, "切换颜色格式，改变取色后的表示方式") {
          s.defaultColorFormat = ColorFormat.allCases.first(where: { $0 != old }) ?? old
        }
        try await link("prefs.5", "rules", "打开打码规则，选择要检测的内容")
      case ("pinprefs", 1):
        let old = s.pinDoubleClickAction
        restore = { s.pinDoubleClickAction = old }
        try await mark(0.84, 0.28, 1, "将双击设为折叠或展开缩略图") { s.pinDoubleClickAction = .toggleThumbnail }
        visit("pin")
        try await settle()
        say("双击贴图，折叠到角落", 14)
        host.pinned?.toggleThumbnailMode()
        try await wait(1.4)
        host.pinned?.toggleThumbnailMode()
        say("再次双击，恢复完整尺寸", 14)
      case ("providers", 1):
        let old = (s.translationSlots, s.aiVisionProviderID)
        restore = {
          s.translationSlots = old.0
          s.aiVisionProviderID = old.1
        }
        s.translationSlots = []
        s.aiVisionProviderID = nil
        try await settle()
        NotificationCenter.default.post(name: .init("GuideScroll.models"), object: nil)
        try await settle()
        try await tap("providers.7", "点测试连接，仅演示本地状态")
        try await wait(1)
        try await link("providers.9", "translation", "进入翻译设置，选择这家服务商")
      case ("access", 1):
        try await link("access.3", "intro", "从权限页重新打开引导")
        try await pageTour("intro")
      case ("scroll", 2...3):
        apply?(0)
        try await mark(0.66, 0.75, 3, "开始自动滚动，等待相邻画面对齐") { self.apply?(5) }
        try await wait(0.5)
        apply?(5)
        try await wait(0.5)
        apply?(5)
        say("长图已就绪，原面板保留整张预览", 3)
        try await settle()
        if chosen == 2 {
          try await link("scroll.13", "edit", "点编辑，为长图添加标注")
        } else {
          try await link("scroll.9", "export", "点保存，检查整张长图的导出尺寸")
        }
      case ("scroll", 1):
        try await pageTour("scroll")
        try await link("scroll.8", "beauty", "给拼接后的长图加外框")
        try await pageTour("beauty")
      case ("rules", 1):
        let before = s.customSensitiveKeywords
        restore = { s.customSensitiveKeywords = before }
        try await mark(0.32, 0.84, 12, "添加自定义敏感词「湖畔集合」") { s.customSensitiveKeywords = "湖畔集合" }
        try await maskTour()
      case ("record", 1):
        guard let stack = target.subviews.compactMap({ $0 as? NSStackView }).first else {
          throw TourError.missingControl(id)
        }
        let buttons = stack.arrangedSubviews.compactMap { $0 as? NSButton }
        guard buttons.count == 4 else { throw TourError.missingControl("record buttons") }
        try await press(buttons[1], "导出 GIF，适合短操作示意")
        try await recordingPreview("GIF")
        visit("record")
        try await settle()
        guard let bar = target.subviews.compactMap({ $0 as? NSStackView }).first else {
          throw TourError.missingControl(id)
        }
        try await press(bar.arrangedSubviews.compactMap { $0 as? NSButton }[2], "导出 MP4，适合较长的讲解")
        try await recordingPreview("MP4")
      default: return false
      }
      return true
    }
  }
#endif
