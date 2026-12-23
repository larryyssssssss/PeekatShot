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
        win.title = L10n.t("PeekatShot · Table Recognition", zh: "SnapPin · 表格智能识别（Excel / Markdown）")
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

    @Published var table = TableExtractor.ExtractedTable(rows: [])
    @Published var selectedTab: FormatTab = .preview
    @Published var isLoading = false
    @Published var errorMessage: String?

    func extract(from cgImage: CGImage) {
        isLoading = true
        errorMessage = nil
        table = TableExtractor.ExtractedTable(rows: [])

        Task {
            do {
                let boxes = try await OCRService.recognizeTextBoxes(in: cgImage, accurate: true)
                let extracted = TableExtractor.extract(from: boxes)
                self.table = extracted
                self.isLoading = false
                if extracted.rows.isEmpty {
                    self.errorMessage = L10n.t("No table text found in the image", zh: "未在图片中识别到表格文字")
                }
            } catch {
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func copyMarkdown() {
        copyString(table.markdown, toast: L10n.t("Copied Markdown table (\(table.rowCount) rows × \(table.columnCount) columns)", zh: "已复制 Markdown 表格（\(table.rowCount) 行 × \(table.columnCount) 列）"))
    }

    func copyExcelTSV() {
        copyString(table.tsv, toast: L10n.t("Copied table. Paste it into a spreadsheet to preserve the columns.", zh: "已复制表格（可直接粘贴到 Excel / 飞书表格自动分列）"))
    }

    func exportCSV() {
        guard !table.rows.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = L10n.t("Export CSV", zh: "导出 CSV 表格")
        panel.nameFieldStringValue = "SnapPin_Table.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.directoryURL = URL(fileURLWithPath: AppSettings.shared.defaultSaveDirectory)
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            // 写入 UTF-8 BOM 防止 Excel 打开中文乱码
            let bom = "\u{FEFF}" + table.csv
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

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.table.rows.isEmpty ? L10n.t("Table Recognition", zh: "表格识别") : L10n.t("Recognized \(viewModel.table.rowCount) rows × \(viewModel.table.columnCount) columns", zh: "识别完成 · \(viewModel.table.rowCount) 行 × \(viewModel.table.columnCount) 列"))
                        .font(.headline)
                    Text(L10n.t("Reconstruct rows and columns from the image and copy them to a spreadsheet or a Markdown document.", zh: "自动按行列空间聚类还原，支持直接粘入 Excel / 飞书表格 / Notion / Markdown"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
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
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(viewModel.table.rows.enumerated()), id: \.offset) { rIdx, row in
                                    HStack(spacing: 0) {
                                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                            Text(cell.isEmpty ? " " : cell)
                                                .font(rIdx == 0 ? .system(size: 13, weight: .semibold) : .system(size: 12.5))
                                                .frame(minWidth: 110, maxWidth: 260, alignment: .leading)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 7)
                                                .background(rIdx == 0 ? Color.accentColor.opacity(0.12) : (rIdx % 2 == 0 ? Color.primary.opacity(0.03) : Color.clear))
                                                .overlay(
                                                    Rectangle().stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                                )
                                                .textSelection(.enabled)
                                        }
                                    }
                                }
                            }
                            .padding(14)
                        }
                    case .markdown:
                        TextEditor(text: .constant(viewModel.table.markdown))
                            .font(.system(size: 12.5, design: .monospaced))
                            .padding(10)
                    case .tsv:
                        TextEditor(text: .constant(viewModel.table.tsv))
                            .font(.system(size: 12.5, design: .monospaced))
                            .padding(10)
                    case .csv:
                        TextEditor(text: .constant(viewModel.table.csv))
                            .font(.system(size: 12.5, design: .monospaced))
                            .padding(10)
                    }
                }

                if viewModel.isLoading {
                    ProgressView(L10n.t("Analyzing rows and columns…", zh: "正在分析表格行列结构..."))
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 10) {
                Button {
                    viewModel.exportCSV()
                } label: {
                    Label(L10n.t("Export CSV", zh: "导出 CSV"), systemImage: "square.and.arrow.down")
                }
                .disabled(viewModel.table.rows.isEmpty)

                Spacer()

                Button {
                    viewModel.copyMarkdown()
                } label: {
                    Label(L10n.t("Copy Markdown", zh: "复制 Markdown"), systemImage: "doc.plaintext")
                }
                .disabled(viewModel.table.rows.isEmpty)

                Button {
                    viewModel.copyExcelTSV()
                } label: {
                    Label(L10n.t("Copy for Spreadsheet", zh: "复制为 Excel / 飞书表格"), systemImage: "tablecells")
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.table.rows.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}
