import AppKit
import SwiftUI
import SnapPinCore

struct RecentSelection {
    var query = ""
    var id: UUID?

    func matches(_ items: [HistoryItem]) -> [HistoryItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { term.isEmpty || $0.ocrText?.localizedCaseInsensitiveContains(term) == true }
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
    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true,
           RecentHistoryController.shared.handle(event) { return }
        super.sendEvent(event)
    }
}

@MainActor
final class RecentHistoryController: ObservableObject {
    static let shared = RecentHistoryController()
    @Published var selection = RecentSelection()
    private var panel: RecentPanel?
    private var results: [HistoryItem] { selection.matches(HistoryManager.shared.items) }

    func toggle() {
        if let panel, panel.isVisible { panel.orderOut(nil); return }
        selection = RecentSelection()
        let win = RecentPanel(contentRect: NSRect(x: 0, y: 0, width: 630, height: 212),
                              styleMask: [.nonactivatingPanel, .fullSizeContentView, .titled],
                              backing: .buffered, defer: false)
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.level = .floating
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        win.contentView = NSHostingView(rootView: RecentStrip())
        win.isReleasedWhenClosed = false
        win.center()
        panel = win
        win.makeKeyAndOrderFront(nil)
    }

    fileprivate func handle(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: panel?.orderOut(nil)
        case 123, 124:
            let list = results
            selection.step(event.keyCode == 123 ? -1 : 1, in: list)
        case 36, 76: finish(copy: false)
        case 8 where event.modifierFlags.contains(.command): finish(copy: true)
        default: return false
        }
        return true
    }

    func finish(copy: Bool) {
        guard let item = selection.current(results),
              let image = HistoryManager.shared.loadCGImage(for: item) else { NSSound.beep(); return }
        panel?.orderOut(nil)
        if copy { CaptureCoordinator.copyImageToPasteboard(image); SoundFeedback.play(.copy) }
        else { PinManager.shared.pin(cgImage: image); SoundFeedback.play(.pin) }
    }
}

private struct RecentStrip: View {
    @ObservedObject private var controller = RecentHistoryController.shared
    @ObservedObject private var history = HistoryManager.shared
    var body: some View {
        let items = controller.selection.matches(history.items)
        let current = controller.selection.current(items)?.id
        VStack(spacing: 12) {
            HStack {
                Text(L10n.t("Recent captures", zh: "最近截图")).font(.headline)
                Spacer()
                TextField(L10n.t("Search OCR", zh: "搜索 OCR 文字"), text: $controller.selection.query)
                    .textFieldStyle(.roundedBorder).frame(width: 230)
                    .onChange(of: controller.selection.query) { controller.selection.id = nil }
            }
            if items.isEmpty {
                Text(L10n.t("No matching captures", zh: "暂无匹配的截图")).foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 8) {
                            ForEach(items) { item in
                                VStack {
                                    if let thumbnail = history.loadThumbnail(for: item, maxPixelSize: 280) {
                                        Image(nsImage: thumbnail).resizable().scaledToFit().frame(width: 122, height: 76)
                                    }
                                    Text(item.createdAt, format: .dateTime.month().day().hour().minute().second()).font(.caption)
                                }.padding(6).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(item.id == current ? Color.accentColor : .clear, lineWidth: 2))
                                .contentShape(Rectangle()).id(item.id)
                                .onTapGesture(count: 2) { controller.selection.id = item.id; controller.finish(copy: false) }
                                .onTapGesture { controller.selection.id = item.id }
                            }
                        }.padding(2)
                    }.onChange(of: current) { if let current { reader.scrollTo(current, anchor: .center) } }
                }
            }
            HStack {
                Text(L10n.t("← → Browse    Esc Close", zh: "← → 浏览    Esc 关闭")).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.t("⌘C Copy", zh: "⌘C 复制")) { controller.finish(copy: true) }
                Button(L10n.t("↩ Pin", zh: "↩ 贴图")) { controller.finish(copy: false) }.buttonStyle(.borderedProminent)
            }.disabled(items.isEmpty)
        }.padding(16).frame(width: 630, height: 212)
    }
}
