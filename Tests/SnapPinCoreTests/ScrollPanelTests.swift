import AppKit
import XCTest
@testable import SnapPin

final class ScrollPanelTests: XCTestCase {
    func testPlacementUsesAllFourSidesWithinVisibleScreen() {
        let screen = CGRect(x: -1440, y: -150, width: 1440, height: 825)
        for region in [
            CGRect(x: -1420, y: -100, width: 950, height: 700),
            CGRect(x: -1000, y: -100, width: 980, height: 700),
            CGRect(x: -1400, y: -130, width: 1390, height: 300),
            CGRect(x: -1400, y: 340, width: 1390, height: 300)
        ] {
            let panel = ScrollPanelLayout.placement(beside: region, visible: screen)
            XCTAssertTrue(screen.contains(panel))
            XCTAssertFalse(region.intersects(panel))
            XCTAssertEqual(panel.size, ScrollPanelLayout.size)
        }
        let full = ScrollPanelLayout.placement(beside: screen, visible: screen)
        XCTAssertTrue(screen.contains(full))
        XCTAssertEqual(full.maxX, screen.maxX)
    }

    func testScrollTargetAvoidsPanelAndStopsWhenCovered() throws {
        let region = CGRect(x: -950, y: 200, width: 720, height: 600)
        let panel = CGRect(x: -660, y: 300, width: 258, height: 360)
        let point = try XCTUnwrap(ScrollPanelLayout.scrollPoint(in: region, avoiding: panel))
        XCTAssertTrue(region.contains(point))
        XCTAssertFalse(panel.insetBy(dx: -12, dy: -12).contains(point))
        XCTAssertNil(ScrollPanelLayout.scrollPoint(in: panel.insetBy(dx: 10, dy: 10), avoiding: panel))
        XCTAssertEqual(ScrollPanelLayout.scrollPoint(in: region, avoiding: CGRect(x: 50, y: 0, width: 258, height: 360)),
                       CGPoint(x: region.midX, y: region.midY))
    }

    @MainActor
    func testPanelRemainsAboveMaskAndReceivesDragResetAndEscape() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true" || env["PEEKAT_RUN_WINDOW_TESTS"] == "1" else {
            throw XCTSkip("Requires an isolated desktop for the visible scroll panels")
        }
        let app = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("No window server") }
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 800, height: 480, bitsPerComponent: 8,
                                        bytesPerRow: 3200, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(gray: 0.95, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 480))
        let image = try XCTUnwrap(ctx.makeImage())
        let capture = DisplayCapture(screen: screen, displayID: 0, screenFrame: CGRect(
            origin: screen.visibleFrame.origin, size: CGSize(width: 800, height: 480)),
            scaleFactor: 1, cgImage: image, nsImage: NSImage(cgImage: image, size: .zero), pixelBuffer: nil)
        let controller = ScrollingCaptureController.shared
        controller.beginSession(displayCapture: capture, localRect: CGRect(x: 40, y: 40, width: 400, height: 400))
        let panels = app.windows.compactMap { $0 as? ScrollSessionPanel }.filter(\.isVisible)
        defer { panels.first?.cancelOperation(nil) }
        XCTAssertEqual(panels.count, 2)
        let panel = try XCTUnwrap(panels.first { $0.isFloatingPanel })
        let mask = try XCTUnwrap(panels.first { !$0.isFloatingPanel })
        XCTAssertGreaterThan(panel.level.rawValue, mask.level.rawValue)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.hidesOnDeactivate)
        let view = try XCTUnwrap(panel.contentView)
        view.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        let start = panel.frame
        XCTAssertEqual(start.size, ScrollPanelLayout.size)
        func event(_ type: NSEvent.EventType, x: CGFloat, clicks: Int = 1) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: start.height - 24),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
        }
        let title = view.superview!.convert(CGPoint(x: 42, y: start.height - 24), from: nil)
        XCTAssertTrue(view.hitTest(title) is ScrollGripView)
        XCTAssertFalse(view.hitTest(view.superview!.convert(CGPoint(x: start.width - 22, y: start.height - 24), from: nil)) is ScrollGripView)
        panel.sendEvent(try event(.leftMouseDown, x: 42))
        panel.sendEvent(try event(.leftMouseDragged, x: 12))
        panel.sendEvent(try event(.leftMouseUp, x: 12))
        XCTAssertNotEqual(start, panel.frame)
        panel.sendEvent(try event(.leftMouseDown, x: 42, clicks: 2))
        XCTAssertEqual(start, panel.frame)
        panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)))
        XCTAssertFalse(controller.isActive)
        XCTAssertFalse(mask.isVisible)
        XCTAssertFalse(panel.isVisible)
    }
}

extension ScrollPanelTests {
    func testNoMotionIsNotCompletion() {
        var pacing = ScrollCapturePacing()
        XCTAssertEqual(pacing.observe(.unchanged, automatic: true, now: 0), .scroll)
        for tick in 1...16 {
            XCTAssertEqual(pacing.observe(.noFrame, automatic: true, now: Double(tick) * ScrollCapturePacing.tick), .wait)
        }
        XCTAssertEqual(pacing.observe(.unchanged, automatic: true, now: 1.1), .checkRegion)
    }

    func testOnlyConfirmedMotionCanFinishAndResume() {
        var pacing = ScrollCapturePacing()
        XCTAssertEqual(pacing.observe(.unchanged, automatic: true, now: 0), .scroll)
        XCTAssertEqual(pacing.observe(.joined, automatic: true, now: 0.2), .wait)
        XCTAssertEqual(pacing.observe(.noFrame, automatic: true, now: 0.26), .scroll)
        XCTAssertEqual(pacing.observe(.unchanged, automatic: true, now: 0.7), .wait)
        XCTAssertEqual(pacing.observe(.noFrame, automatic: true, now: 1.4), .ready)
        pacing.resume(now: 4)
        XCTAssertEqual(pacing.observe(.unchanged, automatic: true, now: 4.2), .scroll)
        XCTAssertEqual(pacing.observe(.joined, automatic: false, now: 4.4), .wait)
        XCTAssertEqual(pacing.observe(.noFrame, automatic: false, now: 9), .wait)
    }

    func testAdaptiveSpeedKeepsOverlapAndSlowsAfterAmplification() {
        var pacing = ScrollCapturePacing()
        XCTAssertEqual(pacing.stepPoints(height: 750), 187)
        for _ in 0..<5 { pacing.adjustStep(addedPixels: 375, viewportHeight: 1500) }
        XCTAssertEqual(pacing.stepPoints(height: 750), 247)
        XCTAssertEqual(pacing.stepPoints(height: 1400), 320)
        pacing.adjustStep(addedPixels: 840, viewportHeight: 1500)
        XCTAssertLessThan(pacing.stepPoints(height: 750), 150)
        XCTAssertLessThanOrEqual(pacing.stepPoints(height: 120), 40)
        XCTAssertGreaterThan(ScrollCapturePacing.quietPeriod, 1 / Double(ScrollCapturePacing.streamFPS))
    }

    func testUncertainSeamNeverTriggersAnotherScroll() {
        var pacing = ScrollCapturePacing()
        XCTAssertEqual(pacing.observe(.noFrame, automatic: false, now: 0), .wait)
        XCTAssertEqual(pacing.observe(.unmatched, automatic: true, now: 0.1), .wait)
        XCTAssertEqual(pacing.stepPoints(height: 800), 100)
        XCTAssertEqual(pacing.observe(.noFrame, automatic: true, now: 1), .wait)
        XCTAssertEqual(pacing.observe(.noFrame, automatic: true, now: 1.2), .checkOverlap)
        pacing.resume(now: 2)
        XCTAssertEqual(pacing.observe(.noFrame, automatic: true, now: 2.2), .wait)
        XCTAssertEqual(pacing.observe(.joined, automatic: true, now: 2.3), .wait)
        XCTAssertEqual(pacing.observe(.noFrame, automatic: true, now: 2.4), .scroll)
    }
}
