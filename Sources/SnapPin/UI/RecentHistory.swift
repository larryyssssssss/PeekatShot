import AppKit
import SwiftUI
import SnapPinCore

struct RecentSelection {
    var filters: HistoryQuery
    var id: UUID?

    init(query: String = "", id: UUID? = nil) {
        filters = HistoryQuery(keyword: query)
        self.id = id
    }

    var query: String {
        get { filters.keyword }
        set { filters.keyword = newValue }
    }

    static let cardMinimum: CGFloat = 134
    static let gridSpacing: CGFloat = 10

    static func columns(for width: CGFloat) -> Int {
        max(1, Int((width + gridSpacing) / (cardMinimum + gridSpacing)))
    }

    func matches(_ items: [HistoryItem]) -> [HistoryItem] {
        matches(items, now: Date())
    }

    func matches(_ items: [HistoryItem], now: Date) -> [HistoryItem] {
        HistorySearch.matches(items, query: filters, now: now)
    }

    func current(_ items: [HistoryItem]) -> HistoryItem? {
        items.first { $0.id == id } ?? items.first
    }

    mutating func step(_ offset: Int, in items: [HistoryItem]) {
        guard !items.isEmpty else { id = nil; return }
        let i = items.firstIndex { $0.id == id } ?? 0
        id = items[max(0, min(items.count - 1, i + offset))].id
    }
}

@MainActor
private final class RecentPanel: NSPanel {
    var onKeyDown: ((NSEvent, Bool) -> Bool)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let field = firstResponder as? NSTextView
            if field?.hasMarkedText() != true, onKeyDown?(event, field?.isFieldEditor == true) == true { return }
        }
        super.sendEvent(event)
    }
}

@MainActor
final class RecentHistoryController: ObservableObject {
    static let shared = RecentHistoryController()

    @Published var selection = RecentSelection()
    @Published var isExpanded = false
    @Published var zoom: CGFloat = 1
    var gridColumns = 1
    private let history: HistoryManager
    private var panel: RecentPanel?
    private var results: [HistoryItem] { selection.matches(history.items) }

    init(history: HistoryManager? = nil) {
        self.history = history ?? .shared
    }

    var visibleWindowNumber: Int? {
        guard let panel, panel.isVisible, panel.windowNumber > 0 else { return nil }
        return panel.windowNumber
    }

    func toggle() {
        if let panel, panel.isVisible { panel.orderOut(nil); return }
        isExpanded = false
        zoom = 1
        let win = panel ?? makeWindow()
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> RecentPanel {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1200, height: 800)
        let win = RecentPanel(contentRect: NSRect(x: 0, y: 0, width: min(1060, screen.width - 48),
                                                 height: min(680, screen.height - 60)),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        win.title = L10n.t("Recent Captures", zh: "最近截图")
        win.contentMinSize = CGSize(width: 700, height: 420)
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        win.contentView = NSHostingView(rootView: RecentBrowser(controller: self, history: history).tint(SnapPinTheme.accent))
        win.isReleasedWhenClosed = false
        win.center()
        win.setFrameAutosaveName("PeekatShotRecentCaptures")
        win.onKeyDown = { [weak self] event, editingField in
            self?.handle(event, editingField: editingField) ?? false
        }
        panel = win
        return win
    }

    func select(_ item: HistoryItem) {
        if selection.id != item.id {
            zoom = 1
            selection.id = item.id
        }
    }

    func collapsePreview() -> Bool {
        guard isExpanded else { return false }
        isExpanded = false
        zoom = 1
        return true
    }

    private func handle(_ event: NSEvent, editingField: Bool) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.isPlainEscape {
            if !event.isARepeat && !collapsePreview() { panel?.orderOut(nil) }
            return true
        }
        if !editingField && flags == .command && event.keyCode == 8 {
            finish(copy: true)
            return true
        }
        guard flags.isEmpty else { return false }
        if event.keyCode == 36 || event.keyCode == 76 {
            finish(copy: false)
            return true
        }
        guard !editingField else { return false }
        switch event.keyCode {
        case 49:
            guard !results.isEmpty else { return false }
            isExpanded.toggle()
            zoom = 1
        case 123, 124, 125, 126:
            let offset = [123: -1, 124: 1, 125: gridColumns, 126: -gridColumns][Int(event.keyCode)] ?? 0
            zoom = 1
            selection.step(offset, in: results)
        default: return false
        }
        return true
    }

    func manageHistory() {
#if NATIVE_GUIDE
        Book.open("history")
#else
        let selectedItem = selection.current(results)
        panel?.orderOut(nil)
        HistoryWindowController.shared.show(selecting: selectedItem?.id)
#endif
    }

    func finish(copy: Bool) {
        guard let item = selection.current(results),
              let image = history.loadCGImage(for: item) else { NSSound.beep(); return }
        panel?.orderOut(nil)
        if copy { CaptureCoordinator.copyImageToPasteboard(image); SoundFeedback.play(.copy) }
        else { PinManager.shared.pin(cgImage: image, historyItemID: item.id); SoundFeedback.play(.pin) }
    }
}

@MainActor
private struct RecentBrowser: View {
    @ObservedObject var controller: RecentHistoryController
    @ObservedObject var history: HistoryManager

    private var items: [HistoryItem] { controller.selection.matches(history.items) }
    private var current: HistoryItem? { controller.selection.current(items) }

    var body: some View {
        VStack(spacing: 0) {
            let apps = history.availableSourceApps()
            HStack(spacing: 8) {
                Text(L10n.t("\(items.count) captures", zh: "\(items.count) 张截图"))
                    .foregroundStyle(.secondary).font(.callout.monospacedDigit())
                Spacer()
                Picker(L10n.t("Date", zh: "日期"), selection: $controller.selection.filters.dateFilter) {
                    ForEach(HistoryDateFilter.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).frame(width: 112)
                if !apps.isEmpty {
                    Picker(L10n.t("Source App", zh: "来源应用"), selection: $controller.selection.filters.sourceApp) {
                        Text(L10n.t("All Apps", zh: "全部应用")).tag(nil as String?)
                        ForEach(apps, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(maxWidth: 134)
                }
                HistoryFavoriteFilter(isOn: $controller.selection.filters.favoritesOnly)
                    .labelStyle(.iconOnly)
                if controller.selection.filters.hasActiveFilters {
                    Button { controller.selection.filters = HistoryQuery() } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .help(L10n.t("Reset filters", zh: "重置筛选"))
                }
                TextField(L10n.t("Search text, size, type or app", zh: "搜索 OCR 文字、尺寸、类型或应用"), text: $controller.selection.query)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 145, maxWidth: 252)
                    .onChange(of: apps) {
                        if let app = controller.selection.filters.sourceApp, !apps.contains(app) {
                            controller.selection.filters.sourceApp = nil
                        }
                    }
                    .onChange(of: controller.selection.filters) {
                        controller.selection.id = nil
                        controller.zoom = 1
                        if items.isEmpty { controller.isExpanded = false }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()

            if let item = current {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        if !controller.isExpanded {
                            grid(width: floor(geometry.size.width * 0.52)).frame(width: floor(geometry.size.width * 0.52))
                            Divider()
                        }
                        preview(item)
                    }
                }
            } else {
                ContentUnavailableView(
                    L10n.t("No matching captures", zh: "暂无匹配的截图"),
                    systemImage: "photo.on.rectangle"
                )
            }

            Divider()
            footer
        }
        .frame(minWidth: 700, minHeight: 420)
        .onChange(of: current?.id) {
            controller.zoom = 1
            if current == nil { controller.isExpanded = false }
        }
    }

    private func grid(width: CGFloat) -> some View {
        let columns = RecentSelection.columns(for: width - 28)
        let records = items
        let selectedID = controller.selection.current(records)?.id
        return ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RecentSelection.gridSpacing), count: columns),
                          spacing: RecentSelection.gridSpacing) {
                    ForEach(records) { item in
                        Button { controller.select(item) } label: {
                            card(item, selected: item.id == selectedID)
                        }
                        .buttonStyle(.plain)
                        .id(item.id)
                        .accessibilityAddTraits(item.id == selectedID ? .isSelected : [])
                    }
                }
                .padding(14)
            }
            .onChange(of: columns, initial: true) { controller.gridColumns = columns }
            .onChange(of: selectedID, initial: true) { if let selectedID { reader.scrollTo(selectedID) } }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func card(_ item: HistoryItem, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.05))
                if let thumbnail = history.loadThumbnail(for: item, maxPixelSize: 400) {
                    Image(nsImage: thumbnail).resizable().scaledToFit().padding(4)
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .topTrailing) {
                if item.isFavorite {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                        .padding(4).background(.black.opacity(0.6), in: Circle())
                }
            }
            .frame(height: 80)
            .clipped()
            Text(item.createdAt, format: .dateTime.month().day().hour().minute().second())
                .font(.caption.monospacedDigit()).lineLimit(1)
            Text("\(item.pixelWidth) × \(item.pixelHeight)")
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08),
                                                               lineWidth: selected ? 1.5 : 1))
        .contentShape(Rectangle())
    }

    private func preview(_ item: HistoryItem) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(item.pixelWidth) × \(item.pixelHeight)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button { controller.zoom = max(1, controller.zoom - 0.25) } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .help(L10n.t("Zoom Out", zh: "缩小"))
                .disabled(controller.zoom <= 1)
                Button { controller.zoom = 1 } label: {
                    Text(controller.zoom == 1 ? L10n.t("Fit", zh: "适应") : Double(controller.zoom).formatted(.percent))
                        .font(.caption.monospacedDigit())
                }.help(L10n.t("Fit to Window", zh: "适应窗口"))
                Button { controller.zoom = min(4, controller.zoom + 0.25) } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .help(L10n.t("Zoom In", zh: "放大"))
                .disabled(controller.zoom >= 4)
                Button {
                    controller.isExpanded.toggle()
                    controller.zoom = 1
                } label: {
                    Image(systemName: controller.isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .help(controller.isExpanded ? L10n.t("Show Grid", zh: "返回网格") : L10n.t("Expand Preview", zh: "展开预览"))
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .frame(height: 38)
            Divider()
            RecentImagePreview(item: item, history: history, zoom: controller.zoom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Text(L10n.t("Arrows to browse · Space to expand", zh: "方向键浏览 · 空格展开"))
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            if let item = current {
                HistoryAppBadge(item: item).frame(maxWidth: 130)
                HistoryFavoriteButton(item: item, history: history)
            }
            SwiftUI.Button(L10n.t("Manage History", zh: "管理历史")) { controller.manageHistory() }
            Button(L10n.t("⌘C Copy", zh: "⌘C 复制")) { controller.finish(copy: true) }
                .disabled(current == nil)
            Button(L10n.t("↩ Pin", zh: "↩ 贴图")) { controller.finish(copy: false) }
                .buttonStyle(.borderedProminent)
                .disabled(current == nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

@MainActor
private struct RecentImagePreview: View {
    let item: HistoryItem
    let history: HistoryManager
    let zoom: CGFloat
    @State private var image: NSImage?

    var body: some View {
        GeometryReader { geometry in
            if let image, image.size.width > 0, image.size.height > 0 {
                let fit = min(max(1, geometry.size.width - 32) / image.size.width,
                              max(1, geometry.size.height - 32) / image.size.height)
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable()
                        .frame(width: image.size.width * fit * zoom, height: image.size.height * fit * zoom)
                        .padding(16)
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
                        .accessibilityLabel(L10n.t("Capture Preview", zh: "截图预览"))
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                ContentUnavailableView(L10n.t("Image unavailable", zh: "图片不可预览"), systemImage: "photo.badge.exclamationmark")
            }
        }
        .background(Color.primary.opacity(0.045))
        .onChange(of: item.id, initial: true) { image = history.loadNSImage(for: item) }
    }
}
