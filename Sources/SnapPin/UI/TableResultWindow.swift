import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import SnapPinCore

/// 截图表格识别结果窗口（将表格截图还原为二维矩阵，一键导出 Markdown / Excel 制表符 / CSV）
@MainActor
final class TableResultWindowController {
    static let shared = TableResultWindowController()

    private var window: NSWindow?
    private let viewModel = TableResultViewModel()

    private init() {}

    func extractAndPresent(cgImage: CGImage) {
        presentWindow()
        viewModel.extract(from: cgImage)
    }

    private func presentWindow() {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: TableResultView(viewModel: viewModel).tint(SnapPinTheme.accent))
        let win = EscapeWindow(contentViewController: hosting)
        win.title = L10n.t("PeekatShot · Table Recognition", zh: "PeekatShot · 表格智能识别（Excel / Markdown）")
        win.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        win.setContentSize(NSSize(width: 740, height: 480))
        win.minSize = NSSize(width: 560, height: 340)
        win.isReleasedWhenClosed = false
        SnapPinTheme.configureWindow(win)
        win.center()
        win.level = .floating
        window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private final class TableResultViewModel: ObservableObject {
    enum FormatTab: String, CaseIterable, Identifiable {
        case preview
        case markdown = "Markdown"
        case tsv
        case csv      = "CSV"
        var id: String { rawValue }

        var title: String {
            switch self {
            case .preview: return L10n.t("Preview", zh: "表格预览")
            case .tsv: return L10n.t("Spreadsheet", zh: "Excel / 飞书")
            case .markdown, .csv: return rawValue
            }
        }
    }

    private var originalRows: [[String]] = []
    @Published private(set) var rows: [[String]] = []
    @Published private(set) var drafts: [FormatTab: String] = [:]
    @Published private(set) var revision = UUID()
    private var recognition: Task<Void, Never>?

    var table: TableExtractor.ExtractedTable {
        get { .init(rows: rows) }
        set {
            let width = newValue.rows.map(\.count).max() ?? 0
            originalRows = newValue.rows.map { $0 + Array(repeating: "", count: width - $0.count) }
            reset()
        }
    }

    var hasEdits: Bool { !drafts.isEmpty || rows != originalRows }

    func reset() {
        revision = UUID()
        rows = originalRows
        drafts = [:]
    }

    func cell(_ row: Int, _ column: Int) -> Binding<String> {
        let current = revision
        func valid() -> Bool {
            current == revision && rows.indices.contains(row) && rows[row].indices.contains(column)
        }
        return Binding(
            get: { valid() ? self.rows[row][column] : "" },
            set: { value in
                guard valid(), self.rows[row][column] != value else { return }
                self.rows[row][column] = value
            }
        )
    }

    private func generated(_ format: FormatTab) -> String {
        switch format {
        case .markdown: return table.markdown
        case .tsv: return table.tsv
        case .csv: return table.csv
        case .preview: return ""
        }
    }

    private func content(_ format: FormatTab) -> String {
        drafts[format] ?? generated(format)
    }

    func source(_ format: FormatTab) -> Binding<String> {
        let current = revision
        return Binding(
            get: { self.content(format) },
            set: { value in
                guard current == self.revision else { return }
                self.drafts[format] = value == self.generated(format) ? nil : value
            }
        )
    }

    func followPreview() {
        revision = UUID()
        drafts[selectedTab] = nil
    }

    @Published var selectedTab: FormatTab = .preview
    @Published var isLoading = false
    @Published var errorMessage: String?

    func extract(from cgImage: CGImage) {
        recognition?.cancel()
        selectedTab = .preview
        isLoading = true
        errorMessage = nil
        table = TableExtractor.ExtractedTable(rows: [])

        recognition = Task {
            do {
                let boxes = try await OCRService.recognizeTextBoxes(in: cgImage, accurate: true)
                guard !Task.isCancelled else { return }
                let extracted = TableExtractor.extract(from: boxes)
                self.table = extracted
                self.isLoading = false
                if extracted.rows.isEmpty {
                    self.errorMessage = L10n.t("No table text found in the image", zh: "未在图片中识别到表格文字")
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func copyMarkdown() {
        copyString(content(.markdown), toast: L10n.t("Copied Markdown", zh: "已复制 Markdown"))
    }

    func copyExcelTSV() {
        copyString(content(.tsv), toast: L10n.t("Copied table. Paste it into a spreadsheet to preserve the columns.", zh: "已复制表格（可直接粘贴到 Excel / 飞书表格自动分列）"))
    }

    func exportCSV() {
        guard !table.rows.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = L10n.t("Export CSV", zh: "导出 CSV 表格")
        panel.nameFieldStringValue = "PeekatShot_Table.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.directoryURL = URL(fileURLWithPath: AppSettings.shared.defaultSaveDirectory)
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            // 写入 UTF-8 BOM 防止 Excel 打开中文乱码
            let bom = "\u{FEFF}" + content(.csv)
            if let data = bom.data(using: .utf8) {
                try? data.write(to: url)
                SoundFeedback.play(.save)
                ToastHUD.shared.show(L10n.t("Exported \(url.lastPathComponent)", zh: "已导出 \(url.lastPathComponent)"))
            }
        }
    }

    private func copyString(_ text: String, toast: String) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        SoundFeedback.play(.copy)
        ToastHUD.shared.show(toast)
    }
}

private struct TableResultView: View {
    @ObservedObject var viewModel: TableResultViewModel

    private var editHint: String {
        if viewModel.selectedTab == .preview {
            if !viewModel.drafts.isEmpty {
                let names = TableResultViewModel.FormatTab.allCases
                    .filter { viewModel.drafts[$0] != nil }
                    .map { $0 == .tsv ? "TSV" : $0.title }
                    .joined(separator: ", ")
                return L10n.t("Manual edits in \(names) won’t follow cell changes.", zh: "已手改的 \(names) 不随单元格更新")
            }
            return L10n.t("Edit cells to update all formats.", zh: "点击单元格修改，自动同步到所有格式")
        }
        return L10n.t("Source edits apply only to this format.", zh: "手改仅用于本格式，修改后不再跟随预览")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.table.rows.isEmpty ? L10n.t("Table Recognition", zh: "表格识别") : L10n.t("Recognized \(viewModel.table.rowCount) rows × \(viewModel.table.columnCount) columns", zh: "识别完成 · \(viewModel.table.rowCount) 行 × \(viewModel.table.columnCount) 列"))
                        .font(.headline)
                    Text(editHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !viewModel.rows.isEmpty {
                    Button {
                        viewModel.reset()
                    } label: {
                        Label(L10n.t("Reset to original recognition result", zh: "重置为原始识别结果"), systemImage: "arrow.counterclockwise")
                            .labelStyle(.iconOnly)
                    }
                    .help(L10n.t("Reset to original recognition result", zh: "重置为原始识别结果"))
                    .disabled(!viewModel.hasEdits)
                }
                Picker(L10n.t("View", zh: "视图"), selection: $viewModel.selectedTab) {
                    ForEach(TableResultViewModel.FormatTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 280)
            }
            .padding(14)

            Divider()

            ZStack {
                if let err = viewModel.errorMessage {
                    Text(err)
                        .foregroundStyle(.secondary)
                } else if !viewModel.table.rows.isEmpty {
                    switch viewModel.selectedTab {
                    case .preview:
                        ScrollView([.horizontal, .vertical]) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(viewModel.rows.indices, id: \.self) { rIdx in
                                    HStack(spacing: 0) {
                                        ForEach(0..<viewModel.table.columnCount, id: \.self) { cIdx in
                                            TextField("", text: viewModel.cell(rIdx, cIdx))
                                                .textFieldStyle(.plain)
                                                .font(rIdx == 0 ? .system(size: 13, weight: .semibold) : .system(size: 12.5))
                                                .frame(width: 150, alignment: .leading)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 7)
                                                .background(rIdx == 0 ? Color.accentColor.opacity(0.12) : (rIdx % 2 == 0 ? Color.primary.opacity(0.03) : Color.clear))
                                                .overlay(
                                                    Rectangle().stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                                        .allowsHitTesting(false)
                                                )
                                        }
                                    }
                                }
                            }
                            .padding(14)
                        }
                    case .markdown, .tsv, .csv:
                        VStack(alignment: .trailing, spacing: 4) {
                            Button(L10n.t("Follow preview", zh: "跟随预览"), action: viewModel.followPreview)
                                .controlSize(.small)
                                .disabled(viewModel.drafts[viewModel.selectedTab] == nil)
                                .help(L10n.t("Discard edits to this format", zh: "放弃此格式的手动修改，重新同步预览"))
                            TextEditor(text: viewModel.source(viewModel.selectedTab))
                                .id(viewModel.selectedTab)
                                .font(.system(size: 12.5, design: .monospaced))
                        }
                        .padding(10)
                    }
                }

                if viewModel.isLoading {
                    ProgressView(L10n.t("Analyzing rows and columns…", zh: "正在分析表格行列结构..."))
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .id(viewModel.revision)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 10) {
                Button {
                    viewModel.exportCSV()
                } label: {
                    Label(L10n.t("Export CSV", zh: "导出 CSV"), systemImage: "square.and.arrow.down")
                }
                .disabled(viewModel.rows.isEmpty || viewModel.drafts[.csv]?.isEmpty == true)

                Spacer()

                Button {
                    viewModel.copyMarkdown()
                } label: {
                    Label(L10n.t("Copy Markdown", zh: "复制 Markdown"), systemImage: "doc.plaintext")
                }
                .disabled(viewModel.rows.isEmpty || viewModel.drafts[.markdown]?.isEmpty == true)

                Button {
                    viewModel.copyExcelTSV()
                } label: {
                    Label(L10n.t("Copy for Spreadsheet", zh: "复制为 Excel / 飞书表格"), systemImage: "tablecells")
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.rows.isEmpty || viewModel.drafts[.tsv]?.isEmpty == true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}
