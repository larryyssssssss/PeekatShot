import Foundation
import AppKit
import SwiftUI
import SnapPinCore

private extension HistoryItem {
    var displayAppName: String? {
        guard let name = sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        return name
    }
}

enum HistorySearch {
    static func matches(_ items: [HistoryItem], query: HistoryQuery, now: Date = Date()) -> [HistoryItem] {
        guard query.hasActiveFilters else { return items }
        let calendar = Calendar.current
        return items.filter { item in
            let entry = HistorySearchEntry(createdAt: item.createdAt, pixelWidth: item.pixelWidth,
                                           pixelHeight: item.pixelHeight, sourceTitle: item.source.badgeTitle,
                                           ocrText: item.ocrText, sourceAppName: item.displayAppName,
                                           isFavorite: item.isFavorite)
            return query.matches(entry, now: now, calendar: calendar)
        }
    }
}

enum HistoryLayout: String {
    case grid, list

    var toggled: Self { self == .grid ? .list : .grid }

    static let gridSpacing: CGFloat = 10

    func columns(for width: CGFloat) -> Int {
        self == .list ? 1 : max(1, Int((width + Self.gridSpacing) / (134 + Self.gridSpacing)))
    }

    func offset(for keyCode: UInt16, columns: Int) -> Int? {
        switch keyCode {
        case 123 where self == .grid: return -1
        case 124 where self == .grid: return 1
        case 125: return columns
        case 126: return -columns
        default: return nil
        }
    }
}

final class HistoryNavigation: ObservableObject {
    @Published private(set) var targetID: UUID?
    var handleKey: ((NSEvent) -> Bool)?

    static func steppedID(from id: UUID?, offset: Int, in items: [HistoryItem]) -> UUID? {
        guard !items.isEmpty else { return nil }
        let index = items.firstIndex { $0.id == id } ?? 0
        return items[min(items.count - 1, max(0, index + offset))].id
    }

    func select(_ id: UUID?, in items: [HistoryItem]) {
        guard let id, items.contains(where: { $0.id == id }) else { return }
        targetID = id
    }

    func applyPendingSelection(searchText: inout String, selectedIDs: inout Set<UUID>) -> UUID? {
        var query = HistoryQuery(keyword: searchText)
        guard let id = applyPendingSelection(query: &query, selectedIDs: &selectedIDs) else { return nil }
        searchText = query.keyword
        return id
    }

    func applyPendingSelection(query: inout HistoryQuery, selectedIDs: inout Set<UUID>) -> UUID? {
        guard let id = targetID else { return nil }
        targetID = nil
        query = HistoryQuery()
        selectedIDs = [id]
        return id
    }
}

/// 截图历史回溯窗口控制器
@MainActor
final class HistoryWindowController {
    static let shared = HistoryWindowController()

    private var window: NSWindow?
    private let navigation = HistoryNavigation()

    private init() {}

    var visibleWindowNumber: Int? {
        guard let window, window.isVisible, window.windowNumber > 0 else { return nil }
        return window.windowNumber
    }

    func toggle() {
        if let window, window.isVisible, window.isKeyWindow {
            window.close()
        } else {
            show()
        }
    }

    func hideForCapture() { window?.orderOut(nil) }

    func show(selecting itemID: UUID? = nil) {
        navigation.select(itemID, in: HistoryManager.shared.items)
        if let existing = window {
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(rootView: HistoryExplorerView(navigation: navigation).tint(SnapPinTheme.accent))
        let win = EscapeWindow(contentViewController: hosting)
        win.title = L10n.t("PeekatShot · Screenshot History", zh: "PeekatShot · 截图历史")
        win.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        win.setContentSize(NSSize(width: 940, height: 560))
        win.minSize = NSSize(width: 640, height: 420)
        win.isReleasedWhenClosed = false
        SnapPinTheme.configureWindow(win)
        win.center()
        window = win
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak win, weak navigation] event in
            guard let win, event.window === win, win.attachedSheet == nil,
                  !(win.firstResponder is NSTextView), !event.isPlainEscape else { return event }
            return navigation?.handleKey?(event) == true ? nil : event
        }

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}

private struct HistoryExplorerView: View {
    @ObservedObject private var manager = HistoryManager.shared
    @ObservedObject var navigation = HistoryNavigation()
    @State private var scrollTarget: UUID?
    @State private var query = HistoryQuery()
    @State private var selectedIDs: Set<UUID> = []
    @State private var showClearConfirm = false
    @AppStorage("PeekatShotHistoryLayout") private var layout: HistoryLayout = .grid
    @State private var gridColumns = 1
    @State private var activeID: UUID?
    @State private var selectionAnchor: UUID?
    @State private var expanded = false
    @State private var zoom: CGFloat = 1

    private var filteredItems: [HistoryItem] {
        HistorySearch.matches(manager.items, query: query)
    }

    private var selectedItem: HistoryItem? {
        if let activeID, selectedIDs.contains(activeID),
           let item = filteredItems.first(where: { $0.id == activeID }) { return item }
        if let found = filteredItems.first(where: { selectedIDs.contains($0.id) }) {
            return found
        }
        return filteredItems.first
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部工具栏
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(L10n.t("Search text, size, type or app…", zh: "搜索 OCR 文字、尺寸、类型或应用…"), text: $query.keyword)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                Text(L10n.t("\(filteredItems.count) captures", zh: "共 \(filteredItems.count) 条"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    CollageController.shared.show(items: Array(filteredItems.filter { selectedIDs.contains($0.id) }.reversed()))
                } label: {
                    Label(L10n.t("Collage", zh: "拼图"), systemImage: "rectangle.on.rectangle")
                }
                .help(L10n.t("Select multiple captures with ⌘ or ⇧ to create a collage", zh: "按住 ⌘ 或 ⇧ 多选，再加入拼图"))
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label(L10n.t("Clear History", zh: "清空历史"), systemImage: "trash")
                }
                .disabled(manager.items.isEmpty)

                Button {
                    NSWorkspace.shared.open(manager.baseDirectory)
                } label: {
                    Image(systemName: "folder")
                }
                .help(L10n.t("Open Folder", zh: "打开文件夹"))
                .accessibilityLabel(L10n.t("Open Folder", zh: "打开文件夹"))

                Button {
                    scrollTarget = selectedItem?.id
                    expanded = false
                    layout = layout.toggled
                } label: {
                    Image(systemName: layout == .grid ? "list.bullet" : "square.grid.2x2")
                }
                .help(layout == .grid ? L10n.t("Switch to List", zh: "切换到列表") : L10n.t("Switch to Grid", zh: "切换到网格"))
                .accessibilityLabel(layout == .grid ? L10n.t("Switch to List", zh: "切换到列表") : L10n.t("Switch to Grid", zh: "切换到网格"))
            }
            .padding(12)

            filterBar

            Divider()

            if filteredItems.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text(manager.items.isEmpty ? L10n.t("No captures in history yet", zh: "还没有截图历史") : L10n.t("No matching captures", zh: "没有匹配的历史记录"))
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(L10n.t("Captured screenshots appear here automatically.", zh: "截屏后的图片会自动保留在这里，方便搜索与回看。"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    if !expanded {
                        browser
                            .frame(minWidth: 250, idealWidth: layout == .grid ? 440 : 280,
                                   maxWidth: layout == .grid ? .infinity : 340)
                    }
                    if let current = selectedItem {
                        HistoryDetailPane(item: current, expanded: $expanded, zoom: $zoom)
                            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .onAppear { navigation.handleKey = handleKey }
        .onDisappear { navigation.handleKey = nil }
        .onChange(of: selectedItem?.id) { zoom = 1 }
        .onChange(of: navigation.targetID, initial: true) {
            guard navigation.targetID != nil else { return }
            scrollTarget = navigation.applyPendingSelection(query: &query, selectedIDs: &selectedIDs)
            activeID = scrollTarget
            selectionAnchor = scrollTarget
        }
        .confirmationDialog(L10n.t("Clear capture history?", zh: "确定清空截图历史吗？"), isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button(L10n.t("Clear Non-Favorites (Keep Favorites)", zh: "清空未收藏（保留收藏）"), role: .destructive) {
                manager.clearAll()
                selectedIDs.formIntersection(manager.items.map(\.id))
            }
            .disabled(manager.items.allSatisfy(\.isFavorite))
            if manager.items.contains(where: \.isFavorite) {
                Button(L10n.t("Clear All Including Favorites", zh: "清空全部（含收藏）"), role: .destructive) {
                    manager.clearAll(includeFavorites: true)
                    selectedIDs.removeAll()
                }
            }
            Button(L10n.t("Cancel", zh: "取消"), role: .cancel) {}
        } message: {
            Text(L10n.t("This affects all history, including hidden results. Deleted captures cannot be recovered.",
                        zh: "清空范围包括筛选隐藏的截图，删除后无法恢复。"))
        }
    }

    private var browser: some View {
        ScrollViewReader { proxy in
            Group {
                if layout == .list {
                    List(filteredItems, selection: $selectedIDs) { item in
                        HistoryRowView(item: item)
                            .id(item.id)
                            .tag(item.id)
                            .contentShape(Rectangle())
                    }
                    .listStyle(.inset)
                } else {
                    GeometryReader { geometry in
                        let columns = layout.columns(for: max(0, geometry.size.width - 28))
                        let currentID = selectedItem?.id
                        ScrollView {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: HistoryLayout.gridSpacing),
                                                        count: columns), spacing: HistoryLayout.gridSpacing) {
                                ForEach(filteredItems) { item in
                                    SwiftUI.Button { selectGridItem(item) } label: {
                                        card(item, selected: selectedIDs.contains(item.id) || currentID == item.id)
                                    }
                                    .buttonStyle(.plain)
                                    .id(item.id)
                                    .accessibilityAddTraits(selectedIDs.contains(item.id) ? .isSelected : [])
                                }
                            }
                            .padding(14)
                        }
                        .onChange(of: columns, initial: true) { gridColumns = columns }
                    }
                }
            }
            .onChange(of: scrollTarget, initial: true) {
                guard let id = scrollTarget else { return }
                proxy.scrollTo(id, anchor: .center)
                scrollTarget = nil
            }
        }
    }

    private func selectGridItem(_ item: HistoryItem) {
        let flags = NSEvent.modifierFlags
        let items = filteredItems
        if flags.contains(.shift),
           let start = items.firstIndex(where: { $0.id == (selectionAnchor ?? selectedItem?.id) }),
           let end = items.firstIndex(where: { $0.id == item.id }) {
            selectedIDs.formUnion(items[min(start, end)...max(start, end)].map(\.id))
        } else {
            selectionAnchor = item.id
            if flags.contains(.command) {
                if selectedIDs.remove(item.id) == nil { selectedIDs.insert(item.id) }
            } else {
                selectedIDs = [item.id]
            }
        }
        activeID = item.id
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard !showClearConfirm, let item = selectedItem else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .command, event.keyCode == 8 {
            HistoryDetailPane.copyImage(item)
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 36, 76:
            if !event.isARepeat { HistoryDetailPane.pinImage(item) }
        case 49:
            if !event.isARepeat {
                expanded.toggle()
                zoom = 1
            }
        default:
            guard let offset = layout.offset(for: event.keyCode, columns: layout == .grid ? gridColumns : 1),
                  let id = HistoryNavigation.steppedID(from: item.id, offset: offset, in: filteredItems) else { return false }
            selectedIDs = [id]
            selectionAnchor = id
            activeID = id
            scrollTarget = id
        }
        return true
    }

    private func card(_ item: HistoryItem, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.05))
                if let thumbnail = manager.loadThumbnail(for: item, maxPixelSize: 400) {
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
            HistoryAppBadge(item: item)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08),
                                                               lineWidth: selected ? 1.5 : 1))
        .contentShape(Rectangle())
    }

    private var filterBar: some View {
        let apps = manager.availableSourceApps()
        return HStack(spacing: 12) {
            Picker(L10n.t("Date", zh: "日期"), selection: $query.dateFilter) {
                ForEach(HistoryDateFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            HistoryFavoriteFilter(isOn: $query.favoritesOnly)
            if !apps.isEmpty {
                Picker(L10n.t("Source App", zh: "来源应用"), selection: $query.sourceApp) {
                    Text(L10n.t("All Apps", zh: "全部应用")).tag(nil as String?)
                    ForEach(apps, id: \.self) { name in
                        Text(name).tag(Optional(name))
                    }
                }
                .labelsHidden().pickerStyle(.menu).frame(maxWidth: 155)
            }
            Spacer(minLength: 0)
            if query.hasActiveFilters {
                Button(L10n.t("Reset", zh: "重置")) { query = HistoryQuery() }
                    .buttonStyle(.link)
            }
        }
        .onChange(of: apps) {
            if let app = query.sourceApp, !apps.contains(app) { query.sourceApp = nil }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }
}

struct HistoryFavoriteFilter: View {
    @Binding var isOn: Bool

    var body: some View {
        let title = L10n.t("Favorites Only", zh: "仅看收藏")
        Toggle(isOn: $isOn) {
            Label(title, systemImage: isOn ? "star.fill" : "star")
                .foregroundStyle(isOn ? Color.yellow : Color.primary)
        }
        .toggleStyle(.button)
        .help(title)
    }
}

struct HistoryFavoriteButton: View {
    let item: HistoryItem
    let history: HistoryManager

    var body: some View {
        let title = item.isFavorite ? L10n.t("Remove from Favorites", zh: "取消收藏") : L10n.t("Add to Favorites", zh: "收藏")
        Button { history.toggleFavorite(for: item.id) } label: {
            Image(systemName: item.isFavorite ? "star.fill" : "star")
                .foregroundStyle(item.isFavorite ? Color.yellow : Color.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }
}

struct HistoryAppBadge: View {
    let item: HistoryItem

    var body: some View {
        if let name = item.displayAppName {
            Text(name)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.primary.opacity(0.08), in: Capsule())
                .help(name)
        }
    }
}

private struct HistoryRowView: View {
    let item: HistoryItem

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()

    var body: some View {
        HStack(spacing: 10) {
            if let thumb = HistoryManager.shared.loadThumbnail(for: item, maxPixelSize: 160) {
                Image(nsImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 0.75)
                    )
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.15))
                    .frame(width: 64, height: 46)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.source.badgeTitle)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(Color.accentColor)

                    Text("\(item.pixelWidth) × \(item.pixelHeight)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.primary)
                }

                HistoryAppBadge(item: item)
                Text(Self.dateFormatter.string(from: item.createdAt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let ocr = item.ocrText, !ocr.isEmpty {
                    Text(ocr.replacingOccurrences(of: "\n", with: " "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            HistoryFavoriteButton(item: item, history: .shared)
        }
        .padding(.vertical, 3)
    }
}

private struct HistoryDetailPane: View {
    let item: HistoryItem

    @Binding var expanded: Bool
    @Binding var zoom: CGFloat

    static func pinImage(_ item: HistoryItem) {
        guard let cg = HistoryManager.shared.loadCGImage(for: item) else { return }
        PinManager.shared.pin(cgImage: cg, historyItemID: item.id)
        SoundFeedback.play(.pin)
    }

    static func copyImage(_ item: HistoryItem) {
        guard let cg = HistoryManager.shared.loadCGImage(for: item) else { return }
        CaptureCoordinator.copyImageToPasteboard(cg)
        SoundFeedback.play(.copy)
        ToastHUD.shared.show(L10n.t("Copied to Clipboard", zh: "已复制到剪贴板"))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HistoryAppBadge(item: item)
                Text("\(item.pixelWidth) × \(item.pixelHeight)").font(.caption.monospacedDigit())
                Spacer()
                Button { zoom = max(1, zoom - 0.25) } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .help(L10n.t("Zoom Out", zh: "缩小"))
                .disabled(zoom <= 1)
                Button { zoom = 1 } label: {
                    Text(zoom == 1 ? L10n.t("Fit", zh: "适应") : Double(zoom).formatted(.percent))
                        .font(.caption.monospacedDigit())
                }.help(L10n.t("Fit to Window", zh: "适应窗口"))
                Button { zoom = min(4, zoom + 0.25) } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .help(L10n.t("Zoom In", zh: "放大"))
                .disabled(zoom >= 4)
                Button {
                    expanded.toggle()
                    zoom = 1
                } label: {
                    Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .help(expanded ? L10n.t("Show Browser", zh: "返回浏览") : L10n.t("Expand Preview", zh: "展开预览"))
                HistoryFavoriteButton(item: item, history: .shared)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            HistoryImagePreview(item: item, history: .shared, zoom: zoom)

            if let ocr = item.ocrText, !ocr.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label(L10n.t("Recognized Text", zh: "已提取 OCR 文字"), systemImage: "doc.text.viewfinder")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.t("Copy Text", zh: "复制文字")) {
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString(ocr, forType: .string)
                            SoundFeedback.play(.copy)
                            ToastHUD.shared.show(L10n.t("Copied recognized text", zh: "已复制历史 OCR 文本"))
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                    ScrollView {
                        Text(ocr)
                            .font(.caption)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 72)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(nsColor: .controlBackgroundColor))
            }

            Divider()

            HStack {
                Button(L10n.t("Continue editing", zh: "继续编辑")) { ProjectEditor.open(item: item) }
                Spacer()
                Text(L10n.t("Use ⌘ or ⇧ to select items for a collage", zh: "⌘ / ⇧ 多选后可拼图")).font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 14).padding(.top, 8)
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button { Self.pinImage(item) } label: {
                    Label(L10n.t("Pin Again", zh: "重新贴图"), systemImage: "pin.fill")
                }
                .buttonStyle(.borderedProminent)

                Button { Self.copyImage(item) } label: {
                    Label(L10n.t("Copy Image", zh: "复制图片"), systemImage: "doc.on.doc")
                }

                Button {
                    guard let cg = HistoryManager.shared.loadCGImage(for: item) else { return }
                    Task {
                        do {
                            let res = try await OCRService.recognizeText(in: cg, accurate: true)
                            if !res.fullText.isEmpty {
                                HistoryManager.shared.updateOCRText(res.fullText, for: item.id)
                            }
                            OCRResultWindowController.shared.present(cgImage: cg, result: res, historyItemID: item.id)
                        } catch {
                            ToastHUD.shared.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", accent: .systemRed)
                        }
                    }
                } label: {
                    Label(L10n.t("Recognize Text", zh: "OCR 识字"), systemImage: "doc.text.viewfinder")
                }

                Button {
                    if let cg = HistoryManager.shared.loadCGImage(for: item) {
                        BeautifyWindowController.shared.present(cgImage: cg)
                    }
                } label: {
                    Label(L10n.t("Screenshot Studio", zh: "美化"), systemImage: "sparkles")
                }

                Button {
                    if let cg = HistoryManager.shared.loadCGImage(for: item) {
                        CaptureCoordinator.presentSavePanel(for: cg)
                    }
                } label: {
                    Label(L10n.t("Save As", zh: "另存为"), systemImage: "square.and.arrow.down")
                }

                Spacer()

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([HistoryManager.shared.imageURL(for: item)])
                } label: {
                    Image(systemName: "folder")
                }
                .help(L10n.t("Show original file in Finder", zh: "在访达中显示原始文件"))

                Button(role: .destructive) {
                    HistoryManager.shared.delete(item)
                } label: {
                    Image(systemName: "trash")
                }
                .help(L10n.t("Delete this capture", zh: "删除此记录"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            }
        }
    }
}

@MainActor
private struct HistoryImagePreview: View {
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
