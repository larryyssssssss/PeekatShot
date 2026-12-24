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

final class HistoryNavigation: ObservableObject {
    @Published private(set) var targetID: UUID?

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

    func hideForCapture() { window?.orderOut(nil) }

    func show(selecting itemID: UUID? = nil) {
        navigation.select(itemID, in: HistoryManager.shared.items)
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: HistoryExplorerView(navigation: navigation).tint(SnapPinTheme.accent))
        let win = EscapeWindow(contentViewController: hosting)
        win.title = L10n.t("PeekatShot · Capture History", zh: "PeekatShot · 截图历史回溯")
        win.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        win.setContentSize(NSSize(width: 820, height: 540))
        win.minSize = NSSize(width: 640, height: 420)
        win.isReleasedWhenClosed = false
        SnapPinTheme.configureWindow(win)
        win.center()
        window = win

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

    private var filteredItems: [HistoryItem] {
        HistorySearch.matches(manager.items, query: query)
    }

    private var selectedItem: HistoryItem? {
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
                    Text(L10n.t("Captures taken with Private Mode off appear here.", zh: "关闭无痕模式后，截图可在这里回看。"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    // 左侧缩略图列表
                    ScrollViewReader { proxy in
                        List(filteredItems, selection: $selectedIDs) { item in
                            HistoryRowView(item: item)
                                .tag(item.id)
                                .contentShape(Rectangle())
                        }
                        .listStyle(.inset)
                        .onChange(of: scrollTarget, initial: true) {
                            guard let id = scrollTarget else { return }
                            proxy.scrollTo(id, anchor: .center)
                            scrollTarget = nil
                        }
                    }
                    .frame(minWidth: 250, idealWidth: 280, maxWidth: 340)

                    // 右侧高清预览与快捷动作
                    if let current = selectedItem {
                        HistoryDetailPane(item: current)
                            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .onChange(of: navigation.targetID, initial: true) {
            guard navigation.targetID != nil else { return }
            scrollTarget = navigation.applyPendingSelection(query: &query, selectedIDs: &selectedIDs)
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

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HistoryAppBadge(item: item)
                Spacer()
                HistoryFavoriteButton(item: item, history: .shared)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            // 预览区
            ZStack {
                Color.black.opacity(0.06)
                if let img = HistoryManager.shared.loadNSImage(for: item) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding(18)
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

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
                Button {
                    if let cg = HistoryManager.shared.loadCGImage(for: item) {
                        PinManager.shared.pin(cgImage: cg, historyItemID: item.id)
                        SoundFeedback.play(.pin)
                    }
                } label: {
                    Label(L10n.t("Pin Again", zh: "重新贴图"), systemImage: "pin.fill")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    if let cg = HistoryManager.shared.loadCGImage(for: item) {
                        CaptureCoordinator.copyImageToPasteboard(cg)
                        SoundFeedback.play(.copy)
                        ToastHUD.shared.show(L10n.t("Copied to Clipboard", zh: "已复制到剪贴板"))
                    }
                } label: {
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
