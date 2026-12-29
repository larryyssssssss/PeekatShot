#if NATIVE_GUIDE
  import AppKit
  import SwiftUI
  import SnapPinCore

  /// Each tour is one task. Individual parameters remain searchable in the catalog.
  @MainActor final class GuidePlayer: ObservableObject {
    unowned let host: NativeGuide
    var model: GuideModel { host.model }
    @Published var playing = false
    @Published var paused = false
    @Published var caption = "点播放查看示范，也可以直接操作"
    @Published var chosen = 0
    var rounds = 0
    var didFinishRound: (() -> Void)?
    static let drawing = [
      "方框与缩放", "箭头指向", "画笔与手写", "荧光笔标记", "马赛克与贴纸", "添加文字", "顺序编号", "聚光灯", "像素标尺", "橡皮擦", "椭圆圈选",
      "撤销与重做",
    ]
    @Published var allScenes = false
    var routing = false
    var pending: (String, CGImage?)?
    var outputImage: CGImage?
    static func scenes(_ id: String) -> [String] {
      switch id {
      case "capture": return drawing + ["自动打码与复核", "识字与翻译", "截图问答与扫码", "长截图与录屏", "美化与导出", "置顶与复制"]
      case "edit": return drawing + ["美化与保存", "标注后置顶"]
      case "menu": return ["开始截屏", "截图历史", "打开偏好设置"]
      case "quick": return ["补充标注", "提取文字", "翻译原图", "置顶与保存"]
      case "pin": return ["翻转与透明度", "缩放与折叠", "继续标注", "识别表格", "美化贴图", "角外旋转与角内缩放", "划词后拆词提取", "从工具条关闭贴图"]
      case "region": return ["框选与调整", "全屏与取色", "吸附独立色块"]
      case "beauty": return ["背景与边框", "添加水印", "保存成品"]
      case "history": return ["多选拼图", "继续编辑", "重新贴图", "美化与另存", "切换视图与预览"]
      case "ocr": return ["查找与替换", "原图对照与表格", "校对后翻译"]
      case "ai": return ["截图问答", "切换会话与附件"]
      case "collage": return ["排序与间距", "追加与导出"]
      case "general": return ["快捷预览", "保存格式与质量", "检查版本"]
      case "prefs": return ["窗口与控件吸附", "取色与打码规则"]
      case "pinprefs": return ["贴图阴影", "双击操作"]
      case "providers": return ["查找模型", "测试连接与分配"]
      case "access": return ["权限检查", "重新进入引导"]
      case "scroll": return ["滚动与接缝", "美化长图", "自动滚动后编辑", "自动滚动后保存"]
      case "rules": return ["配置检测类型", "敏感词与遮挡"]
      case "translate": return ["原文与查词", "整理与重译"]
      case "record": return ["暂停与继续", "导出动图或视频"]
      default: return []
      }
    }
    static func row(_ id: String, _ choice: Int) -> Int {
      if id == "beauty" { return choice == 1 ? 6 : 0 }
      if id == "pin", choice == 6 { return 19 }
      if choice == 10 { return 0 }
      return id == "edit" && choice == 11 ? 10 : choice
    }
    let cursor = GuidePointer()
    var job: Task<Void, Never>?
    var apply: ((Int) -> Void)?
    var restore: (() -> Void)?
    var release: (() -> Void)?
    var testing = false
    var resultView: NSView?
    func showResult(_ view: NSView, _ size: CGSize) {
      resultView?.removeFromSuperview()
      resultView = view
      view.wantsLayer = true
      view.layer?.cornerRadius = 10
      view.layer?.masksToBounds = true
      view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
      let scale = min(
        1, (host.stage.bounds.width - 20) / size.width,
        (host.stage.bounds.height - 20) / size.height)
      view.frame = CGRect(
        x: (host.stage.bounds.width - size.width * scale) / 2,
        y: (host.stage.bounds.height - size.height * scale) / 2, width: size.width * scale,
        height: size.height * scale)
      view.bounds = CGRect(origin: .zero, size: size)
      view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
      host.stage.addSubview(view, positioned: .below, relativeTo: cursor)
      cursor.isHidden = true
    }
    func clearResult() {
      resultView?.removeFromSuperview()
      resultView = nil
      cursor.isHidden = false
    }
    func toolAt(_ point: CGPoint) -> Int? {
      guard resultView == nil, ["capture", "edit"].contains(model.page) else { return nil }
      let bar = (host.hosted as? PinAnnotationEditorView)?.toolbarView ?? host.canvas.toolbarView!
      return Book.tools.indices.first { i in
        guard let b = bar.tourButton(Book.tools[i]), !b.isHiddenOrHasHiddenAncestor else {
          return false
        }
        return b.bounds.contains(b.convert(point, from: host.stage))
      }
    }
    var target: NSView { host.hosted ?? host.canvas }
    init(_ h: NativeGuide) { host = h }
    func install() {
      NSEvent.addLocalMonitorForEvents(matching: [
        .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel,
      ]) { [weak self] event in
        guard let self, self.playing else { return event }
        if event.window === self.host.pinned?.window && event.window != nil {
          self.stop()
        } else if event.window === self.host.window {
          let p = self.host.stage.convert(event.locationInWindow, from: nil)
          if event.type == .leftMouseDown, let index = self.toolAt(p) {
            if self.model.page != self.model.directoryPage { self.stop() }
            self.start(index)
            return nil
          }
          if self.host.stage.bounds.contains(p) || event.type == .keyDown {
            self.stop()
          } else if p.x > self.host.stage.bounds.width {
            self.paused = true
          }
        }
        return event
      }
    }
    func stop() {
      job?.cancel()
      job = nil
      release?()
      release = nil
      restore?()
      restore = nil
      if let origin = model.tourPage, origin != model.page { chosen = 0 }
      model.tourPage = nil
      pending = nil
      outputImage = nil
      routing = false
      clearResult()
      cursor.pressed = false
      playing = false
      paused = false
      cursor.removeFromSuperview()
      caption = "自由操作 · 点播放重新演示"
    }
    func start(_ choice: Int = 0, all: Bool = false) {
      let root = model.directoryPage
      stop()
      if root != model.page { host.showPage(root, remember: false) }
      model.tourPage = root
      allScenes = all && Self.scenes(root).count > 1
      rounds = 0
      chosen = choice
      playing = true
      caption = "准备演示"
      host.stage.addSubview(cursor, positioned: .above, relativeTo: nil)
      cursor.frame = host.stage.bounds
      cursor.autoresizingMask = [.width, .height]
      cursor.tip = CGPoint(x: cursor.bounds.midX, y: cursor.bounds.midY)
      let page = model.page
      job = Task { [weak self] in
        guard let self else { return }
        do {
          while !Task.isCancelled && self.model.tourPage == page {
            if self.model.page != page || (self.rounds > 0 && !["capture", "edit"].contains(page)) {
              self.visit(page)
            }
            self.clearResult()
            try await self.wait(0.36)
            try await self.cycle(page)
            self.rounds += 1
            self.didFinishRound?()
            try await self.wait(2.1)
            self.restore?()
            self.restore = nil
            if self.allScenes { self.chosen = (self.chosen + 1) % Self.scenes(page).count }
          }
        } catch is CancellationError {} catch {
          self.stop()
          self.caption = "请点播放重试，或直接操作当前界面"
          print("Guide tour", page, error)
        }
      }
    }
    func cycle(_ id: String) async throws {
      if model.page != id {
        visit(id)
        try await settle()
      }
      if (id == "capture" || id == "edit") && chosen < Self.drawing.count {
        try await drawingTour(id)
      } else if try await workflow(id) {
        return
      } else {
        try await pageTour(id)
      }
    }
    func say(_ text: String, _ index: Int? = nil) {
      caption = text
      if let index { Book.hit(model.page + "." + String(index)) }
    }
    // The playhead advances only while the window is visible and running.
    func wait(_ seconds: Double) async throws {
      try Task.checkCancellation()
      if testing {
        repeat { try await Task.sleep(nanoseconds: 2_000_000) } while paused
        return
      }
      var left = seconds
      repeat {
        let dt = min(left, 0.04)
        if paused || !host.window.occlusionState.contains(.visible) {
          try await Task.sleep(nanoseconds: 100_000_000)
        } else {
          try await Task.sleep(nanoseconds: UInt64(dt * 1e9))
          left -= dt
        }
      } while left > 0 || paused
    }
    func animate(_ seconds: Double, _ change: (CGFloat) -> Void) async throws {
      let n = testing ? 5 : max(1, Int(seconds * 45))
      for i in 1...n {
        try await wait(seconds / Double(n))
        let t = CGFloat(i) / CGFloat(n)
        change(t * t * (3 - 2 * t))
      }
    }
    func move(_ point: CGPoint, in view: NSView) async throws {
      let end = view.convert(point, to: host.stage)
      let origin = cursor.tip
      try await animate(0.48) { t in self.cursor.tip = origin.toward(end, t) }
    }
    func pulse(_ action: () -> Void) async throws {
      cursor.pressed = true
      try await wait(0.19)
      perform(action)
      try await wait(0.21)
      cursor.pressed = false
      try await wait(0.52)
    }
    enum TourError: Error { case missingControl(String) }
    func press(_ button: NSButton?, _ text: String) async throws {
      guard let b = button, b.window != nil, !b.isHiddenOrHasHiddenAncestor else {
        throw TourError.missingControl(text)
      }
      host.window.contentView?.layoutSubtreeIfNeeded()
      say(text)
      try await move(CGPoint(x: b.bounds.midX, y: b.bounds.midY), in: b)
      try await pulse { b.performClick(nil) }
    }
    func event(_ type: NSEvent.EventType, _ point: CGPoint, _ view: NSView, _ free: Bool) {
      guard
        let e = NSEvent.mouseEvent(
          with: type, location: view.convert(point, to: nil), modifierFlags: free ? [.option] : [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
      else { return }
      switch type {
      case .leftMouseDown: view.mouseDown(with: e)
      case .leftMouseDragged: view.mouseDragged(with: e)
      default: view.mouseUp(with: e)
      }
    }
    // Author paths in sample-image points, including on the scaled pin editor.
    func local(_ p: CGPoint) -> CGPoint {
      guard let editor = host.hosted as? PinAnnotationEditorView else { return p }
      let r = editor.imageDisplayRect
      return CGPoint(
        x: r.minX + (p.x - 123) * r.width / 734, y: r.minY + (p.y - 88) * r.height / 425)
    }
    func stroke(_ text: String, _ coords: [(CGFloat, CGFloat)], free: Bool = false) async throws {
      let view = target
      let points = coords.map { local(CGPoint(x: $0.0, y: $0.1)) }
      guard var last = points.first else { return }
      say(text)
      try await move(last, in: view)
      cursor.pressed = true
      event(.leftMouseDown, last, view, free)
      release = { [weak self] in self?.event(.leftMouseUp, last, view, free) }
      try await wait(0.12)
      for (a, b) in zip(points, points.dropFirst()) {
        let seconds = min(1.04, 0.09 + hypot(a.x - b.x, a.y - b.y) / 295)
        try await animate(seconds) { t in
          last = a.toward(b, t)
          self.cursor.tip = view.convert(last, to: self.host.stage)
          self.event(.leftMouseDragged, last, view, free)
        }
      }
      release?()
      release = nil
      cursor.pressed = false
      try await wait(0.55)
    }
    func drawingTour(_ page: String, choice: Int? = nil) async throws {
      let chosen = choice ?? self.chosen
      let bar: CaptureToolbarView
      if let editor = host.hosted as? PinAnnotationEditorView {
        editor.tourClear()
        bar = editor.toolbarView
      } else {
        host.canvas.resetToIdleHover()
        host.activate("select")
        bar = host.canvas.toolbarView
      }
      let selected = Self.row(page, chosen)
      let tool = chosen == 11 ? AnnotationTool.arrow : chosen == 9 ? .pen : Book.tools[selected]
      let name = Self.drawing[chosen]
      model.show(page + "." + String(selected))
      try await wait(0.32)
      if tool == .spotlight || tool == .ruler {
        try await moreTool(bar, tool == .spotlight ? "handleMoreSpotlight" : "handleMoreRuler",
                           "在更多工具里选择" + tool.label)
      } else {
        try await press(bar.tourButton(tool), "点工具栏里的" + (tool == .rectangle ? "形状" : tool.label))
      }
      switch chosen {
      case 0, 10:
        try await press(
          bar.tourShape(chosen == 0 ? .rectangle : .ellipse), chosen == 0 ? "在第二排选方框" : "在第二排选椭圆")
        try await stroke("拖出范围，框住集合时间和地点", [(438, 261), (713, 300)])
        try await stroke("点一下边线，显示控制点", [(560, 261)])
        try await stroke("拖右下角，把第二行一起框进来", [(713, 300), (750, 331)])
        try await press(bar.tourWidth(true), "加粗边线，突出两行行程")
      case 1, 11:
        try await stroke("从空白处拖向集合时间", [(320, 380), (439, 282)])
        if chosen == 11 {
          try await press(bar.tourUndo, "撤销刚画的箭头")
          try await press(bar.tourRedo, "重做，找回箭头")
        } else {
          try await stroke("点箭身，显示两个端点", [(380, 331)])
          try await stroke("拖动箭头尖，改指第二行", [(439, 282), (443, 318)])
        }
      case 2:
        try await press(bar.tourWidth(false), "先选细笔，给标题划线")
        try await stroke("横划标题下方，松手生成标记", [(451, 207), (518, 209), (596, 206), (664, 208)])
        try await press(bar.tourWidth(true), "切到粗笔，继续手写")
        try await stroke(
          "按住 ⌥，在标题旁手写 O",
          [
            (750, 171), (740, 163), (729, 168), (724, 184), (729, 199), (740, 203), (750, 194),
            (752, 180), (750, 171),
          ], free: true)
        try await stroke("继续写 K 的竖笔", [(767, 163), (767, 203)], free: true)
        try await stroke("补上斜笔，完成手写标记", [(792, 163), (768, 183), (793, 203)], free: true)
      case 3:
        try await press(bar.tourWidth(false), "先选较细的笔头")
        try await stroke("划过集合时间，保留文字可读性", [(448, 280), (656, 281)])
        try await press(bar.tourWidth(true), "换成宽笔头")
        try await stroke("继续标出返程安排", [(450, 349), (674, 349)])
      case 4:
        try await press(bar.tourStyle(.pixelate), "选择像素遮挡")
        try await stroke("把邮箱完整框住", [(441, 424), (690, 469)])
        try await stroke("点中刚才的遮挡", [(572, 445)])
        try await press(bar.tourStyle(.cat), "换成贴纸，遮挡范围保持不变")
        try await press(bar.tourWidth(true), "放大贴纸图案")
      case 5:
        try await stroke("点空白处放置文字", [(454, 462)])
        for word in ["记", "得", "带", "水"] {
          (host.window.firstResponder as? NSTextView)?.insertText(
            word, replacementRange: NSRange(location: NSNotFound, length: 0))
          try await wait(0.22)
        }
        host.canvas.endTextEditing(commit: true)
        (host.hosted as? PinAnnotationEditorView)?.endTextEditing(commit: true)
      case 6:
        for i in 0..<3 {
          try await stroke("标记第" + String(i + 1) + "个行程节点", [(431, 280 + CGFloat(i) * 35)])
        }
      case 7: try await stroke("拖出聚光区域，让周围变暗", [(429, 151), (715, 248)])
      case 8: try await stroke("沿图片宽度拖动，查看像素距离", [(140, 346), (410, 346)])
      case 9:
        try await stroke("先画一条多余的线", [(452, 249), (717, 249)], free: true)
        try await press(bar.tourButton(.eraser), "切到橡皮擦")
        try await stroke("擦掉中间一段，保留两端", [(545, 249), (623, 249)])
      default: break
      }
      Book.hit(page + "." + String(selected))
      caption = name + " · 查看效果"
    }
  }
  extension CGPoint {
    fileprivate func toward(_ b: CGPoint, _ t: CGFloat) -> CGPoint {
      CGPoint(x: x + (b.x - x) * t, y: y + (b.y - y) * t)
    }
  }
  final class GuidePointer: NSView {
    var tip = CGPoint.zero { didSet { needsDisplay = true } }
    var pressed = false { didSet { needsDisplay = true } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ rect: NSRect) {
      let radius: CGFloat = pressed ? 22 : 15
      let ring = NSBezierPath(
        ovalIn: CGRect(x: tip.x - radius, y: tip.y - radius, width: radius * 2, height: radius * 2))
      NSColor.systemOrange.withAlphaComponent(pressed ? 0.45 : 0.18).setFill()
      ring.fill()
      NSColor.systemOrange.setStroke()
      ring.lineWidth = 2
      ring.stroke()
      let pointer = NSBezierPath()
      pointer.move(to: tip)
      for (x, y) in [(1, -22), (6, -17), (11, -26), (15, -24), (10, -15), (18, -14)] {
        pointer.line(to: CGPoint(x: tip.x + CGFloat(x), y: tip.y + CGFloat(y)))
      }
      pointer.close()
      pointer.lineJoinStyle = .round
      pointer.lineWidth = 2
      NSColor.white.setStroke()
      pointer.stroke()
      NSColor.black.setFill()
      pointer.fill()
    }
  }
  struct GuideTransport: View {
    @ObservedObject var player: GuidePlayer
    var body: some View {
      HStack(spacing: 12) {
        Button {
          if player.playing {
            player.paused.toggle()
          } else {
            player.start(player.chosen, all: player.allScenes)
          }
        } label: {
          Image(systemName: player.playing && !player.paused ? "pause.fill" : "play.fill").frame(
            width: 18)
        }
        .help(player.playing ? "暂停或继续" : "开始演示")
        Button {
          player.start(player.chosen, all: player.allScenes)
        } label: {
          Image(systemName: "arrow.counterclockwise")
        }.help("从头播放")
        Divider().frame(height: 16)
        Text(player.caption).font(.system(size: 13, weight: .medium)).lineLimit(1)
          .minimumScaleFactor(0.8)
        Spacer()
        if player.playing {
          if GuidePlayer.scenes(player.model.directoryPage).count > 1 {
            Button {
              player.allScenes.toggle()
            } label: {
              Label(
                player.allScenes ? "本页连播" : "单段循环",
                systemImage: player.allScenes ? "repeat" : "repeat.1")
            }.font(.caption).foregroundStyle(.teal).help("在本页连播与单段循环之间切换")
          }
          Button("自己试试") { player.stop() }.buttonStyle(.bordered)
        }
      }.buttonStyle(.plain).padding(.horizontal, 14).frame(
        maxWidth: .infinity, maxHeight: .infinity
      ).background(.background)
    }
  }
#endif
#if NATIVE_GUIDE
  extension GuidePlayer {
    func notify(_ page: String, _ n: Int) {
      NotificationCenter.default.post(name: Notification.Name("GuideTour." + page), object: n)
    }
    func mark(_ x: CGFloat, _ y: CGFloat, _ row: Int, _ text: String, _ action: () -> Void)
      async throws
    {
      let v = target
      say(text, row)
      try await move(
        CGPoint(x: x * v.bounds.width, y: (v.isFlipped ? y : 1 - y) * v.bounds.height), in: v)
      try await pulse(action)
      try await wait(0.7)
    }
    func point(_ view: NSView) async throws {
      try await move(CGPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
    }
    func pageTour(_ id: String) async throws {
      let s = AppSettings.shared
      let signal: (Int) -> Void = { [weak self] n in self?.notify(id, n) }
      let run = apply ?? { _ in }
      switch id {
      case "region":
        host.canvas.resetToIdleHover()
        try await stroke("从左上角拖到右下角，截取整张行程单", [(123, 88), (857, 513)])
        try await stroke("向上拖动底边，去掉联系邮箱", [(490, 513), (490, 386)])
        Book.hit("region.6")
      case "size":
        if host.canvas.tourEditor == nil { host.activate("size") }
        guard let editor = host.canvas.tourEditor else { throw TourError.missingControl(id) }
        say("在宽度框中输入目标像素，观察选区预览", 3)
        try await point(editor.tourField)
        try await animate(1.25) { t in editor.tourWidth(Int(1468 - 588 * t)) }
        try await wait(0.7)
        say("恢复原宽度，保留其余设置", 3)
        try await animate(0.9) { t in editor.tourWidth(Int(880 + 588 * t)) }
      case "beauty":
        run(0)
        signal(0)
        if chosen != 1 {
          try await mark(0.72, 0.25, 0, "点暖色背景，观察左侧预览") { run(1) }
          try await mark(0.93, 0.38, 1, "加上 macOS 窗口外框") { run(2) }
          try await mark(0.89, 0.60, 3, "增大留白，检查输出尺寸") { run(3) }
        } else {
          try await mark(0.90, 0.04, 12, "切到水印防盗") { signal(1) }
          try await mark(0.84, 0.16, 6, "选择文字水印，添加右下角署名") { run(4) }
          try await mark(0.84, 0.29, 7, "改成平铺，检查水印密度") { run(5) }
        }
      case "collage":
        let c = CollageController.shared
        let old = (c.horizontal, c.gap, c.entries)
        let prior = restore
        restore = {
          c.horizontal = old.0
          c.gap = old.1
          c.entries = old.2
          prior?()
        }
        c.horizontal = false
        c.gap = 8
        try await mark(0.13, 0.05, 1, "把纵向拼接改为横向并排") { c.horizontal = true }
        try await mark(0.27, 0.05, 2, "加大两图之间的留白") { c.gap = 64 }
        try await mark(0.22, 0.25, 9, "上移第二张图片，交换左右顺序") {
          if c.entries.count > 1 { c.entries.swapAt(0, 1) }
        }
      case "history":
        signal(0)
        try await mark(0.15, 0.17, 19, "选中一条历史，查看右侧原图") { signal(1) }
        try await mark(0.15, 0.28, 19, "按住 ⌘ 追加一张截图") { signal(2) }
        let items = CollageController.shared.entries
        restore = { CollageController.shared.entries = items }
        try await link("history.0", "collage", "点拼图，把两张原图按时间排好")
        try await pageTour("collage")
      case "intro":
        signal(0)
        for (i, name) in ["系统权限", "快捷键", "翻译与 AI"].enumerated() {
          try await mark(0.93, 0.95, 0, "点下一步，进入" + name) { signal(i + 1) }
        }
      case "rules":
        let old = s.enabledSensitiveCategories
        restore = { s.enabledSensitiveCategories = old }
        try await mark(0.82, 0.18, 0, "全选需要检查的隐私类型") {
          s.enabledSensitiveCategories = Set(SensitiveCategory.allCases)
        }
        try await mark(0.55, 0.35, 5, "单独取消邮箱检测") { s.enabledSensitiveCategories.remove(.email) }
        try await mark(0.93, 0.18, 1, "恢复推荐组合") {
          s.enabledSensitiveCategories = SensitiveCategory.defaultEnabled
        }
      case "ocr":
        run(0)
        try await tap("ocr.3", "展开查找与替换")
        try await mark(0.46, 0.14, 3, "查找「湖畔」，替换成「湖边」") { run(2) }
        try await tap("ocr.4", "全部替换，原图保持不变")
      case "table":
        run(0)
        try await mark(0.77, 0.06, 0, "查看 Markdown 表格源码") { run(1) }
        try await mark(0.88, 0.06, 0, "切到电子表格使用的制表符文本") { run(2) }
        try await mark(0.96, 0.06, 0, "切换到 CSV，核对列顺序") { run(3) }
      case "translate":
        run(0)
        try await mark(0.08, 0.72, 1, "收起原文，只读译文") { run(1) }
        try await mark(0.08, 0.68, 1, "展开原文，逐句比对") { run(2) }
        try await mark(0.12, 0.39, 4, "选中 Lake，查看示例释义") { run(3) }
      case "qr":
        run(0)
        try await mark(0.29, 0.27, 0, "把网址换成文字") { run(1) }
        try await mark(0.43, 0.27, 0, "补充集合时间和地点") { run(2) }
        try await mark(0.32, 0.90, 2, "用修改后的内容生成二维码") {
          if let code = BarcodeService.generateQRCodeImage(from: "湖区徒步计划 · 09:30 湖畔集合") {
            let view = NSImageView()
            view.image = NSImage(cgImage: code, size: CGSize(width: 260, height: 260))
            self.showResult(view, CGSize(width: 300, height: 300))
          }
        }
      case "ai":
        run(0)
        try await mark(0.34, 0.91, 13, "带着当前截图输入问题") { run(1) }
        try await tap("ai.7", "点发送，查看本地示例回答")
      case "scroll":
        run(0)
        let stage = target
        say("拖动标题栏移开面板，双击可复位", 12)
        try await move(CGPoint(x: 155, y: 350), in: stage)
        cursor.pressed = true
        for step in 1...5 {
          try await move(CGPoint(x: 155 + CGFloat(step) * 16, y: 350), in: stage)
          run(4)
        }
        cursor.pressed = false
        try await mark(0.55, 0.76, 2, "向下滚动，追加第一段") { run(1) }
        try await mark(0.68, 0.33, 5, "继续滚动，长图预览随之变长") { run(2) }
        try await mark(0.87, 0.53, 6, "切到接缝，检查重叠处") { run(3) }
      case "export":
        guard let a = host.exportAccessory else { throw TourError.missingControl(id) }
        say("修改宽度，高度按原比例联动", 1)
        try await point(a.tourSizeField(width: true))
        try await pulse { a.tourSetSize(800, width: true) }
        try await press(a.tourRatioLock, "取消锁定，允许独立修改宽高")
        say("把高度也改成 800 像素", 2)
        try await point(a.tourSizeField(width: false))
        try await pulse { a.tourSetSize(800, width: false) }
        for (index, value, row, title) in [
          (0, 1, 3, "切到裁剪填满"), (1, 1, 4, "限制在 256 KB，查看编码结果"),
          (1, 0, 4, "取消上限，恢复之前的格式"),
        ] {
          let picker = a.tourPicker(index)
          say(title, row)
          try await point(picker)
          try await pulse {
            picker.selectItem(at: value)
            picker.sendAction(picker.action, to: picker.target)
          }
          try await wait(0.55)
        }
        try await press(a.tourResetSize, "恢复原尺寸和比例锁定")
      case "record":
        guard
          let pause = target.subviews.compactMap({ $0 as? NSStackView }).first?.arrangedSubviews
            .compactMap({ $0 as? NSButton }).first
        else { throw TourError.missingControl(id) }
        try await wait(0.9)
        try await press(pause, "暂停计时，跳过不需要的片段")
        try await wait(1.2)
        try await press(pause, "继续录制，观察计时恢复")
      case "providers":
        signal(0)
        try await tap("providers.5", "拉取模型，使用本地示例列表")
        try await settle()
        NotificationCenter.default.post(name: .init("GuideScroll.models"), object: nil)
        try await settle()
        guard let field = anchor("modelSearch") else {
          throw TourError.missingControl("modelSearch")
        }
        say("输入 vision，筛选视觉模型", 6)
        try await point(field)
        try await pulse { signal(2) }
        try await settle()
      case "translation", "chat":
        signal(0)
        let translation = id == "translation"
        try await mark(
          0.88, 0.34, translation ? 7 : 4,
          "拉取可选模型，使用本地示例列表"
        ) { signal(1) }
        try await mark(
          translation ? 0.94 : 0.55, translation ? 0.34 : 0.5, translation ? 6 : 5,
          translation ? "测试队列中的译文" : "输入 vision，筛选视觉模型"
        ) { signal(2) }
      case "keys":
        restore = { signal(0) }
        let prior = s.hotKeys
        restore = {
          signal(0)
          s.hotKeys = prior
        }
        try await mark(0.87, 0.20, 0, "点开始截屏右侧的快捷键，进入录制状态") { signal(1) }
        say("按下 ⌃⇧S，查看新的绑定（仅手册内）", 0)
        s.setHotKey(
          KeyCombo(keyCode: 1, carbonModifiers: KeyCombo.controlMask | KeyCombo.shiftMask),
          for: .capture)
        signal(0)
        try await wait(1.4)
        say("清除这条快捷键，再恢复原设置", 7)
        s.setHotKey(nil, for: .capture)
      case "access":
        let p = PermissionService.shared
        p.demoStatus(0)
        restore = { p.demoStatus(0) }
        try await mark(0.92, 0.37, 0, "模拟授权屏幕录制，查看状态变化") { p.demoStatus(1) }
        try await mark(0.92, 0.49, 1, "模拟授权辅助功能，不打开系统设置") { p.demoStatus(2) }
      case "general":
        let old = s.showQuickAccessOverlay
        restore = { s.showQuickAccessOverlay = old }
        try await mark(0.91, 0.64, 5, "关闭快捷预览，查看相关设置变化") { s.showQuickAccessOverlay = false }
        try await mark(0.91, 0.64, 5, "重新启用悬浮卡片和位置设置") { s.showQuickAccessOverlay = true }
        visit("quick")
        say("完成截图后，快捷卡片会显示常用操作")
      case "prefs":
        let old = s.enableWindowSnapping
        restore = { s.enableWindowSnapping = old }
        try await mark(0.91, 0.20, 0, "关闭窗口边缘吸附") { s.enableWindowSnapping = false }
        try await mark(0.91, 0.20, 0, "恢复窗口吸附，便于对齐边界") { s.enableWindowSnapping = true }
      case "pinprefs":
        let old = s.pinDefaultShadow
        restore = { s.pinDefaultShadow = old }
        try await mark(0.91, 0.20, 0, "对比新贴图的默认阴影设置") { s.pinDefaultShadow = false }
        try await mark(0.91, 0.20, 0, "为新贴图启用阴影") { s.pinDefaultShadow = true }
      case "update":
        guard let b = host.recordAlert?.buttons.last else { throw TourError.missingControl(id) }
        try await press(b, "点稍后，保留当前版本")
        try await wait(0.4)
        host.showUpdate(current: true)
        host.stage.addSubview(cursor, positioned: .above, relativeTo: nil)
        say("没有新版本时，提示只保留确认按钮", 2)
        try await wait(1.6)
        host.showUpdate()
        host.stage.addSubview(cursor, positioned: .above, relativeTo: nil)
      default: throw TourError.missingControl(id)
      }
    }
  }
#endif

#if NATIVE_GUIDE
  extension GuidePlayer {
    func verifyTours(pages: [String]?) async {
      testing = true
      var failures = [String]()
      let path = URL(fileURLWithPath: CommandLine.arguments.last!)
      let orderedPages = ["capture", "edit"] + Book.ids.filter { $0 != "capture" && $0 != "edit" }
      for id in orderedPages where pages?.contains(id) ?? true {
        host.showPage(id)
        cursor.frame = host.stage.bounds
        host.stage.addSubview(cursor)
        try? await Task.sleep(nanoseconds: 200_000_000)
        for index in 0..<max(1, Self.scenes(id).count) {
          if index > 0 && (model.page != id || !["capture", "edit"].contains(id)) {
            visit(id)
            try? await settle()
          }
          pending = nil
          outputImage = nil
          chosen = index
          do {
            try await cycle(id)
            let items =
              (host.hosted as? PinAnnotationEditorView)?.tourItems ?? host.canvas.guideItems
            let summary = items.map { "\($0.tool) \($0.startPoint) \($0.endPoint)" }.joined(
              separator: " ")
            print(id, index, "→", model.page, summary.prefix(54))
            fflush(stdout)
            if ["capture", "edit"].contains(id) && index < Self.drawing.count {
              let scale: CGFloat = id == "edit" ? 2 : 1
              let x: CGFloat = id == "edit" ? 123 : 0
              let y: CGFloat = id == "edit" ? 88 : 0
              let expected: [AnnotationTool] = [
                .rectangle, .arrow, .pen, .highlighter, .mosaic, .text, .stepNumber, .spotlight,
                .ruler, .pen, .ellipse, .arrow,
              ]
              if items.first?.tool != expected[index] {
                failures.append("wrong tool " + id + String(index))
              }
              if [0, 10, 1].contains(index), let item = items.first {
                let end = index == 1 ? CGPoint(x: 443, y: 318) : CGPoint(x: 750, y: 331)
                if abs(item.endPoint.x / scale + x - end.x) > 2
                  || abs(item.endPoint.y / scale + y - end.y) > 2
                {
                  failures.append("resize " + id + String(index))
                }
              }
              if [2, 3].contains(index)
                && (items.count != (index == 2 ? 4 : 2)
                  || items.first?.lineWidth == items.last?.lineWidth)
              {
                failures.append("strokes " + id + String(index))
              }
              if index == 4 && items.first?.mosaicStyle != .cat { failures.append("style " + id) }
            }
            let root = host.window.contentView!
            root.layoutSubtreeIfNeeded()
            if ProcessInfo.processInfo.environment["GUIDE_SKIP_IMAGES"] == nil
              && (index < 5 || index >= Self.drawing.count || id == "edit" && index == 10)
            {
              let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
              root.cacheDisplay(in: root.bounds, to: rep)
              try rep.representation(using: .png, properties: [:])!.write(
                to: path.appendingPathComponent("demo-\(id)-\(index).png"))
            }
          } catch {
            print("FAIL", id, index, error)
            failures.append("\(id) \(index) \(error)")
          }
          restore?()
          restore = nil
          clearResult()
        }
      }
      if pages == nil { failures.append(contentsOf: await verifySharedPlayback()) }
      print("Tour failures", failures)
      fflush(stdout)
      exit(failures.isEmpty ? 0 : 1)
    }

    private func verifySharedPlayback() async -> [String] {
      var failures = [String]()
      host.showPage("capture")
      // Check the frame before the next iteration resets the demo document.
      var sizes = [Int]()
      didFinishRound = { [weak self] in
        guard let self else { return }
        sizes.append(self.host.canvas.guideItems.count)
        if sizes.count == 2 { self.paused = true }
      }
      start(0)
      paused = true
      try? await Task.sleep(nanoseconds: 150_000_000)
      if rounds != 0 || caption != "准备演示" { failures.append("pause") }
      paused = false
      for _ in 0..<250 {
        if rounds >= 2 { break }
        try? await Task.sleep(nanoseconds: 40_000_000)
      }
      didFinishRound = nil
      if sizes != [1, 1] || host.canvas.guideItems.count != 1 { failures.append("loop reset") }
      stop()
      let stable = host.canvas.guideItems
      try? await Task.sleep(nanoseconds: 150_000_000)
      if cursor.superview != nil || host.canvas.guideItems != stable || job != nil {
        failures.append("takeover")
      }
      print("Verified playback rounds", rounds, "item counts", sizes)
      host.showPage("quick")
      var arrivals = [String]()
      didFinishRound = { [weak self] in
        guard let self else { return }
        arrivals.append(self.model.page)
        if arrivals.count == 2 { self.paused = true }
      }
      start(all: true)
      for _ in 0..<250 {
        if arrivals.count >= 2 { break }
        try? await Task.sleep(nanoseconds: 40_000_000)
      }
      if arrivals != ["edit", "ocr"] || model.directoryPage != "quick" {
        failures.append("playlist")
      }
      didFinishRound = nil
      stop()
      print("Verified playlist", arrivals)
      return failures
    }
  }
#endif
