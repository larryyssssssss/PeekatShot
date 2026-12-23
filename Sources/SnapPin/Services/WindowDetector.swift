import Foundation
import AppKit
import CoreGraphics
import ApplicationServices
import SnapPinCore

/// 单个可见窗口的静态快照（Quartz 坐标系：主屏左上角原点，Y 轴向下）
struct DetectedWindowInfo: Sendable {
    let windowID: CGWindowID
    let ownerPID: pid_t
    let ownerName: String
    let title: String
    let quartzRect: CGRect
    let layer: Int
}

/// 智能自动对焦候选区域（支持子控件 → 内容区 → 窗口边框 → 全屏多层级切换）
struct SnapCandidate: Equatable {
    enum Kind {
        case element
        case content
        case window
        case screen

        var title: String {
            switch self {
            case .element: return L10n.t("Element", zh: "控件")
            case .content: return L10n.t("Content Area", zh: "内容区")
            case .window: return L10n.t("Window", zh: "窗口")
            case .screen: return L10n.t("Full Screen", zh: "全屏")
            }
        }
    }
    let kind: Kind
    let localRect: CGRect
    let label: String
}

/// 窗口级（CGWindowListCopyWindowInfo）与多层级控件/内容区（AXUIElement）智能对焦引擎
final class WindowDetector {
    private let windows: [DetectedWindowInfo]
    private let primaryScreenHeight: CGFloat
    private var lastAXQueryTime: CFAbsoluteTime = 0
    private var lastAXPoint: CGPoint = .zero
    private var cachedAXChain: [SnapCandidate] = []

    init(excludingWindowNumbers: Set<Int> = []) {
        self.primaryScreenHeight = NSScreen.screens.first?.frame.height
            ?? CGDisplayBounds(CGMainDisplayID()).height
        self.windows = Self.snapshotWindows(excludingWindowNumbers: excludingWindowNumbers)
    }

    private static func snapshotWindows(excludingWindowNumbers: Set<Int>) -> [DetectedWindowInfo] {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        var result: [DetectedWindowInfo] = []
        result.reserveCapacity(rawList.count)

        for info in rawList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let windowID = info[kCGWindowNumber as String] as? CGWindowID,
                  !excludingWindowNumbers.contains(Int(windowID)),
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }

            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01,
                  rect.width >= 20,
                  rect.height >= 20,
                  layer >= 0 && layer <= 25
            else { continue }

            let ownerName = (info[kCGWindowOwnerName as String] as? String) ?? ""
            if ownerName == "Window Server" || (ownerName == "Dock" && layer > 20) {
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

    /// 返回当前光标下由内到外去重排序的对焦层级链：[子控件, 父容器/内容区, 窗口整体, 全屏]
    /// 用户可通过鼠标滚轮或 Tab 在各层级间平滑切换，按空格锁定对焦框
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

            // 1. 若开启控件级吸附且具备辅助功能权限，穿透全屏遮罩向上追溯完整 AX 父子层级链
            if enableElementSnap && AXIsProcessTrusted() {
                let now = CFAbsoluteTimeGetCurrent()
                let movedEnough = hypot(localPoint.x - lastAXPoint.x, localPoint.y - lastAXPoint.y) >= 3
                if movedEnough && (now - lastAXQueryTime) >= 0.04 {
                    lastAXQueryTime = now
                    lastAXPoint = localPoint
                    cachedAXChain = queryAXHierarchyChain(
                        pid: hitWindow.ownerPID,
                        ownerName: hitWindow.ownerName,
                        quartzPoint: quartzPoint,
                        screenFrame: screenFrame,
                        viewBounds: viewBounds,
                        windowLocalRect: winLocal
                    )
                }
                for item in cachedAXChain where item.localRect.contains(localPoint) {
                    appendIfDistinct(item, to: &chain)
                }
            }

            // 2. 窗口本身（及若无 AX 时的内容区估算）
            if enableWindowSnap && winLocal.width >= 10 && winLocal.height >= 10 {
                let winName = hitWindow.ownerName.isEmpty ? L10n.t("Window", zh: "窗口") : hitWindow.ownerName
                // 对于高窗口且尚未采集到内容区时，提供一个扣除 28pt 系统标题栏的「内容区」候选
                if hitWindow.layer == 0 && winLocal.height > 120 && !chain.contains(where: { $0.kind == .content }) {
                    let contentRect = CGRect(
                        x: winLocal.minX,
                        y: winLocal.minY + 28,
                        width: winLocal.width,
                        height: winLocal.height - 28
                    ).intersection(viewBounds)
                    if contentRect.contains(localPoint) {
                        appendIfDistinct(
                            SnapCandidate(kind: .content, localRect: contentRect, label: winName),
                            to: &chain
                        )
                    }
                }
                appendIfDistinct(
                    SnapCandidate(kind: .window, localRect: winLocal, label: winName),
                    to: &chain
                )
            }
        }

        // 3. 最外层兜底：整块屏幕
        appendIfDistinct(
            SnapCandidate(kind: .screen, localRect: viewBounds, label: L10n.t("Current Display", zh: "当前屏幕")),
            to: &chain
        )

        // 按面积由小到大排序（0 = 最精细子控件，末尾 = 窗口/全屏）
        chain.sort { ($0.localRect.width * $0.localRect.height) < ($1.localRect.width * $1.localRect.height) }
        return chain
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
    ) -> [SnapCandidate] {
        let appElement = AXUIElementCreateApplication(pid)
        var hitRef: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(
            appElement,
            Float(quartzPoint.x),
            Float(quartzPoint.y),
            &hitRef
        )
        guard err == .success, var current = hitRef else { return [] }

        var results: [SnapCandidate] = []
        let contentRoles: Set<String> = ["AXScrollArea", "AXWebArea", "AXSplitGroup", "AXTabGroup", "AXTextArea", "AXTable", "AXOutline"]

        for _ in 0..<7 {
            if let rect = axElementFrame(current) {
                let local = CoordinateConverter.quartzToViewLocal(
                    quartzRect: rect,
                    screenAppKitFrame: screenFrame,
                    primaryScreenHeight: primaryScreenHeight
                ).intersection(viewBounds)

                if local.width >= 16 && local.height >= 16 {
                    let sameAsWindow = abs(local.width - windowLocalRect.width) < 4
                        && abs(local.height - windowLocalRect.height) < 4
                    if !sameAsWindow {
                        let role = axStringAttribute(current, kAXRoleAttribute) ?? "AXElement"
                        let shortRole = role.replacingOccurrences(of: "AX", with: "")
                        let kind: SnapCandidate.Kind = contentRoles.contains(role) ? .content : .element
                        let label = ownerName.isEmpty ? shortRole : "\(ownerName) · \(shortRole)"
                        appendIfDistinct(
                            SnapCandidate(kind: kind, localRect: local, label: label),
                            to: &results
                        )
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
        return results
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
