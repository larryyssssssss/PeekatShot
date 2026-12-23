import AppKit
import XCTest
@testable import SnapPin
@testable import SnapPinCore

final class CaptureInteractionTests: XCTestCase {
    func testPageSectionsSeparateMessageReplyAndChangesCard() {
        let message = CGRect(x: 320, y: 90, width: 570, height: 105)
        let changes = CGRect(x: 103, y: 445, width: 786, height: 205)
        let editor = CGRect(x: 103, y: 727, width: 786, height: 72)
        let nestedCard = changes.insetBy(dx: 8, dy: 5)
        let duplicateWrapper = CGRect(x: 96, y: 222, width: 806, height: 436)
        let frames: [(CGFloat, CGFloat, CGFloat)] = [
            (340, 107, 480), (340, 132, 445), (340, 156, 362),
            (103, 231, 120),
            (103, 268, 482), (103, 296, 420), (103, 335, 536), (103, 365, 450), (103, 405, 238),
            (126, 463, 130), (126, 515, 325), (126, 545, 348), (126, 577, 358), (126, 611, 148),
            (126, 745, 100)
        ]
        let lines = frames.map { CGRect(x: $0.0, y: $0.1, width: $0.2, height: 17) }
        let regions = VisualSnapRegions.blocks(
            in: CGSize(width: 1000, height: 810),
            outlines: [duplicateWrapper, editor, nestedCard, message, changes], textLines: lines
        )
        XCTAssertEqual(regions.count, 3)
        XCTAssertEqual(regions.first, message)
        XCTAssertEqual(regions.last, changes)
        XCTAssertTrue(regions.contains { $0.contains(CGPoint(x: 140, y: 370)) })
        XCTAssertFalse(regions.contains { $0.contains(CGPoint(x: 130, y: 238)) })
        XCTAssertFalse(regions.contains { $0.contains(CGPoint(x: 140, y: 755)) })
    }

    func testPageSectionIncludesChangesRowsBelowABorderedHeader() {
        let header = CGRect(x: 100, y: 120, width: 640, height: 68)
        let lines = [
            CGRect(x: 120, y: 130, width: 150, height: 15),
            CGRect(x: 120, y: 162, width: 320, height: 16),
            CGRect(x: 120, y: 195, width: 305, height: 16),
            CGRect(x: 120, y: 226, width: 319, height: 16),
            CGRect(x: 120, y: 257, width: 285, height: 16)
        ]
        let regions = VisualSnapRegions.blocks(in: CGSize(width: 900, height: 750), outlines: [header], textLines: lines)
        XCTAssertEqual(regions, [CGRect(x: 100, y: 120, width: 640, height: 161)])
    }

    func testHoverPrefersUsefulSectionsOverSmallOrLeafTargets() {
        func target(_ kind: SnapCandidate.Kind, role: String, width: CGFloat, height: CGFloat) -> SnapCandidate {
            SnapCandidate(kind: kind, localRect: CGRect(x: 0, y: 0, width: width, height: height), label: role, role: role)
        }
        let text = target(.element, role: "AXStaticText", width: 400, height: 120)
        let header = target(.element, role: "AXButton", width: 293, height: 28)
        let smallGroup = target(.element, role: "AXGroup", width: 200, height: 100)
        let list = target(.content, role: "AXOutline", width: 600, height: 350)
        let sidebar = target(.element, role: "AXGroup", width: 245, height: 430)
        let window = target(.window, role: "AXWindow", width: 700, height: 450)
        XCTAssertEqual([text, header, smallGroup, list, window].first(where: \.isAutomaticTarget), list)
        XCTAssertTrue(sidebar.isAutomaticTarget)
        XCTAssertTrue(window.isAutomaticTarget)
    }

    @MainActor
    func testExactSizePreviewsInputAndCancelsWithoutChangingSelection() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Requires AppKit display") }
        let frame = CGRect(x: screen.frame.minX, y: screen.frame.minY, width: 800, height: 600)
        let context = try XCTUnwrap(CGContext(data: nil, width: 800, height: 600,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let capture = DisplayCapture(screen: screen, displayID: 42, screenFrame: frame,
            scaleFactor: 1, cgImage: image, nsImage: NSImage(cgImage: image, size: frame.size), pixelBuffer: nil)
        let overlay = CaptureOverlayWindow(capture: capture, detector: WindowDetector(windows: [],
            primaryScreenHeight: screen.frame.height), mode: .standard, onActivateScreen: { _ in }, onComplete: { _ in })
        defer { overlay.close() }
        let canvas = overlay.canvasView
        func key(_ text: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: overlay.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        }
        func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) throws -> NSEvent {
            let location = canvas.convert(CGPoint(x: x, y: y), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location,
                modifierFlags: [], timestamp: 0, windowNumber: overlay.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }
        overlay.orderFrontRegardless()
        canvas.keyDown(with: try key("a", code: 0, modifiers: .command))
        canvas.keyDown(with: try key("d", code: 2))
        let editor = try XCTUnwrap(canvas.subviews.compactMap { $0 as? CaptureSizeEditor }.first)
        let fields = editor.subviews.compactMap { $0 as? NSTextField }.filter(\.isEditable)
        let widthField = try XCTUnwrap(fields.first)
        widthField.stringValue = "420"
        editor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: widthField))
        XCTAssertEqual(editor.previewRect.size, CGSize(width: 420, height: 600))
        widthField.stringValue = ""
        editor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: widthField))
        XCTAssertEqual(editor.previewRect.width, 420)

        XCTAssertTrue(editor.control(widthField, textView: NSTextView(),
            doCommandBy: #selector(NSResponder.moveUp(_:))))
        XCTAssertEqual(editor.previewRect.width, 421)
        XCTAssertEqual(widthField.stringValue, "421")

        canvas.mouseDown(with: try mouse(.leftMouseDown, x: 421, y: 599))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, x: 540, y: 460))
        canvas.mouseUp(with: try mouse(.leftMouseUp, x: 540, y: 460))
        XCTAssertEqual(editor.previewRect.size, CGSize(width: 540, height: 460))
        XCTAssertEqual(fields.map(\.stringValue), ["540", "460"])

        let panelFrame = editor.frame
        let titlePoint = CGPoint(x: panelFrame.midX, y: panelFrame.minY + 18)
        editor.mouseDown(with: try mouse(.leftMouseDown, x: titlePoint.x, y: titlePoint.y))
        editor.mouseDragged(with: try mouse(.leftMouseDragged, x: titlePoint.x + 30, y: titlePoint.y + 20))
        editor.mouseUp(with: try mouse(.leftMouseUp, x: titlePoint.x + 30, y: titlePoint.y + 20))
        XCTAssertEqual(editor.frame, panelFrame.offsetBy(dx: 30, dy: 20))
        XCTAssertEqual(editor.previewRect.size, CGSize(width: 540, height: 460))
        canvas.handleEscapeKey()

        let previousContext = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        canvas.draw(canvas.bounds)
        NSGraphicsContext.current = previousContext
        canvas.mouseDown(with: try mouse(.leftMouseDown, x: 30, y: 15))
        let reopened = try XCTUnwrap(canvas.subviews.compactMap { $0 as? CaptureSizeEditor }.first)
        XCTAssertEqual(reopened.previewRect.size, frame.size)
        let heightField = try XCTUnwrap(reopened.subviews.compactMap { $0 as? NSTextField }.filter(\.isEditable).last)
        heightField.stringValue = "280"
        reopened.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: heightField))
        reopened.onFinish?(true)
        canvas.keyDown(with: try key("d", code: 2))
        let applied = try XCTUnwrap(canvas.subviews.compactMap { $0 as? CaptureSizeEditor }.first)
        XCTAssertEqual(applied.previewRect.size, CGSize(width: 800, height: 280))
    }

    func testSystemBackdropsDoNotOccludeFrontWindowAndHoverPrefersSmallerRegion() {
        func row(_ id: Int, pid: Int, name: String, layer: Int, rect: CGRect) -> [String: Any] {
            [
                kCGWindowNumber as String: NSNumber(value: id),
                kCGWindowOwnerPID as String: NSNumber(value: pid),
                kCGWindowOwnerName as String: name,
                kCGWindowLayer as String: layer,
                kCGWindowBounds as String: rect.dictionaryRepresentation
            ]
        }
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let front = CGRect(x: 100, y: 150, width: 300, height: 240)
        let rear = CGRect(x: 280, y: 180, width: 500, height: 450)
        let windows = WindowDetector.snapshotWindows([
            row(20, pid: 8, name: "通知中心", layer: 21, rect: screen),
            row(21, pid: 9, name: "程序坞", layer: 20, rect: screen),
            row(22, pid: 10, name: "TextEdit", layer: 0, rect: front),
            row(23, pid: 11, name: "访达", layer: 0, rect: rear)
        ], excludingWindowNumbers: [])
        XCTAssertEqual(windows.map(\.windowID), [22, 23])

        let detector = WindowDetector(windows: windows, primaryScreenHeight: screen.height)
        func targets(at point: CGPoint, elements: Bool = true) -> [SnapCandidate] {
            detector.detectHierarchy(at: point, screenFrame: screen, viewBounds: screen,
                                     enableWindowSnap: true, enableElementSnap: elements)
        }
        XCTAssertEqual(targets(at: CGPoint(x: 320, y: 200)).map(\.kind), [.content, .window])
        XCTAssertEqual(targets(at: CGPoint(x: 320, y: 200), elements: false).first?.localRect, front)
        XCTAssertEqual(targets(at: CGPoint(x: 320, y: 160)).first?.localRect, front)
        XCTAssertEqual(targets(at: CGPoint(x: 650, y: 350)).last?.localRect, rear)
        XCTAssertTrue(targets(at: CGPoint(x: 950, y: 710)).isEmpty)

        let fullWindow = DetectedWindowInfo(windowID: 24, ownerPID: 12, ownerName: "Full Screen",
                                            title: "", quartzRect: screen, layer: 0)
        let fullDetector = WindowDetector(windows: [fullWindow], primaryScreenHeight: screen.height)
        XCTAssertTrue(fullDetector.detectHierarchy(
            at: CGPoint(x: 310, y: 220), screenFrame: screen, viewBounds: screen,
            enableWindowSnap: true, enableElementSnap: false
        ).isEmpty)
    }

    @MainActor
    func testPinActionsFitOutsideTheImageAtEitherScreenEdge() throws {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let bar = CGSize(width: 120, height: 28)
        let nearTop = CGRect(x: 630, y: 510, width: 150, height: 80)
        let low = CGRect(x: 2, y: 8, width: 60, height: 32)
        let under = try XCTUnwrap(PinWindowController.actionsFrame(size: bar, outside: nearTop, within: screen))
        let above = try XCTUnwrap(PinWindowController.actionsFrame(size: bar, outside: low, within: screen))
        XCTAssertLessThan(under.maxY, nearTop.minY)
        XCTAssertGreaterThan(above.minY, low.maxY)
        XCTAssertTrue(screen.contains(above))
        XCTAssertNil(PinWindowController.actionsFrame(size: bar, outside: screen, within: screen))
    }

    func testMultilineHighlightUsesTextOrderAndOneUndo() throws {
        let rows = [
            CGRect(x: 20, y: 30, width: 220, height: 16),
            CGRect(x: 20, y: 52, width: 180, height: 16),
            CGRect(x: 20, y: 74, width: 160, height: 16),
            CGRect(x: 355, y: 52, width: 190, height: 16)
        ]
        let from = CGPoint(x: 60, y: 38)
        let to = CGPoint(x: 108, y: 82)
        let stroke = AnnotationItem(
            tool: .highlighter,
            color: RGBAColor(r: 255, g: 204, b: 0),
            points: [to, CGPoint(x: 80, y: 60), from]
        )
        let marks = StrokeSmartSnapper.snapHighlighter(stroke, textLineRects: rows)
        let bands = marks.compactMap(\.horizontalMarker)
        XCTAssertEqual(bands.map(\.minX), [60, 20, 20])
        XCTAssertEqual(bands.map(\.maxX), [240, 200, 108])
        XCTAssertEqual(bands.map(\.minY), [34, 56, 78])
        XCTAssertEqual(bands.map(\.maxY), [46, 68, 90])
        XCTAssertEqual(Set(marks.map(\.id)).count, 3)

        let document = AnnotationDocument()
        document.addOrMergeSameColorHighlighters(marks)
        XCTAssertEqual(document.items.count, 3)
        XCTAssertTrue(document.undo())
        XCTAssertTrue(document.items.isEmpty)

        var marker = try XCTUnwrap(marks.first)
        marker.setHorizontalMarker(CGRect(x: 60, y: 24, width: 180, height: 30))
        marker.translate(dx: 6, dy: 5)
        let archive = try JSONEncoder().encode(marker)
        XCTAssertEqual(try JSONDecoder().decode(AnnotationItem.self, from: archive).horizontalMarker,
                       CGRect(x: 66, y: 29, width: 180, height: 30))
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: archive) as? [String: Any])
        old.removeValue(forKey: "highlighterHeight")
        let oldArchive = try JSONSerialization.data(withJSONObject: old)
        XCTAssertEqual(try JSONDecoder().decode(AnnotationItem.self, from: oldArchive).markerHeight, 16)
    }

    func testThinMarkerCenterRemainsDraggableAndEachHeightHandleAnchorsOppositeEdge() {
        let band = CGRect(x: 20, y: 10, width: 90, height: 8)
        let bounds = CGRect(x: 0, y: 0, width: 160, height: 60)
        XCTAssertNil(MarkerHandle.hit(at: CGPoint(x: band.midX, y: band.midY), band: band))
        XCTAssertEqual(MarkerHandle.hit(at: CGPoint(x: band.midX, y: band.minY), band: band), .top)
        XCTAssertEqual(MarkerHandle.top.resize(band, by: CGPoint(x: 0, y: -20), inside: bounds),
                       CGRect(x: 20, y: 0, width: 90, height: 18))
        XCTAssertEqual(MarkerHandle.bottom.resize(band, by: CGPoint(x: 0, y: 20), inside: bounds),
                       CGRect(x: 20, y: 10, width: 90, height: 28))
    }
}
