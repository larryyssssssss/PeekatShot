import Foundation
import AppKit
import CoreGraphics
import ApplicationServices
import SnapPinCore

struct SourceAppInfo: Equatable, Sendable {
    let name: String
    let bundleID: String?
}

/// 单个可见窗口的静态快照（Quartz 坐标系：主屏左上角原点，Y 轴向下）
struct DetectedWindowInfo: Sendable {
    let windowID: CGWindowID
    let ownerPID: pid_t
    let ownerName: String
    let title: String
    let quartzRect: CGRect
    let layer: Int
}

/// 智能自动对焦候选区域（子控件 → 内容区 → 整窗）
struct SnapCandidate: Equatable {
    enum Kind {
        case element
        case content
        case section
        case colorBlock
        case window

        var title: String {
            switch self {
            case .element: return L10n.t("Element", zh: "控件")
            case .content: return L10n.t("Content Area", zh: "内容区")
            case .colorBlock: return L10n.t("Color Block", zh: "色块")
            case .section: return L10n.t("Page Section", zh: "页面区块")
            case .window: return L10n.t("Window", zh: "窗口")
            }
        }
    }
    let kind: Kind
    let localRect: CGRect
    let label: String
    var role: String? = nil

    var isAutomaticTarget: Bool {
        switch kind {
        case .window, .section, .colorBlock:
            return true
        case .content:
            return localRect.width >= 120 && localRect.height >= 64
        case .element:
            switch role {
            case "AXGroup":
                return localRect.width >= 220 && localRect.height >= 140
            case "AXPane", "AXSplitGroup", "AXLayoutArea", "AXList":
                return localRect.width >= 160 && localRect.height >= 96
            default:
                return false
            }
        }
    }
}

/// 窗口级（CGWindowListCopyWindowInfo）与多层级控件/内容区（AXUIElement）智能对焦引擎
final class WindowDetector {
    private let windows: [DetectedWindowInfo]
    private let primaryScreenHeight: CGFloat
    private var lastAXQueryTime: CFAbsoluteTime = 0
    private var lastAXPoint: CGPoint = .zero
    private var lastAXWindowID: CGWindowID?
    private var cachedAXChain: [SnapCandidate] = []
    private var webWindows: Set<CGWindowID> = []
    private var knownWebHosts: [pid_t: Bool] = [:]

    struct WebScope: Sendable {
        let windowID: CGWindowID
        let rect: CGRect
    }

    // A color block is visual evidence and needs neither web-view metadata nor AX permission.
    func colorBlock(at point: CGPoint, in blocks: [CGRect], screenFrame: CGRect) -> SnapCandidate? {
        guard let rect = ColorBlockDetector.target(at: point, in: blocks) else { return nil }
        let quartz = CoordinateConverter.viewLocalToQuartz(
            localPoint: point, screenAppKitFrame: screenFrame, primaryScreenHeight: primaryScreenHeight)
        if let front = windows.first(where: { $0.quartzRect.contains(quartz) }) {
            let window = CoordinateConverter.quartzToViewLocal(
                quartzRect: front.quartzRect, screenAppKitFrame: screenFrame, primaryScreenHeight: primaryScreenHeight)
            guard window.insetBy(dx: -2, dy: -2).contains(rect) else { return nil }
        }
        return SnapCandidate(kind: .colorBlock, localRect: rect, label: L10n.t("Page", zh: "页面"))
    }

    func webScope(at point: CGPoint, screenFrame: CGRect, viewBounds: CGRect) -> WebScope? {
        let quartzPoint = CoordinateConverter.viewLocalToQuartz(
            localPoint: point, screenAppKitFrame: screenFrame, primaryScreenHeight: primaryScreenHeight
        )
        guard let window = windows.first(where: { $0.quartzRect.contains(quartzPoint) }) else { return nil }
        if !webWindows.contains(window.windowID) {
            if knownWebHosts[window.ownerPID] == nil {
                let identifier = NSRunningApplication(processIdentifier: window.ownerPID)?.bundleIdentifier
                knownWebHosts[window.ownerPID] = identifier == "com.openai.codex" || identifier == "com.openai.chat"
            }
            guard knownWebHosts[window.ownerPID] == true else { return nil }
        }
        let rect = CoordinateConverter.quartzToViewLocal(
            quartzRect: window.quartzRect, screenAppKitFrame: screenFrame, primaryScreenHeight: primaryScreenHeight
        ).intersection(viewBounds)
        guard rect.width >= 250, rect.height >= 200 else { return nil }
        return WebScope(windowID: window.windowID, rect: rect)
    }

    convenience init(excludingWindowNumbers: Set<Int> = []) {
        let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] ?? []
        self.init(
            windows: Self.snapshotWindows(rawList, excludingWindowNumbers: excludingWindowNumbers),
            primaryScreenHeight: NSScreen.screens.first?.frame.height ?? CGDisplayBounds(CGMainDisplayID()).height
        )
    }

    init(windows: [DetectedWindowInfo], primaryScreenHeight: CGFloat) {
        self.windows = windows
        self.primaryScreenHeight = primaryScreenHeight
    }

    static func snapshotWindows(
        _ rawList: [[String: Any]],
        excludingWindowNumbers: Set<Int>
    ) -> [DetectedWindowInfo] {
        var result: [DetectedWindowInfo] = []
        result.reserveCapacity(rawList.count)
        // Dock / Notification Center can report display-sized, clear backdrop windows above all apps.
        let appWindowLevels = CGWindowLevelForKey(.normalWindow)...CGWindowLevelForKey(.modalPanelWindow)

        for info in rawList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let windowID = info[kCGWindowNumber as String] as? CGWindowID,
                  !excludingWindowNumbers.contains(Int(windowID)),
                  let layer = info[kCGWindowLayer as String] as? Int,
                  appWindowLevels.contains(CGWindowLevel(layer)),
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }

            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01,
                  rect.width >= 20,
                  rect.height >= 20
            else { continue }

            let ownerName = (info[kCGWindowOwnerName as String] as? String) ?? ""
            if ownerName == "Window Server" {
                continue
            }
            let title = (info[kCGWindowName as String] as? String) ?? ""
            result.append(DetectedWindowInfo(
                windowID: windowID,
                ownerPID: pid,
                ownerName: ownerName,
                title: title,
                quartzRect: rect,
                layer: layer
            ))
        }
        return result
    }

    func dominantAppInfo(forQuartzRect rect: CGRect) -> SourceAppInfo? {
        let area = rect.width * rect.height
        guard !rect.isEmpty, area.isFinite, area > 0 else { return nil }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ignored: Set<String> = [
            "dock", "windowserver", "window server", "desktop", "wallpaper",
            "notificationcenter", "notification center", "systemuiserver", "control center", "controlcenter"
        ]
        var uncovered = [rect]
        var visibleArea: [pid_t: CGFloat] = [:]

        // 按前后顺序扣除已覆盖部分，避免后方全屏窗口重复计入前景面积。
        for win in windows {
            guard win.ownerPID > 0, win.ownerPID != ownPID, win.layer >= 0,
                  win.quartzRect.intersects(rect) else { continue }
            let owner = win.ownerName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !owner.isEmpty, !ignored.contains(owner.lowercased()) else { continue }

            var remaining: [CGRect] = []
            for part in uncovered {
                let hit = part.intersection(win.quartzRect)
                guard !hit.isEmpty else {
                    remaining.append(part)
                    continue
                }
                visibleArea[win.ownerPID, default: 0] += hit.width * hit.height
                var middle = part
                let margins: [(CGRectEdge, CGFloat)] = [
                    (.minYEdge, hit.minY - part.minY),
                    (.maxYEdge, part.maxY - hit.maxY),
                    (.minXEdge, hit.minX - part.minX),
                    (.maxXEdge, part.maxX - hit.maxX)
                ]
                for (edge, amount) in margins where amount > 0 {
                    let split = middle.divided(atDistance: amount, from: edge)
                    remaining.append(split.slice)
                    middle = split.remainder
                }
            }

            // 同一进程的可见区域合计达到 55% 后，其他应用已不可能超过它。
            if visibleArea[win.ownerPID, default: 0] / area >= 0.55 {
                let app = NSRunningApplication(processIdentifier: win.ownerPID)
                let name = app?.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return SourceAppInfo(name: name.isEmpty ? owner : name, bundleID: app?.bundleIdentifier)
            }
            uncovered = remaining
            if uncovered.isEmpty { break }
        }
        return nil
    }

    /// 保留从小到大的候选，供悬停选择与主动切换各取所需。
    func detectHierarchy(
        at localPoint: CGPoint,
        screenFrame: CGRect,
        viewBounds: CGRect,
        enableWindowSnap: Bool,
        enableElementSnap: Bool
    ) -> [SnapCandidate] {
        guard enableWindowSnap || enableElementSnap else { return [] }

        let quartzPoint = CoordinateConverter.viewLocalToQuartz(
            localPoint: localPoint,
            screenAppKitFrame: screenFrame,
            primaryScreenHeight: primaryScreenHeight
        )

        var chain: [SnapCandidate] = []

        if let hitWindow = windows.first(where: { $0.quartzRect.contains(quartzPoint) }) {
            let winLocal = CoordinateConverter.quartzToViewLocal(
                quartzRect: hitWindow.quartzRect,
                screenAppKitFrame: screenFrame,
                primaryScreenHeight: primaryScreenHeight
            ).intersection(viewBounds)

            let winName = hitWindow.ownerName.isEmpty ? L10n.t("Window", zh: "窗口") : hitWindow.ownerName
            let coversDisplay = winLocal.insetBy(dx: -1, dy: -1).contains(viewBounds)
            if enableElementSnap && AXIsProcessTrusted() {
                let now = CFAbsoluteTimeGetCurrent()
                let movedEnough = hypot(localPoint.x - lastAXPoint.x, localPoint.y - lastAXPoint.y) >= 3
                if lastAXWindowID != hitWindow.windowID || (movedEnough && now - lastAXQueryTime >= 0.04) {
                    lastAXWindowID = hitWindow.windowID
                    lastAXQueryTime = now
                    lastAXPoint = localPoint
                    let hierarchy = queryAXHierarchyChain(
                        pid: hitWindow.ownerPID,
                        ownerName: hitWindow.ownerName,
                        quartzPoint: quartzPoint,
                        screenFrame: screenFrame,
                        viewBounds: viewBounds,
                        windowLocalRect: winLocal
                    )
                    cachedAXChain = hierarchy.candidates
                    if hierarchy.containsWebArea { webWindows.insert(hitWindow.windowID) }
                }
                for item in cachedAXChain where item.localRect.contains(localPoint) {
                    appendIfDistinct(item, to: &chain)
                }
            }

            if enableElementSnap && !coversDisplay &&
                hitWindow.layer == 0 && winLocal.height > 120 &&
                !chain.contains(where: { $0.kind == .content }) {
                let contentRect = CGRect(
                    x: winLocal.minX,
                    y: winLocal.minY + 28,
                    width: winLocal.width,
                    height: winLocal.height - 28
                )
                if contentRect.contains(localPoint) {
                    appendIfDistinct(SnapCandidate(kind: .content, localRect: contentRect, label: winName), to: &chain)
                }
            }
            if enableWindowSnap && !coversDisplay {
                appendIfDistinct(SnapCandidate(kind: .window, localRect: winLocal, label: winName), to: &chain)
            }
        }

        return chain.sorted { $0.localRect.width * $0.localRect.height < $1.localRect.width * $1.localRect.height }
    }

    private func appendIfDistinct(_ candidate: SnapCandidate, to list: inout [SnapCandidate]) {
        let r = candidate.localRect
        guard r.width >= 12 && r.height >= 12 else { return }
        let duplicate = list.contains { existing in
            let e = existing.localRect
            return abs(e.minX - r.minX) < 3.5 &&
                abs(e.minY - r.minY) < 3.5 &&
                abs(e.width - r.width) < 3.5 &&
                abs(e.height - r.height) < 3.5
        }
        if !duplicate {
            list.append(candidate)
        }
    }

    private func queryAXHierarchyChain(
        pid: pid_t,
        ownerName: String,
        quartzPoint: CGPoint,
        screenFrame: CGRect,
        viewBounds: CGRect,
        windowLocalRect: CGRect
    ) -> (candidates: [SnapCandidate], containsWebArea: Bool) {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.08)
        var hitRef: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(
            appElement,
            Float(quartzPoint.x),
            Float(quartzPoint.y),
            &hitRef
        )
        guard err == .success, var current = hitRef else { return ([], false) }

        var results: [SnapCandidate] = []
        var containsWebArea = false
        let contentRoles: Set<String> = ["AXScrollArea", "AXWebArea", "AXSplitGroup", "AXTabGroup", "AXTextArea", "AXTable", "AXOutline"]

        for _ in 0..<12 {
            let role = axStringAttribute(current, kAXRoleAttribute) ?? "AXElement"
            if role == "AXWebArea" { containsWebArea = true }
            if let rect = axElementFrame(current) {
                let local = CoordinateConverter.quartzToViewLocal(
                    quartzRect: rect,
                    screenAppKitFrame: screenFrame,
                    primaryScreenHeight: primaryScreenHeight
                ).intersection(viewBounds).intersection(windowLocalRect)

                if local.width >= 16 && local.height >= 16 {
                    let sameAsWindow = abs(local.width - windowLocalRect.width) < 4
                        && abs(local.height - windowLocalRect.height) < 4
                    if !sameAsWindow {
                        let shortRole = role.replacingOccurrences(of: "AX", with: "")
                        let kind: SnapCandidate.Kind = contentRoles.contains(role) ? .content : .element
                        let label = ownerName.isEmpty ? shortRole : "\(ownerName) · \(shortRole)"
                        appendIfDistinct(SnapCandidate(kind: kind, localRect: local, label: label, role: role), to: &results)
                    }
                }
            }
            var parentRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentRef) == .success,
                  let parent = parentRef,
                  CFGetTypeID(parent) == AXUIElementGetTypeID()
            else { break }
            current = parent as! AXUIElement
        }
        return (results, containsWebArea)
    }

    private func axElementFrame(_ element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef,
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID()
        else { return nil }

        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz),
              sz.width > 0, sz.height > 0
        else { return nil }

        return CGRect(origin: pt, size: sz)
    }

    private func axStringAttribute(_ element: AXUIElement, _ attr: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }
}
