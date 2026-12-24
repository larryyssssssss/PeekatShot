#if NATIVE_GUIDE
  import AppKit
  import SwiftUI
  import SnapPinCore

  struct GuidePage: Decodable {
    let name: String
    let file: String
    let goal: String
    let escapeHelp: String
    let rows: [[String]]
    let intents: [String]
    let origin: [String]
  }

  @MainActor
  enum Book {
    static weak var host: NativeGuide!
    static let clip = NSPasteboard.withUniqueName()
    static var desktopHidden = false
    static var pinCount: Int { host.pinned == nil ? 0 : 1 }
    static var control: NSView!
    static var alert: NSAlert!
    static var image: CGImage { host.demoImage }
    static let models = ["demo-vision", "demo-mini"].map {
      TranslationService.ModelCandidate(id: $0, tier: .recommended, reason: "本地演示")
    }
    static let tabs: [String: SettingsTab] = [
      "general": .general, "prefs": .capture, "keys": .shortcuts, "providers": .providers,
      "translation": .translation, "chat": .aiChat, "pinprefs": .pin, "access": .permissions,
    ]
    static let groups = [
      ("开始使用", ["menu", "more", "intro", "update"]),
      ("截图与标注", ["capture", "region", "size", "rules", "quick", "scroll", "record"]),
      ("桌面与整理", ["pin", "edit", "recent", "history", "collage", "beauty", "export"]),
      ("识别与阅读", ["ocr", "table", "translate", "qr", "ai"]),
      (
        "偏好设置",
        ["general", "keys", "prefs", "providers", "translation", "chat", "pinprefs", "access"]
      ),
    ]
    static var ids: [String] { groups.flatMap { $0.1 } }
    static let tools: [AnnotationTool] = [
      .rectangle, .arrow, .pen, .highlighter, .mosaic, .text, .stepNumber, .spotlight, .ruler,
      .eraser,
    ]
    static func hit(_ key: String) {
      guard let host, host.model.rows[key] != nil else { return }
      host.model.show(key)
    }
    static func style(_ style: MosaicStyle) {
      if let i = MosaicStyle.allCases.firstIndex(of: style) {
        hit("edit." + String(26 + i))
      }
    }
    static func tool(_ tool: AnnotationTool) {
      hit("edit." + String(tool == .select ? 24 : tools.firstIndex(of: tool) ?? 0))
    }
    static func open(_ page: String, _ source: CGImage? = nil) {
      if host.player.routing {
        host.player.pending = (page, source)
        return
      }
      let trigger = host.model.focusKey
      DispatchQueue.main.async {
        host?.showPage(page, source)
        if !trigger.hasPrefix(page + ".") { hit(trigger) }
      }
    }
    static func back() {
      if host.player.routing { return }
      let key = host.model.focusKey
      DispatchQueue.main.async {
        host?.goBack()
        hit(key)
      }
    }
    static func notice() { host?.model.note = "仅在手册内演示，未执行外部操作。" }
    static func permission(_ i: Int) {
      hit((host.model.page == "intro" ? "intro." + String(i + 3) : "access." + String(i)))
      notice()
    }
    static func favorite() {
      hit(host.model.page == "recent" ? "recent.11" : "history.14")
    }
    static func shortcut(_ action: HotKeyAction) {
      hit(host.model.page == "intro" ? "intro.6" : "keys." + String(action.numericID - 1))
    }
    static func rule(_ category: SensitiveCategory) {
      hit("rules." + String(2 + (SensitiveCategory.allCases.firstIndex(of: category) ?? 0)))
    }
    static func output(_ image: CGImage) {
      if host.player.routing { host.player.outputImage = image } else { host.previewImage(image) }
    }
    static func pin(_ image: CGImage) { open("pin", image) }
    static func tab(_ tab: SettingsTab) {
      guard let page = tabs.first(where: { $0.value == tab })?.key else { return }
      host.player.stop()
      host.player.apply = nil
      host.player.chosen = 0
      host.model.page = page
      host.window.title = "PeekatShot   /   " + host.model.pages[page]!.name + "     ·     原生功能手册"
      hit(page + ".0")
    }
  }
  extension Binding {
    @MainActor func guided(_ key: String) -> Binding<Value> {
      Binding(
        get: { wrappedValue },
        set: { value in
          Book.hit(key)
          wrappedValue = value
        })
    }
  }
  extension Binding where Value == Bool {
    @MainActor func guidedChoice() -> Binding<Bool> {
      Binding(
        get: { wrappedValue },
        set: { value in
          Book.hit(value ? "collage.1" : "collage.0")
          wrappedValue = value
        })
    }
  }

  struct GuideList: View {
    @ObservedObject var player: GuidePlayer
    @ObservedObject var model: GuideModel
    var body: some View {
      VStack(spacing: 9) {
        HStack {
          Button {
            Book.host.goBack()
          } label: {
            Image(systemName: "chevron.backward")
          }
          Text("功能目录").bold()
          Spacer()
          Button {
            Book.host.showPage("menu")
          } label: {
            Image(systemName: "menubar.rectangle")
          }
          .help("打开菜单栏")
        }.buttonStyle(.plain).padding(.top, 15)
        TextField("搜索页面和按钮", text: $model.query).textFieldStyle(.roundedBorder)
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 2) {
              ForEach(Book.groups, id: \.0) { group in
                Text(group.0).font(.caption.bold()).foregroundStyle(.secondary).padding(
                  .vertical, 6)
                ForEach(group.1, id: \.self) { id in
                  if let p = model.pages[id] { pageRow(id, p) }
                }
              }
            }
          }.onChange(of: model.directoryPage) { _, page in proxy.scrollTo(page, anchor: .top) }
            .onAppear { proxy.scrollTo(model.directoryPage, anchor: .top) }
        }
      }.padding(.horizontal, 10).background(.quaternary.opacity(0.4))
    }
    @ViewBuilder func pageRow(_ id: String, _ page: GuidePage) -> some View {
      let active = model.directoryPage == id
      let q = model.query.trimmingCharacters(in: .whitespaces)
      let tours = GuidePlayer.scenes(id)
      let matches = page.rows.indices.filter {
        !q.isEmpty && page.rows[$0][0].localizedCaseInsensitiveContains(q)
      }
      let shown = tours.indices.filter {
        q.isEmpty || tours[$0].localizedCaseInsensitiveContains(q)
          || (q == "记号笔" && ["capture", "edit"].contains(id) && [2, 3].contains($0))
      }
      if q.isEmpty || !matches.isEmpty || !shown.isEmpty
        || page.name.localizedCaseInsensitiveContains(q)
      {
        Button {
          model.query = ""
          Book.host.showPage(id)
          Book.host.player.start(all: true)
        } label: {
          HStack {
            Text(page.name).fontWeight(active ? .semibold : .regular)
            Spacer()
            if active { Image(systemName: "chevron.down").font(.caption) }
          }.padding(6).background(
            active ? Color.teal.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6)
          ).contentShape(Rectangle())
        }.buttonStyle(.plain).id(id)
        if active || !q.isEmpty {
          ForEach(shown, id: \.self) { i in
            Button {
              model.query = ""
              if model.page != id || model.directoryPage != id { Book.host.showPage(id) }
              Book.host.player.start(i)
            } label: {
              HStack(spacing: 7) {
                Image(systemName: "play.circle").font(.caption)
                Text(tours[i]).font(.system(size: 12))
                Spacer()
              }.padding(.leading, 9).padding(.vertical, 4)
                .foregroundStyle(
                  active && player.chosen == i ? Color.teal : Color.secondary
                ).contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
          ForEach(matches, id: \.self) { i in
            Button(page.rows[i][0]) {
              model.query = ""
              Book.host.player.stop()
              if model.page != id { Book.host.showPage(id) }
              Book.host.selectControl(id, i)
            }.buttonStyle(.plain).font(.caption).padding(.leading, 12)
          }
        }
      }
    }
  }

  extension NativeGuide {
    func setupBook() {
      let settings = AppSettings.shared
      for action in HotKeyAction.allCases { settings.setHotKey(nil, for: action) }
      settings.setHotKey(.defaultCapture, for: .capture)
      settings.updateConfig(
        .init(
          baseURL: "https://example.invalid/v1", apiKey: "demo-only", model: "demo-vision",
          isVerified: false), for: "zhipu")
      settings.aiVisionProviderID = "zhipu"
      settings.aiVisionModel = "demo-vision"
      settings.translationSlots = [.init(providerID: "zhipu", model: "demo-mini")]
      seedHistory()
      NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self, event.window === self.window else { return event }
        if self.player.playing { self.player.stop() }
        if self.model.page == "recent", !event.isPlainEscape {
          let editor = self.window.firstResponder as? NSTextView
          if editor?.hasMarkedText() == true { return event }
          if RecentHistoryController.shared.handle(
            event, editingField: editor?.isFieldEditor == true)
          {
            return nil
          }
        }
        return event
      }
    }
    func handleEscape() {
      if !canvas.isHidden {
        canvas.handleEscapeKey()
      } else if let editor = hosted as? PinAnnotationEditorView {
        if !editor.cancelTransientInteraction() { exitPage() }
      } else if model.page == "recent", RecentHistoryController.shared.collapsePreview() {
        return
      } else if let pinned {
        pinned.handleEscape()
      } else {
        exitPage()
      }
    }
    func exitPage() {
      if let previous = previousPages.popLast() {
        showPage(previous, remember: false)
      } else {
        window.performClose(nil)
      }
    }
    func seedHistory() {
      let manager = HistoryManager.shared
      guard manager.items.isEmpty else { return }
      manager.record(
        cgImage: demoImage.cropping(to: CGRect(x: 32, y: 32, width: 546, height: 786))!,
        source: .pin, ocrText: "LAKE DISTRICT")
      manager.record(
        cgImage: demoImage.cropping(to: CGRect(x: 610, y: 38, width: 790, height: 706))!,
        source: .ocr, ocrText: "09:30 湖畔集合")
      for (name, crop) in [
        ("湖畔路线", CGRect(x: 32, y: 260, width: 546, height: 470)),
        ("周末行程", CGRect(x: 602, y: 58, width: 804, height: 440)),
        ("集合时间", CGRect(x: 590, y: 250, width: 780, height: 260)),
        ("活动详情", CGRect(x: 602, y: 370, width: 820, height: 390)),
      ] {
        if let image = demoImage.cropping(to: crop) {
          manager.record(cgImage: image, source: .screenshot, ocrText: name, sourceAppName: "湖畔日历")
        }
      }
      manager.record(cgImage: demoImage, source: .screenshot, ocrText: "湖区徒步计划 · hello@example.com", sourceAppName: "旅行笔记")
    }
    func goBack() { showPage(previousPages.popLast() ?? "capture", remember: false) }
    func layoutHosted() {
      guard let v = hosted else { return }
      let size = hostedSize
      let factor = min(
        1, (stage.bounds.width - 16) / size.width, (stage.bounds.height - 16) / size.height)
      v.frame = CGRect(
        x: (stage.bounds.width - size.width * factor) / 2,
        y: (stage.bounds.height - size.height * factor) / 2, width: size.width * factor,
        height: size.height * factor)
      v.bounds = CGRect(origin: .zero, size: size)
      if model.page == "pin", let w = pinned?.window {
        let center = window.convertPoint(
          toScreen: stage.convert(CGPoint(x: stage.bounds.midX, y: stage.bounds.midY), to: nil))
        w.setFrameOrigin(CGPoint(x: center.x - w.frame.width / 2, y: center.y - w.frame.height / 2))
      }
    }
    func mount(_ view: NSView, _ width: CGFloat, _ height: CGFloat) {
      hosted?.removeFromSuperview()
      hosted = view
      hostedSize = CGSize(width: width, height: height)
      stage.addSubview(view)
      layoutHosted()
      window.makeFirstResponder(view)
    }
    func mount<V: View>(_ view: V, _ width: CGFloat, _ height: CGFloat) {
      let host = NSHostingView(
        rootView: view.tint(SnapPinTheme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color(nsColor: .windowBackgroundColor)))
      host.sizingOptions = []
      host.wantsLayer = true
      host.layer?.cornerRadius = 11
      host.layer?.masksToBounds = true
      mount(host, width, height)
    }
    func selectControl(_ page: String, _ i: Int) {
      if page == "capture" {
        if i < Book.tools.count { activate(Book.tools[i].rawValue) }
        if i == 10 { activate("mask") }
        if i == 11 || i == 12 { activate(i == 11 ? "undo" : "redo") }
        if (30...46).contains(i) { activate("mosaic") }
      }
      if page == "edit", i >= 25 { (hosted as? PinAnnotationEditorView)?.selectTool(.mosaic) }
      if (page == "capture" && (30...46).contains(i)) || (page == "edit" && i >= 25) {
        let toolbar =
          page == "capture" ? canvas.toolbarView : (hosted as? PinAnnotationEditorView)?.toolbarView
        let offset = i - (page == "capture" ? 31 : 26)
        if offset < 0 {
          toolbar?.showMosaicPicker()
        } else {
          toolbar?.chooseMosaicStyle(MosaicStyle.allCases[offset])
        }
      }
      if page == "edit", i < Book.tools.count {
        (hosted as? PinAnnotationEditorView)?.selectTool(Book.tools[i])
      }
      if page == "update" { showUpdate(current: i == 2) }
      if page == "region" && i == 0 { activate("region") }
      if page == "region" && i == 4 { activate("size") }
      if page == "region" && i == 6 { showPage("capture") }
      Book.hit(page + "." + String(i))
    }
    func showPage(
      _ id: String, _ source: CGImage? = nil, remember: Bool = true, playback: Bool = false
    ) {
      guard model.pages[id] != nil else { return }
      if !playback {
        player.stop()
        player.chosen = 0
      }
      player.apply = nil
      let previous = model.page
      if !playback && remember && previous != id { previousPages.append(previous) }
      sceneTimer?.invalidate()
      sceneTimer = nil
      RegionRecorderController.shared.timer?.invalidate()
      DelayedCaptureHUD.shared.cancel()
      if playback || (id != "menu" && id != "more"), let pin = pinned {
        if let panel = pin.window { window.removeChildWindow(panel) }
        pinned = nil
        pin.setPinVisible(false)
        pin.window?.close()
      }
      exportAccessory?.cancel()
      exportAccessory = nil
      canvas.guideEndSize()
      hosted?.removeFromSuperview()
      hosted = nil
      model.page = id
      Book.hit(id + ".0")
      window.title = "PeekatShot   /   " + model.pages[id]!.name + "     ·     原生功能手册"
      let image = source ?? demoImage!
      canvas.isHidden = !["capture", "region", "size"].contains(id)
      if let tab = Book.tabs[id] {
        mount(SettingsRootView(initialTab: tab), 780, 560)
        return
      }
      switch id {
      case "capture":
        window.makeFirstResponder(canvas)
        activate("mosaic")
        model.show("mosaic")
      case "region": activate("region")
      case "size": activate("size")
      case "intro":
        mount(
          OnboardingRootView(
            onFinish: { Book.open("menu") }, onOpenProviderSettings: { Book.open("providers") }),
          660, 500)
      case "rules":
        let first = previous == "capture"
        mount(
          PrivacyRedactionConfigView(
            isFirstTime: first,
            onSave: {
              Book.hit(first ? "rules.14" : "rules.13")
              if first {
                Book.open("capture")
                DispatchQueue.main.async { Book.host.activate("mask") }
              } else {
                Book.back()
              }
            }, onCancel: { Book.back() }), 480, 456)
      case "history": mount(HistoryExplorerView(navigation: historyNavigation), 820, 540)
      case "recent":
        mount(
          RecentBrowser(controller: RecentHistoryController.shared, history: HistoryManager.shared),
          900, 580)
      case "export":
        let settings = AppSettings.shared
        let accessory = ImageExportAccessory(
          image: image, format: settings.defaultSaveFormat, jpegQuality: settings.jpegQuality,
          protecting: nil)
        exportAccessory = accessory
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 12
        box.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        let view = accessory.view
        view.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(view)
        NSLayoutConstraint.activate([
          view.centerXAnchor.constraint(equalTo: box.centerXAnchor),
          view.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        mount(box, 540, 322)
        model.note = "这里展示保存面板中的原生导出设置，可调整参数并查看计算结果。"
      case "beauty":
        let vm = BeautifyViewModel()
        vm.load(source: image)
        player.apply = { i in
          switch i {
          case 0: vm.options = BeautifyOptions()
          case 1: vm.options.preset = .sunset
          case 2: vm.options.frameStyle = .macOSChrome
          case 3: vm.options.padding = 94
          case 4:
            vm.options.watermark.text = "湖区徒步 · 周末"
            vm.options.watermark.mode = .text
            vm.options.watermark.layout = .bottomRight
          default: vm.options.watermark.layout = .tiled
          }
        }
        mount(BeautifyStudioView(viewModel: vm), 960, 630)
      case "collage":
        let vm = CollageController.shared
        if vm.entries.isEmpty {
          vm.entries = HistoryManager.shared.items.prefix(2).compactMap {
            HistoryManager.shared.loadCGImage(for: $0)
          }.map(CollageController.Entry.init(image:))
        }
        mount(CollageView(), 820, 540)
      case "quick":
        let v = QuickAccessCardView(
          frame: CGRect(x: 0, y: 0, width: 236, height: 146), cgImage: image, fileURL: nil,
          onHoverChanged: { _ in },
          onPin: {
            Book.hit("quick.0")
            Book.pin(image)
          },
          onAnnotate: {
            Book.hit("quick.1")
            Book.open("edit", image)
          },
          onTranslate: {
            Book.hit("quick.2")
            Book.open("translate", image)
          },
          onOCR: {
            Book.hit("quick.3")
            Book.open("ocr", image)
          },
          onSave: {
            Book.hit("quick.4")
            Book.open("export", image)
          },
          onClose: {
            Book.hit("quick.5")
            Book.back()
          })
        mount(v, 236, 146)
      case "ocr":
        let vm = OCRResultViewModel()
        vm.load(
          cgImage: image,
          result: .init(
            fullText: "湖区徒步计划\n09:30 湖畔集合\n11:00 松林小径\n14:00 乘船游湖", lineCount: 4, durationMs: 0),
          historyItemID: nil)
        let initial = vm.text
        player.apply = { i in
          switch i {
          case 0:
            vm.editText(initial)
            vm.showFindReplace = false
            vm.findQuery = ""
            vm.replaceQuery = ""
          case 1: vm.showFindReplace = true
          case 2:
            vm.findQuery = "湖畔"
            vm.replaceQuery = "湖边"
          default: vm.replaceAllMatches()
          }
        }
        mount(OCRResultStudioView(viewModel: vm), 800, 500)
      case "table":
        let vm = TableResultViewModel()
        vm.table = .init(rows: [
          ["时间", "地点", "安排"], ["09:30", "湖畔", "集合"], ["11:00", "松林", "徒步"], ["14:00", "码头", "乘船"],
        ])
        player.apply = { i in vm.selectedTab = TableResultViewModel.FormatTab.allCases[i] }
        mount(TableResultView(viewModel: vm), 740, 480)
      case "translate":
        let vm = TranslateResultViewModel()
        vm.sourceText = "Lake District · Weekend itinerary\nMeet at the lake at 9:30."
        vm.translatedText = "湖区周末行程\n上午九点半在湖畔集合。"
        vm.primaryStatusBadge = "离线示例"
        vm.showSourceEditor = true
        vm.hasDualMode = true
        vm.cloudTranslatedText = "周末去湖区，早上九点半湖边集合。"
        vm.cloudStatusBadge = "云端示例"
        vm.canPromptApplePack = true
        player.apply = { i in
          vm.showSourceEditor = i != 1
          if i == 3 {
            vm.lookupQuery = "Lake"
            vm.lookupMeaning = "湖泊"
          } else {
            vm.clearLookup()
          }
        }
        mount(
          InlineTranslateCardView(
            viewModel: vm, onTogglePin: { _ in }, onPreferredHeightChanged: { _ in },
            onClose: { Book.back() }), 456, 550)
      case "qr":
        let vm = QRResultViewModel()
        vm.editableText = "https://example.com/lake"
        player.apply = { i in
          vm.editableText =
            i == 0 ? "https://example.com/lake" : i == 1 ? "湖区徒步计划" : "湖区徒步计划 · 09:30 湖畔集合"
        }
        mount(
          QRResultCardView(
            viewModel: vm, onClose: { if Book.host.model.current != "qr.2" { Book.back() } }), 440,
          236)
      case "ai":
        let memory = AIChatSessionStore.shared
        var priorDemo: UUID?
        let vm = AIChatViewModel(store: memory)
        vm.prepareWithNewCapture(cgImage: image)
        player.apply = { i in
          if i == 0 {
            if let priorDemo { memory.deleteSession(priorDemo) }
            vm.startFreshSession()
            priorDemo = vm.activeSessionID
            vm.prepareWithNewCapture(cgImage: image)
          }
          if i == 1 { vm.draftPrompt = "行程几点开始？" }
          if i == 2 { vm.sendCurrentDraft(onActivity: {}) }
        }
        vm.showSidebar = previous == "chat" || previous == "more"
        mount(
          AIChatFloatingView(
            viewModel: vm, store: memory, onUserActivity: {},
            onSidebarToggled: { [weak self] expanded in
              self?.hostedSize.width = expanded ? 720 : 500
              self?.layoutHosted()
            },
            onOpenModelSettings: {
              Book.open(AppSettings.shared.resolvedAIVisionConfig == nil ? "providers" : "chat")
            }, onClose: { Book.back() }), vm.showSidebar ? 720 : 500, 520)
      case "edit":
        let editor = PinAnnotationEditorView(
          frame: CGRect(x: 0, y: 0, width: 970, height: 630), cgImage: image, items: [],
          standalone: previous != "pin",
          onCommit: { img in
            Book.hit("edit.12")
            if previous == "pin" { Book.pin(img) } else { Book.output(img) }
          },
          onCancel: {
            Book.hit("edit.13")
            Book.back()
          })
        mount(editor, 970, 630)
      case "pin": showPin(image)
      case "scroll": showScroll(image)
      case "record":
        RegionRecorderController.shared.showControlBar(beside: .zero, screenFrame: stage.bounds)
        mount(Book.control, 376, 48)
        model.note = "只有计时器在运行，不采集屏幕。"
      case "menu", "more": showMenu(id)
      case "update": showUpdate()
      default: preconditionFailure(id)
      }
    }
  }
#endif
#if NATIVE_GUIDE
  extension NativeGuide {
    func previewImage(_ image: CGImage) {
      let old = model.current
      complete(.copy(image))
      model.show(old)
      model.note = "已在内存中合成图片。关闭预览可继续操作。"
    }
    func showPin(_ image: CGImage) {
      let size = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
      let scale = min(
        1, stage.bounds.width * 0.75 / size.width, stage.bounds.height * 0.72 / size.height)
      let rect = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
      let controller = PinWindowController(cgImage: image, initialFrame: rect) { [weak self] closed in
        if self?.pinned === closed, let window = closed.window {
          self?.closedDemoPins.push(.init(cgImage: image, frame: window.frame,
            geometry: closed.geometry, opacity: window.alphaValue))
        }
        self?.pinned = nil
        if self?.player.routing == true {
          Book.open("menu")
          return
        }
        DispatchQueue.main.async {
          if self?.model.page == "pin", self?.pinned == nil { self?.exitPage() }
        }
      }
      pinned = controller
      mount(NSView(), 1, 1)
      if let panel = controller.window {
        window.addChildWindow(panel, ordered: .above)
        controller.setPinVisible(true)
        controller.refreshActions()
      }
      model.note = "鼠标移到贴图上，下方显示工具条和「关闭贴图」。角内拖动缩放，角外拖动旋转。划词松手后可拆词。"
    }
    func showScroll(_ image: CGImage) {
      let state = ScrollControlPanelState()
      state.previewImage = NSImage(cgImage: image, size: .zero)
      state.pixelSizeText = "\(image.width) × \(image.height)"
      var output = image
      func advance() {
        state.isAdjusting = false
        if state.frameCount >= 4 {
          state.warning = "示例已到末尾"
          state.isAutoScrolling = false
          return
        }
        let strip = image.cropping(
          to: CGRect(x: 0, y: image.height / 2, width: image.width, height: image.height / 2))!
        let down = state.direction == .down
        state.seamY = down ? output.height : strip.height
        if let next = Collage.render(
          down ? [output, strip] : [strip, output], horizontal: false, gap: 0, background: nil)
        {
          output = next
          state.previewImage = NSImage(cgImage: next, size: .zero)
          state.frameCount += 1
          state.pixelSizeText = "\(next.width) × \(next.height)"
        }
      }
      player.apply = { i in
        if i == 0 {
          output = image
          state.previewImage = NSImage(cgImage: image, size: .zero)
          state.frameCount = 1
          state.isAdjusting = true
          state.showSeam = false
          state.seamY = nil
          state.pixelSizeText = "1468 × 850"
        } else if i == 3 {
          state.showSeam = true
        } else {
          advance()
        }
      }
      mount(
        ScrollControlHUDView(
          state: state,
          onManualScroll: {
            Book.hit(state.isAdjusting ? "scroll.2" : "scroll.5")
            advance()
          },
          onToggleAutoScroll: { [weak self] in
            state.isAutoScrolling.toggle()
            self?.sceneTimer?.invalidate()
            Book.hit(state.isAutoScrolling ? "scroll.3" : "scroll.4")
            if state.isAutoScrolling {
              advance()
              self?.sceneTimer = Timer.scheduledTimer(withTimeInterval: 1.3, repeats: true) {
                timer in
                DispatchQueue.main.async {
                  if state.isAutoScrolling { advance() } else { timer.invalidate() }
                }
              }
            }
          }, refresh: {}, onCopy: { Book.output(output) }, onPin: { Book.pin(output) },
          onBeautify: { Book.open("beauty", output) }, onSave: { Book.open("export", output) },
          onCancel: { Book.back() }), 258, 405)
      model.note = "用示例图片分段演示，不滚动其他应用。"
    }
    func showMenu(_ id: String) {
      let menu = NSMenu()
      menuOwner.menuNeedsUpdate(menu)
      menu.autoenablesItems = false
      func prepare(_ m: NSMenu) {
        for item in m.items {
          if let child = item.submenu {
            prepare(child)
          } else if let sel = item.action {
            if NSStringFromSelector(sel) == "actionRestoreClosedPin" {
              item.isEnabled = closedDemoPins.count > 0
            }
            item.representedObject = NSStringFromSelector(sel)
            item.target = self
            item.action = #selector(menuAction(_:))
          }
        }
      }
      prepare(menu)
      let shown = id == "more" ? menu.items.compactMap(\.submenu).first ?? menu : menu
      let btn = NSPopUpButton(frame: .zero, pullsDown: true)
      let title = NSMenuItem(
        title: id == "more" ? "更多工具" : "PeekatShot 菜单栏", action: nil, keyEquivalent: "")
      title.image = AppSettings.shared.menuBarIcon.image()
      shown.supermenu?.items.first(where: { $0.submenu === shown })?.submenu = nil
      shown.insertItem(title, at: 0)
      btn.menu = shown
      mount(btn, 215, 32)
      if let panel = pinned?.window {
        let anchor = window.convertPoint(
          toScreen: stage.convert(CGPoint(x: stage.bounds.midX, y: stage.bounds.midY + 36), to: nil)
        )
        panel.setFrameOrigin(CGPoint(x: anchor.x - panel.frame.width / 2, y: anchor.y))
      }
      model.note = "点击中央图标展开原生菜单。延时截屏只返回手册内的示例画布。"
    }
    @objc func menuAction(_ sender: NSMenuItem) {
      guard let sel = sender.representedObject as? String else { return }
      let mappings: [String: (String, String)] = [
        "actionStartCapture": ("menu.0", "region"), "actionPinClipboard": ("menu.1", "pin"),
        "actionShowHistory": ("menu.10", "history"),
        "recent": ("menu.5", "recent"), "actionOpenScreenshotsFolder": ("menu.6", ""),
        "actionShowAIChatHistory": ("more.5", "ai"), "actionShowSettings": ("menu.8", "general"),
        "actionQuit": ("menu.9", ""), "editImage": ("more.2", "edit"),
        "editClipboard": ("more.3", "edit"),
        "collage": ("more.4", "collage"), "actionShowOnboarding": ("more.8", "intro"),
        "actionCheckForUpdates": ("more.9", "update"),
      ]
      if let (key, dest) = mappings[sel] {
        Book.hit(key)
        if !dest.isEmpty { Book.open(dest) } else { Book.notice() }
      } else if sel.hasPrefix("actionDelayCapture") {
        let duration = sel.hasSuffix("3") ? 3 : 5
        Book.hit(duration == 3 ? "more.0" : "more.1")
        DelayedCaptureHUD.shared.startCountdown(seconds: duration) { Book.open("region") }
      } else if sel == "actionRestoreClosedPin", let snapshot = closedDemoPins.pop() {
        Book.hit("menu.11")
        Book.open("pin", snapshot.cgImage)
      } else if sel == "actionToggleAllPins" {
        pinned?.setPinVisible(pinned?.window?.isVisible != true)
        showMenu(model.page)
        Book.hit("menu.2")
      } else if sel == "actionDisableClickThrough" {
        pinned?.setClickThrough(false)
        showMenu(model.page)
        Book.hit("menu.3")
      } else if sel == "actionCloseAllPins" {
        pinned?.closePin()
        showMenu(model.page)
        Book.hit("menu.4")
      } else if sel == "togglePrivacy" {
        CapturePrivacy.enabled.toggle()
        showMenu(model.page)
        Book.hit("more.7")
        model.note = CapturePrivacy.enabled ? "已开启演示无痕模式" : "已关闭演示无痕模式"
      } else if sel == "actionToggleDesktopIcons" {
        Book.desktopHidden.toggle()
        showMenu(model.page)
        Book.hit("more.6")
        Book.notice()
      } else {
        Book.notice()
      }
    }
    func showUpdate(current: Bool = false) {
      UpdateCheckerService.shared.presentAlert(
        title: current ? "已是最新版本（演示）" : "发现新版本（演示）", message: "这是离线示例，不检查更新，也不会下载文件。",
        downloadURL: current ? nil : URL(string: "https://example.invalid"))
      let alert = Book.alert!
      recordAlert = alert
      alert.layout()
      for (i, b) in alert.buttons.enumerated() {
        b.tag = current ? 2 : i
        b.target = self
        b.action = #selector(alertButton(_:))
      }
      let view = alert.window.contentView!
      let size = view.bounds.size
      alert.window.contentView = nil
      mount(view, size.width, size.height)
    }
    @objc func alertButton(_ sender: NSButton) {
      Book.hit("update." + String(sender.tag))
      Book.notice()
    }
    func verifyPages(_ ids: [String], at n: Int = 0) {
      guard n < ids.count else {
        if ids == Book.ids { precondition(Set(ids) == Set(model.pages.keys)) }
        previousPages.removeAll()
        sendEscape(repeatKey: true)
        precondition(window.isVisible)
        sendEscape()
        precondition(!window.isVisible)
        print(
          "PASS native pages", ids.count, "controls",
          ids.reduce(0) { $0 + model.pages[$1]!.rows.count })
        print("PASS Escape on selected native guide pages, key repeat and guide close")
        NSApp.terminate(nil)
        return
      }
      let id = ids[n]
      print("VERIFY", id)
      showPage(id)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) {
        let root = self.window.contentView!
        root.layoutSubtreeIfNeeded()
        precondition(self.model.page == id, id)
        if self.canvas.isHidden { precondition(self.hosted?.window === self.window, id) }
        let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
        root.cacheDisplay(in: root.bounds, to: rep)
        let dest = URL(fileURLWithPath: CommandLine.arguments.last!).deletingLastPathComponent()
          .appendingPathComponent(id + ".png")
        try! rep.representation(using: .png, properties: [:])!.write(to: dest)
        for i in self.model.pages[id]!.rows.indices {
          let key = id + "." + String(i)
          Book.hit(key)
          precondition(self.model.focusKey == key && self.model.rows[key]?.count == 3, key)
        }
        if id == "capture" || id == "edit" {
          for (offset, style) in MosaicStyle.allCases.enumerated() {
            self.selectControl(id, (id == "capture" ? 31 : 26) + offset)
            let toolbar =
              id == "capture"
              ? self.canvas.toolbarView : (self.hosted as? PinAnnotationEditorView)?.toolbarView
            precondition(toolbar?.mosaicStyle == style, style.rawValue)
          }
        }
        if id == "table" {
          let vm = TableResultViewModel()
          vm.table = .init(rows: [["地点"], ["湖畔"]])
          vm.selectedTab = .markdown
          vm.source(.markdown).wrappedValue = "独立草稿"
          vm.cell(1, 0).wrappedValue = "松林"
          precondition(vm.source(.markdown).wrappedValue == "独立草稿")
          precondition(vm.source(.csv).wrappedValue.contains("松林"))
          vm.followPreview()
          precondition(vm.source(.markdown).wrappedValue.contains("松林"))
          vm.reset()
          precondition(!vm.hasEdits && vm.cell(1, 0).wrappedValue == "湖畔")
        }
        if id == "ocr" {
          let vm = OCRResultViewModel()
          vm.editText("湖区、湖区")
          vm.findQuery = "湖区"
          vm.replaceQuery = "湖畔"
          vm.replaceAllMatches()
          precondition(vm.text == "湖畔、湖畔")
        }
        if id == "update" {
          precondition(self.recordAlert?.buttons.count == 2)
          self.selectControl(id, 2)
          self.recordAlert?.buttons.first?.performClick(nil)
          precondition(self.model.focusKey == "update.2" && !self.model.note.isEmpty)
        }
        let backPage = id == "menu" ? "more" : "menu"
        self.previousPages = [backPage]
        if id == "recent" {
          let space = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: self.window.windowNumber, context: nil, characters: " ",
            charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
          RecentHistoryController.shared.isExpanded = false
          precondition(RecentHistoryController.shared.handle(space, editingField: false))
          precondition(
            RecentHistoryController.shared.isExpanded && self.model.focusKey == "recent.1")
          self.sendEscape()
          precondition(!RecentHistoryController.shared.isExpanded && self.model.page == id)
        }
        if id == "size" {
          self.sendEscape()
          precondition(self.model.page == id, "Escape should cancel the size editor first")
        }
        self.sendEscape(to: id == "pin" ? self.pinned?.window : nil)
        DispatchQueue.main.async {
          precondition(self.model.page == backPage, "Escape should exit " + id)
          self.verifyPages(ids, at: n + 1)
        }
      }
    }
  }
#endif
