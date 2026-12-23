import Foundation
import AppKit
import ScreenCaptureKit
import CoreGraphics
import SnapPinCore

/// 单块显示器的冻结截图上下文
struct DisplayCapture: @unchecked Sendable {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let scaleFactor: CGFloat
    let cgImage: CGImage
    let nsImage: NSImage
    let pixelBuffer: PixelBuffer?
}

/// 基于 ScreenCaptureKit 的现代多显示器原生 Retina 截图服务
enum ScreenCaptureService {
    enum CaptureError: LocalizedError {
        case noShareableDisplays
        case captureFailed(String)

        var errorDescription: String? {
            switch self {
            case .noShareableDisplays:
                return L10n.t("No display available for capture. Check Screen Recording permission.", zh: "未找到可截取的显示器，请检查「屏幕录制」权限设置。")
            case .captureFailed(let msg):
                return L10n.t("Capture failed. \(msg)", zh: "截屏失败：\(msg)")
            }
        }
    }

    /// 同时冻结并截取全部已连接显示器的高清画面
    /// - Parameters:
    ///   - includeCursor: 是否包含鼠标指针
    ///   - excludedWindowNumbers: 需排除的窗口编号（例如我们自己的设置/历史/提示窗口；保留已有贴图窗口以便二次截屏）
    static func captureAllDisplays(
        includeCursor: Bool,
        excludedWindowNumbers: Set<Int> = []
    ) async throws -> [DisplayCapture] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard !content.displays.isEmpty else {
            throw CaptureError.noShareableDisplays
        }

        let scWindowsToExclude = content.windows.filter { excludedWindowNumbers.contains(Int($0.windowID)) }

        struct ScreenEntry: @unchecked Sendable {
            let screen: NSScreen
            let displayID: CGDirectDisplayID
            let frame: CGRect
            let scale: CGFloat
            let scDisplay: SCDisplay
        }

        let entries: [ScreenEntry] = await MainActor.run {
            var result: [ScreenEntry] = []
            for screen in NSScreen.screens {
                guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    continue
                }
                let displayID = CGDirectDisplayID(num.uint32Value)
                if let matched = content.displays.first(where: { $0.displayID == displayID }) {
                    result.append(ScreenEntry(
                        screen: screen,
                        displayID: displayID,
                        frame: screen.frame,
                        scale: screen.backingScaleFactor,
                        scDisplay: matched
                    ))
                }
            }
            return result
        }

        guard !entries.isEmpty else {
            throw CaptureError.noShareableDisplays
        }

        return try await withThrowingTaskGroup(of: DisplayCapture?.self) { group in
            for entry in entries {
                group.addTask {
                    let filter = SCContentFilter(
                        display: entry.scDisplay,
                        excludingWindows: scWindowsToExclude
                    )
                    let config = SCStreamConfiguration()
                    config.width = max(Int((entry.frame.width * entry.scale).rounded()), 1)
                    config.height = max(Int((entry.frame.height * entry.scale).rounded()), 1)
                    config.scalesToFit = false
                    config.showsCursor = includeCursor
                    config.captureResolution = .best
                    config.pixelFormat = kCVPixelFormatType_32BGRA

                    let cgImage = try await SCScreenshotManager.captureImage(
                        contentFilter: filter,
                        configuration: config
                    )
                    let nsImage = NSImage(cgImage: cgImage, size: entry.frame.size)
                    let buffer = PixelBuffer(cgImage: cgImage)
                    return DisplayCapture(
                        screen: entry.screen,
                        displayID: entry.displayID,
                        screenFrame: entry.frame,
                        scaleFactor: entry.scale,
                        cgImage: cgImage,
                        nsImage: nsImage,
                        pixelBuffer: buffer
                    )
                }
            }

            var captures: [DisplayCapture] = []
            for try await cap in group {
                if let cap {
                    captures.append(cap)
                }
            }
            if captures.isEmpty {
                throw CaptureError.captureFailed(L10n.t("Could not retrieve the display image", zh: "未能获取显示器像素图像"))
            }
            return captures
        }
    }
}
