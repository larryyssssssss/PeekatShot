import AppKit
import XCTest
@testable import SnapPin
@testable import SnapPinCore

final class AnnotationEditingTests: XCTestCase {
    func testSizePresetsHaveFiveDistinctChoicesAndUseSmallerNumberBadges() {
        for tool in AnnotationTool.allCases where tool != .select {
            XCTAssertEqual(tool.widths.count, 5, tool.rawValue)
            XCTAssertEqual(tool.widths, Array(Set(tool.widths)).sorted(), tool.rawValue)
        }
        var badge = AnnotationItem(tool: .stepNumber, color: AnnotationTool.defaultColor, lineWidth: 3.5)
        XCTAssertEqual(badge.badgeRadius, 18.3, accuracy: 0.01)
        badge.applyWidth(AnnotationTool.stepNumber.defaultWidth, viewScale: 2)
        XCTAssertEqual(badge.badgeRadius, 28) // 28-point diameter on a 2x display
        XCTAssertEqual(AnnotationTool.arrow.widths.first, 6)
    }

    func testPenOnlyAlignsAnIntentionalStrokeAlongOneTextRow() {
        let row = CGRect(x: 20, y: 20, width: 140, height: 20)
        let nextRow = row.offsetBy(dx: 0, dy: 28)
        func pen(_ points: [CGPoint]) -> AnnotationItem {
            AnnotationItem(tool: .pen, color: AnnotationTool.defaultColor, lineWidth: 3, points: points)
        }

        let underline = pen([CGPoint(x: 130, y: 35), CGPoint(x: 92, y: 37), CGPoint(x: 35, y: 36)])
        let snapped = StrokeSmartSnapper.snapIfAppropriate(underline, textLineRects: [row, nextRow])
        XCTAssertTrue(snapped.didSnapToTextLine)
        XCTAssertEqual(snapped.item.points.map(\.x), [130, 35])
        XCTAssertGreaterThan(snapped.item.startPoint.y - underline.lineWidth / 2, row.maxY)
        XCTAssertEqual(StrokeSmartSnapper.snapIfAppropriate(underline, textLineRects: []).item, underline)

        let freehand = [
            pen([CGPoint(x: 41, y: 35), CGPoint(x: 47, y: 43), CGPoint(x: 65, y: 29)]),
            pen([CGPoint(x: 24, y: 34), CGPoint(x: 60, y: 42), CGPoint(x: 115, y: 34)]),
            pen([CGPoint(x: 25, y: 36), CGPoint(x: 80, y: 36), CGPoint(x: 68, y: 36), CGPoint(x: 95, y: 36)]),
            pen([CGPoint(x: 28, y: 27), CGPoint(x: 30, y: 45), CGPoint(x: 31, y: 65)]),
            pen([CGPoint(x: 40, y: 8), CGPoint(x: 82, y: 9), CGPoint(x: 139, y: 8)]),
            pen([CGPoint(x: 110, y: 35), CGPoint(x: 160, y: 35), CGPoint(x: 205, y: 35)])
        ]
        for stroke in freehand {
            let outcome = StrokeSmartSnapper.snapIfAppropriate(stroke, textLineRects: [row, nextRow])
            XCTAssertFalse(outcome.didSnapToTextLine)
            XCTAssertEqual(outcome.item, stroke)
        }
    }

    func testWobblyUnderlineBelowTextAlignsWhenOCRFinishes() {
        let row = CGRect(x: 20, y: 20, width: 160, height: 20)
        let stroke = AnnotationItem(tool: .pen, color: AnnotationTool.defaultColor, lineWidth: 3, points: [
            CGPoint(x: 19, y: 49), CGPoint(x: 46, y: 54), CGPoint(x: 79, y: 47),
            CGPoint(x: 140, y: 53), CGPoint(x: 178, y: 52)
        ])
        let doc = AnnotationDocument()
        doc.addPenStroke(stroke, textRows: nil)
        XCTAssertEqual(doc.items, [stroke])
        XCTAssertTrue(doc.undo())

        doc.resolvePendingPenStrokes(textRows: [row])
        XCTAssertTrue(doc.items.isEmpty)
        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.items.first?.points.map(\.x), [19, 178])
        XCTAssertEqual(doc.items.first?.startPoint.y ?? 0, 42.9, accuracy: 0.001)
        XCTAssertEqual(doc.items.first?.endPoint.y, doc.items.first?.startPoint.y)
        XCTAssertTrue(doc.undo())
        XCTAssertTrue(doc.items.isEmpty)
        XCTAssertFalse(doc.canUndo)

        let edited = AnnotationDocument()
        edited.addPenStroke(stroke, textRows: nil)
        edited.translateItem(id: stroke.id, dx: 2, dy: 4)
        let moved = edited.items
        edited.resolvePendingPenStrokes(textRows: [row])
        XCTAssertEqual(edited.items, moved)
    }

    func testPenCanAlignToTextAddedInTheEditor() {
        let text = AnnotationItem(tool: .text, color: AnnotationTool.defaultColor,
            startPoint: CGPoint(x: 12, y: 20), text: "这是一行编辑器里的文字", fontSize: 20)
        let stroke = AnnotationItem(tool: .pen, color: AnnotationTool.defaultColor, lineWidth: 3, points: [
            CGPoint(x: 20, y: 51), CGPoint(x: 80, y: 55), CGPoint(x: 130, y: 51)
        ])
        let doc = AnnotationDocument(items: [text])
        doc.addPenStroke(stroke, textRows: nil)
        XCTAssertEqual(doc.items.last?.points.count, 2)
        XCTAssertLessThan(doc.items.last?.startPoint.y ?? 55, 51)
    }

    func testTextToolsExportBelowTheTopQuarterAndUnderTheRow() throws {
        let crop = CGRect(x: 0, y: 0, width: 160, height: 100)
        let row = CGRect(x: 20, y: 24, width: 120, height: 20)
        let nextRow = row.offsetBy(dx: 0, dy: 27)
        let points = [CGPoint(x: 40, y: 31), CGPoint(x: 52, y: 31)]
        let pen = AnnotationItem(tool: .pen, color: AnnotationTool.defaultColor, lineWidth: 4, points: points)
        let line = StrokeSmartSnapper.snapIfAppropriate(pen, textLineRects: [row, nextRow])
        XCTAssertTrue(line.didSnapToTextLine)
        XCTAssertGreaterThan(line.item.startPoint.y - pen.lineWidth / 2, row.maxY)
        XCTAssertLessThan(line.item.startPoint.y + pen.lineWidth / 2, nextRow.minY)

        let marker = AnnotationItem(tool: .highlighter, color: AnnotationTool.highlighter.initialColor, points: points)
        let fitted = try XCTUnwrap(StrokeSmartSnapper.snapHighlighter(marker, textLineRects: [row, nextRow]).first)
        let band = try XCTUnwrap(fitted.horizontalMarker)
        XCTAssertEqual(band, CGRect(x: 40, y: 29, width: 12, height: 15))
        let exported = try XCTUnwrap(AnnotationRenderer.exportCompositeImage(
            sourceImage: whiteImage(size: crop.size), cropLocalRect: crop, scaleFactor: 1, items: [fitted, line.item]))
        let pixels = try XCTUnwrap(PixelBuffer(cgImage: exported))
        XCTAssertEqual(pixels.colorAt(x: 46, y: 28).b, 255)
        XCTAssertLessThan(pixels.colorAt(x: 46, y: 29).b, 255)
        XCTAssertLessThan(pixels.colorAt(x: 46, y: 43).b, 255)
        XCTAssertEqual(pixels.colorAt(x: 39, y: 38).b, 255)
        XCTAssertEqual(pixels.colorAt(x: 46, y: 44).b, 255)
        XCTAssertLessThan(pixels.colorAt(x: 46, y: 47).b, 255)
    }

    func testTextHighlightKeepsBrightTextReadableOnDarkBackground() throws {
        let crop = CGRect(x: 0, y: 0, width: 120, height: 60)
        let row = CGRect(x: 12, y: 15, width: 95, height: 20)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 120, height: 60, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.translateBy(x: 0, y: crop.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(gray: 0.1, alpha: 1))
        ctx.fill(crop)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 54, y: row.minY, width: 7, height: row.height))

        let mark = AnnotationItem(tool: .highlighter, color: AnnotationTool.highlighter.initialColor,
            points: [CGPoint(x: 12, y: 25), CGPoint(x: 107, y: 25)])
        let source = try XCTUnwrap(ctx.makeImage())
        let snapped = StrokeSmartSnapper.snapHighlighter(mark, textLineRects: [row])
        let image = try XCTUnwrap(AnnotationRenderer.exportCompositeImage(
            sourceImage: source, cropLocalRect: crop, scaleFactor: 1, items: snapped))
        let pixels = try XCTUnwrap(PixelBuffer(cgImage: image))
        XCTAssertGreaterThan(pixels.colorAt(x: 36, y: 28).r, pixels.colorAt(x: 36, y: 19).r)
        XCTAssertEqual(pixels.colorAt(x: 56, y: 28), RGBAColor(r: 255, g: 255, b: 255))
    }

    func testStickerMasksCoverTheirWholeAreaAndIgnoreTheSourceColors() throws {
        let size = CGSize(width: 160, height: 100)
        let crop = CGRect(origin: .zero, size: size)
        let rect = CGRect(x: 20, y: 25, width: 120, height: 48)
        let colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 0, alpha: 1)]
        let sources = try colors.map { color in
            let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            ctx.setFillColor(color)
            ctx.fill(crop)
            return try XCTUnwrap(ctx.makeImage())
        }
        for style in MosaicSticker.styles {
            XCTAssertNotNil(MosaicSticker.image(for: style), style.rawValue)
            XCTAssertEqual(try JSONDecoder().decode(MosaicStyle.self, from: JSONEncoder().encode(style)), style)
            var mask = AnnotationItem(tool: .mosaic, color: AnnotationTool.defaultColor,
                startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY), mosaicStyle: style)
            func export(_ source: CGImage) throws -> PixelBuffer {
                let image = try XCTUnwrap(AnnotationRenderer.exportCompositeImage(
                    sourceImage: source, cropLocalRect: crop, scaleFactor: 1, items: [mask]))
                return try XCTUnwrap(PixelBuffer(cgImage: image))
            }
            mask.applyWidth(8, viewScale: 1)
            let small = try export(sources[0])
            let dark = try export(sources[1])
            let inside = (Int(rect.minY)..<Int(rect.maxY)).flatMap { y in
                (Int(rect.minX)..<Int(rect.maxX)).map { x in (x, y) }
            }
            XCTAssertTrue(inside.allSatisfy { x, y in small.colorAt(x: x, y: y) == dark.colorAt(x: x, y: y) }, style.rawValue)
            XCTAssertNotEqual(small.colorAt(x: 0, y: 0), dark.colorAt(x: 0, y: 0))
            mask.applyWidth(38, viewScale: 1)
            let large = try export(sources[0])
            XCTAssertTrue(inside.contains { x, y in small.colorAt(x: x, y: y) != large.colorAt(x: x, y: y) }, style.rawValue)
        }
    }

    func testEraserPreservesTheBaseAndOtherPartsThroughUndoAndEditableExport() throws {
        let bounds = CGRect(x: 0, y: 0, width: 160, height: 100)
        let source = try whiteImage(size: bounds.size)
        let pen = AnnotationItem(tool: .pen, color: .init(r: 255, g: 0, b: 0), lineWidth: 12,
                                 points: [CGPoint(x: 15, y: 50), CGPoint(x: 145, y: 50)])
        let doc = AnnotationDocument(items: [pen])
        var erasure = AnnotationErasure(at: CGPoint(x: 70, y: 35), radius: 7)
        erasure.points.append(CGPoint(x: 70, y: 65))
        doc.erase(erasure)
        var second = AnnotationErasure(at: CGPoint(x: 76, y: 35), radius: 7)
        second.points.append(CGPoint(x: 76, y: 65))
        doc.erase(second)
        func export(_ items: [AnnotationItem]) throws -> PixelBuffer {
            let image = try XCTUnwrap(AnnotationRenderer.exportCompositeImage(
                sourceImage: source, cropLocalRect: bounds, scaleFactor: 1, items: items))
            return try XCTUnwrap(PixelBuffer(cgImage: image))
        }
        let erased = try export(doc.items)
        XCTAssertEqual(erased.colorAt(x: 25, y: 50).g, 0)
        XCTAssertEqual(erased.colorAt(x: 73, y: 50).g, 255)
        XCTAssertEqual(erased.colorAt(x: 100, y: 50).g, 0)
        XCTAssertTrue(doc.undo())
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(try export(doc.items).colorAt(x: 73, y: 50).g, 0)
        XCTAssertTrue(doc.redo())
        XCTAssertNil(doc.hitTestTopmost(at: CGPoint(x: 70, y: 50)))
        let project = try XCTUnwrap(EditableCapture.make(source: source,
            crop: CGRect(x: 10, y: 0, width: 140, height: 100), scale: 1, items: doc.items))
        let savedItem = try XCTUnwrap(project.items.first)
        XCTAssertEqual(savedItem.erasures?.first?.points.first, CGPoint(x: 60, y: 35))
        doc.translateItem(id: pen.id, dx: 12, dy: 0)
        XCTAssertEqual(try export(doc.items).colorAt(x: 82, y: 50).g, 255)
        XCTAssertEqual(try JSONDecoder().decode(AnnotationItem.self, from: JSONEncoder().encode(savedItem)), savedItem)
    }

    func testEraserSupportsMosaicPartialEraseAndSpotlightBorderRemoval() throws {
        let bounds = CGRect(x: 0, y: 0, width: 160, height: 100)
        let source = try whiteImage(size: bounds.size)
        let mosaic = AnnotationItem(
            tool: .mosaic,
            color: .init(r: 0, g: 0, b: 0),
            lineWidth: 2,
            startPoint: CGPoint(x: 10, y: 20),
            endPoint: CGPoint(x: 70, y: 80),
            mosaicStyle: .pixelate
        )
        var spotlight = AnnotationItem(
            tool: .spotlight,
            color: .init(r: 255, g: 59, b: 48),
            lineWidth: 4,
            startPoint: CGPoint(x: 90, y: 20),
            endPoint: CGPoint(x: 150, y: 80)
        )
        spotlight.spotlightOutlineWidth = 4
        let doc = AnnotationDocument(items: [mosaic, spotlight])

        func export(_ items: [AnnotationItem]) throws -> PixelBuffer {
            let image = try XCTUnwrap(AnnotationRenderer.exportCompositeImage(
                sourceImage: source, cropLocalRect: bounds, scaleFactor: 1, items: items))
            return try XCTUnwrap(PixelBuffer(cgImage: image))
        }

        // 1. 局部擦除马赛克中部：擦过处露出压暗底图（与聚光灯外空白处同色），未擦处仍保留马赛克，且不影响聚光灯
        var mosaicErasure = AnnotationErasure(at: CGPoint(x: 40, y: 35), radius: 8)
        mosaicErasure.points.append(CGPoint(x: 40, y: 65))
        doc.erase(mosaicErasure)
        let afterMosaicErase = try export(doc.items)
        XCTAssertEqual(afterMosaicErase.colorAt(x: 40, y: 50), afterMosaicErase.colorAt(x: 5, y: 5))
        XCTAssertNotEqual(afterMosaicErase.colorAt(x: 18, y: 50), afterMosaicErase.colorAt(x: 5, y: 5))
        XCTAssertEqual(doc.items.count, 2)

        // 2. 在聚光灯内部空白处擦除，不会误删聚光灯
        let insideSpotlight = AnnotationErasure(at: CGPoint(x: 120, y: 50), radius: 6)
        doc.erase(insideSpotlight)
        XCTAssertEqual(doc.items.count, 2)

        // 3. 擦过聚光灯红框边界，整块移除聚光灯并支持撤销；此时马赛克擦除处完全恢复纯白底
        var borderErasure = AnnotationErasure(at: CGPoint(x: 90, y: 40), radius: 6)
        borderErasure.points.append(CGPoint(x: 90, y: 60))
        doc.erase(borderErasure)
        XCTAssertEqual(doc.items.count, 1)
        XCTAssertEqual(doc.items.first?.tool, AnnotationTool.mosaic)
        let afterSpotlightErase = try export(doc.items)
        XCTAssertEqual(afterSpotlightErase.colorAt(x: 40, y: 50).r, 255)
        XCTAssertLessThan(afterSpotlightErase.colorAt(x: 18, y: 50).r, 240)

        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.items.count, 2)
    }

    @MainActor
    func testCaptureClicksEditAnArrowAndAPlacedNumber() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Requires AppKit display") }
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let source = try whiteImage(size: frame.size)
        let capture = DisplayCapture(screen: screen, displayID: 42, screenFrame: frame,
            scaleFactor: 1, cgImage: source, nsImage: NSImage(cgImage: source, size: frame.size), pixelBuffer: nil)
        let canvas = CaptureCanvasView(frame: frame, capture: capture, detector: WindowDetector(), mode: .standard)
        var result: CGImage?
        canvas.onComplete = { if case .pin(let image, _) = $0 { result = image } }

        func key(_ char: String, _ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
            canvas.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: char,
                charactersIgnoringModifiers: char, isARepeat: false, keyCode: keyCode)))
        }
        func mouse(_ kind: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind,
                location: canvas.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            switch kind {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
        }
        try key("a", 0, .command)
        try key("3", 20)
        try mouse(.leftMouseDown, 100, 180)
        try mouse(.leftMouseDragged, 250, 180)
        try mouse(.leftMouseUp, 250, 180)
        try mouse(.leftMouseDown, 175, 180)
        try mouse(.leftMouseUp, 175, 180)
        try mouse(.leftMouseDown, 250, 180)
        try mouse(.leftMouseDragged, 290, 240)
        try mouse(.leftMouseUp, 290, 240)
        try key("8", 28)
        try mouse(.leftMouseDown, 350, 210)
        try mouse(.leftMouseUp, 350, 210)
        try mouse(.leftMouseDown, 350, 210)
        try mouse(.leftMouseUp, 350, 210)
        try mouse(.leftMouseDown, 368, 210)
        try mouse(.leftMouseDragged, 400, 210)
        try mouse(.leftMouseUp, 400, 210)
        func descendants(of view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap { descendants(of: $0) }
        }
        let wells = descendants(of: canvas).compactMap { $0 as? NSColorWell }
        let fill = try XCTUnwrap(wells.first { $0.toolTip == L10n.t("Choose a custom color", zh: "自定义更多颜色") })
        fill.color = NSColor(srgbRed: 0, green: 0.5, blue: 1, alpha: 1)
        XCTAssertTrue(fill.sendAction(try XCTUnwrap(fill.action), to: fill.target))
        let outline = try XCTUnwrap(wells.first { $0.toolTip == L10n.t("Badge outline color", zh: "序号描边颜色") })
        outline.color = NSColor(srgbRed: 1, green: 1, blue: 0, alpha: 1)
        XCTAssertTrue(outline.sendAction(try XCTUnwrap(outline.action), to: outline.target))
        try key("e", 14)
        try mouse(.leftMouseDown, 200, 175)
        try mouse(.leftMouseDragged, 200, 245)
        try mouse(.leftMouseUp, 200, 245)
        try key("t", 17)
        let image = try XCTUnwrap(result)
        let items = try XCTUnwrap(EditableCapture.draft(image)).items
        XCTAssertEqual(items.map(\.tool), [.arrow, .stepNumber])
        XCTAssertEqual(items[0].color, AnnotationTool.defaultColor)
        XCTAssertEqual(items[1].color, RGBAColor(r: 0, g: 128, b: 255))
        XCTAssertEqual(items[1].stepBorderColor, RGBAColor(r: 255, g: 255, b: 0))
        XCTAssertEqual(items[0].lineWidth, 6)
        XCTAssertEqual(items[0].endPoint, CGPoint(x: 290, y: 240))
        XCTAssertGreaterThan(items[1].badgeRadius, 45)
        let pixels = try XCTUnwrap(PixelBuffer(cgImage: image))
        XCTAssertEqual(pixels.colorAt(x: 200, y: 211).g, 255)
    }

    @MainActor
    func testCaptureTextBackgroundExportsAndSelectedFrameDrags() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Requires AppKit display") }
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let source = try whiteImage(size: frame.size)
        let capture = DisplayCapture(screen: screen, displayID: 43, screenFrame: frame, scaleFactor: 1,
                                     cgImage: source, nsImage: NSImage(cgImage: source, size: frame.size),
                                     pixelBuffer: nil)
        let canvas = CaptureCanvasView(frame: frame, capture: capture, detector: WindowDetector(), mode: .standard)
        var result: CGImage?
        canvas.onComplete = { if case .pin(let image, _) = $0 { result = image } }
        defer { NSCursor.arrow.set() }

        func key(_ char: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
            canvas.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: char,
                charactersIgnoringModifiers: char, isARepeat: false, keyCode: code)))
        }
        func mouse(_ kind: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind,
                location: canvas.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            switch kind {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
        }
        func descendants(of view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap { descendants(of: $0) }
        }

        try key("a", 0, .command)
        try key("1", 18)
        try mouse(.leftMouseDown, 110, 120)
        try mouse(.leftMouseDragged, 290, 250)
        try mouse(.leftMouseUp, 290, 250)
        try mouse(.leftMouseDown, 200, 120)
        XCTAssertEqual(NSCursor.current, .openHand)
        try mouse(.leftMouseUp, 200, 120)
        try mouse(.leftMouseDown, 200, 185)
        try mouse(.leftMouseDragged, 225, 215)
        XCTAssertEqual(NSCursor.current, .closedHand)
        try mouse(.leftMouseUp, 225, 215)
        XCTAssertEqual(NSCursor.current, .openHand)

        try key("7", 26)
        try mouse(.leftMouseDown, 390, 220)
        let editor = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextView }.first)
        XCTAssertEqual(editor.backgroundColor, .clear)
        editor.string = "中文背景\nWide text"
        canvas.endTextEditing(commit: true)
        try mouse(.leftMouseDown, 410, 228)
        try mouse(.leftMouseUp, 410, 228)

        let backgroundHint = L10n.t("Choose a text background color", zh: "选择文字底色")
        let well = try XCTUnwrap(descendants(of: canvas).compactMap { $0 as? NSColorWell }
            .first { $0.toolTip == backgroundHint })
        well.color = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        XCTAssertTrue(well.sendAction(try XCTUnwrap(well.action), to: well.target))
        let clearHint = L10n.t("Transparent text background", zh: "文字底色设为透明")
        let clear = try XCTUnwrap(descendants(of: canvas).compactMap { $0 as? NSButton }
            .first { $0.toolTip == clearHint })
        XCTAssertTrue(clear.sendAction(try XCTUnwrap(clear.action), to: clear.target))
        try key("z", 6, .command)

        try key("t", 17)
        let image = try XCTUnwrap(result)
        let items = try XCTUnwrap(EditableCapture.draft(image)).items
        XCTAssertEqual(items.map(\.tool), [.rectangle, .text])
        XCTAssertEqual(items[0].startPoint, CGPoint(x: 135, y: 150))
        XCTAssertEqual(items[1].textBackgroundColor, RGBAColor(r: 0, g: 255, b: 0))
        let bounds = items[1].boundingRect
        let backgroundPixel = try XCTUnwrap(PixelBuffer(cgImage: image)).colorAt(
            x: Int(bounds.minX.rounded(.up)) + 1, y: Int(bounds.minY.rounded(.up)) + 1)
        XCTAssertEqual(backgroundPixel, RGBAColor(r: 0, g: 255, b: 0))
        let encoded = try JSONEncoder().encode(items[1])
        XCTAssertEqual(try JSONDecoder().decode(AnnotationItem.self, from: encoded), items[1])
    }

    private func whiteImage(size: CGSize) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        return try XCTUnwrap(ctx.makeImage())
    }
}
