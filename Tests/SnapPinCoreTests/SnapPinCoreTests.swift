import XCTest
import CoreGraphics
@testable import SnapPinCore

final class SnapPinCoreTests: XCTestCase {
    func testSingleDisplayCoordinateRoundTrip() {
        let primaryFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let quartzRect = CGRect(x: 100, y: 120, width: 400, height: 300)

        let local = CoordinateConverter.quartzToViewLocal(
            quartzRect: quartzRect,
            screenAppKitFrame: primaryFrame,
            primaryScreenHeight: 900
        )
        XCTAssertEqual(local, CGRect(x: 100, y: 120, width: 400, height: 300))

        let backQuartz = CoordinateConverter.viewLocalToQuartz(
            localPoint: local.origin,
            screenAppKitFrame: primaryFrame,
            primaryScreenHeight: 900
        )
        XCTAssertEqual(backQuartz, quartzRect.origin)

        let appKitGlobal = CoordinateConverter.viewLocalToAppKitGlobal(
            localRect: local,
            screenAppKitFrame: primaryFrame
        )
        // AppKit origin Y = 900 - (120 + 300) = 480
        XCTAssertEqual(appKitGlobal, CGRect(x: 100, y: 480, width: 400, height: 300))
    }

    func testSecondaryDisplayAbovePrimaryCoordinates() {
        // 主屏 1440×900，副屏位于主屏正上方 1920×1080（AppKit frame y=900..1980）
        let secondaryAppKitFrame = CGRect(x: 0, y: 900, width: 1920, height: 1080)
        // 在 Quartz 坐标中，该副屏顶部为 y = 900 - 1980 = -1080
        let quartzWin = CGRect(x: 200, y: -980, width: 500, height: 300)

        let local = CoordinateConverter.quartzToViewLocal(
            quartzRect: quartzWin,
            screenAppKitFrame: secondaryAppKitFrame,
            primaryScreenHeight: 900
        )
        XCTAssertEqual(local, CGRect(x: 200, y: 100, width: 500, height: 300))

        let globalAppKit = CoordinateConverter.viewLocalToAppKitGlobal(
            localRect: local,
            screenAppKitFrame: secondaryAppKitFrame
        )
        // AppKit 全局：maxY = 1980，local.maxY = 400 => globalY = 1580
        XCTAssertEqual(globalAppKit, CGRect(x: 200, y: 1580, width: 500, height: 300))
    }

    func testPixelCropClamping() {
        let pixelRect = CoordinateConverter.viewLocalToImagePixelRect(
            localRect: CGRect(x: 10, y: 20, width: 100, height: 80),
            scaleFactor: 2.0,
            imagePixelWidth: 180,
            imagePixelHeight: 160
        )
        XCTAssertEqual(pixelRect, CGRect(x: 20, y: 40, width: 160, height: 120))
    }

    func testColorFormattingAndParsing() {
        let color = RGBAColor(r: 58, g: 122, b: 254)
        XCTAssertEqual(color.hexString, "#3A7AFE")
        XCTAssertEqual(color.rgbString, "rgb(58, 122, 254)")
        XCTAssertEqual(RGBAColor.parse(from: "#3a7afe"), color)
        XCTAssertEqual(RGBAColor.parse(from: "rgb(58, 122, 254)"), color)
        XCTAssertEqual(RGBAColor.parse(from: "#f0a"), RGBAColor(r: 255, g: 0, b: 170))
        XCTAssertNil(RGBAColor.parse(from: "hello world"))
    }

    func testPixelBufferSamplingAndCompositeExport() throws {
        // 构造 20×20 纯红色测试图
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 20, height: 20,
            bitsPerComponent: 8, bytesPerRow: 80,
            space: cs, bitmapInfo: bitmapInfo
        ))
        ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.8, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let img = try XCTUnwrap(ctx.makeImage())

        let buffer = try XCTUnwrap(PixelBuffer(cgImage: img))
        let sampled = buffer.colorAt(x: 10, y: 10)
        XCTAssertTrue(abs(Int(sampled.r) - 51) <= 2)
        XCTAssertTrue(abs(Int(sampled.g) - 153) <= 2)
        XCTAssertTrue(abs(Int(sampled.b) - 204) <= 2)

        let doc = AnnotationDocument()
        XCTAssertEqual(doc.nextStepNumber, 1)
        doc.add(AnnotationItem(tool: .stepNumber, color: RGBAColor(r: 255, g: 0, b: 0), startPoint: CGPoint(x: 5, y: 5), stepNumber: 1))
        XCTAssertEqual(doc.nextStepNumber, 2)
        doc.undo()
        XCTAssertEqual(doc.nextStepNumber, 1)
        XCTAssertTrue(doc.canRedo)
        doc.redo()
        XCTAssertEqual(doc.nextStepNumber, 2)

        let exported = AnnotationRenderer.exportCompositeImage(
            sourceImage: img,
            cropLocalRect: CGRect(x: 0, y: 0, width: 10, height: 10),
            scaleFactor: 2.0,
            items: doc.items
        )
        XCTAssertEqual(exported?.width, 20)
        XCTAssertEqual(exported?.height, 20)
    }

    func testHotKeyModelsAndDefaultCapture() {
        let suiteName = "com.snappin.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.hotKeys, [.capture: .defaultCapture])
        XCTAssertEqual(settings.hotKeys[.capture]?.displayString, "⌃⇧4")
        defaults.set(true, forKey: AppSettings.onboardingCompletionKey)
        XCTAssertEqual(AppSettings(defaults: defaults).hotKeys, [.capture: .defaultCapture])

        let cmdShiftA = KeyCombo(keyCode: 0, carbonModifiers: KeyCombo.cmdMask | KeyCombo.shiftMask)
        XCTAssertTrue(cmdShiftA.isValidGlobalShortcut)
        XCTAssertEqual(cmdShiftA.displayString, "⇧⌘A")

        let f1 = KeyCombo(keyCode: 122, carbonModifiers: 0)
        XCTAssertTrue(f1.isValidGlobalShortcut)
        XCTAssertEqual(f1.displayString, "F1")

        let bareA = KeyCombo(keyCode: 0, carbonModifiers: 0)
        XCTAssertFalse(bareA.isValidGlobalShortcut)

        settings.setHotKey(cmdShiftA, for: .capture)
        XCTAssertEqual(settings.hotKeys[.capture], cmdShiftA)

        // 同一键位绑到另一动作时自动解除冲突
        settings.setHotKey(cmdShiftA, for: .pinClipboard)
        XCTAssertNil(settings.hotKeys[.capture])
        XCTAssertEqual(settings.hotKeys[.pinClipboard], cmdShiftA)
        XCTAssertEqual(AppSettings(defaults: defaults).hotKeys, [.pinClipboard: cmdShiftA])

        settings.setHotKey(nil, for: .pinClipboard)
        XCTAssertTrue(AppSettings(defaults: defaults).hotKeys.isEmpty)
    }

    func testCaptureDefaultDoesNotChangeExistingUnboundInstall() {
        let suiteName = "com.snappin.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(AppLanguage.system.rawValue, forKey: L10n.languageKey)
        XCTAssertTrue(AppSettings(defaults: defaults).hotKeys.isEmpty)
        defaults.removeObject(forKey: L10n.languageKey)
        defaults.set(true, forKey: AppSettings.onboardingCompletionKey)
        XCTAssertTrue(AppSettings(defaults: defaults).hotKeys.isEmpty)
    }

    func testBeautifyRendererAndSpotlightRuler() throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 200, height: 120,
            bitsPerComponent: 8, bytesPerRow: 800,
            space: cs, bitmapInfo: bitmapInfo
        ))
        ctx.setFillColor(CGColor(srgbRed: 0.15, green: 0.35, blue: 0.75, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 120))
        let src = try XCTUnwrap(ctx.makeImage())

        let beautified = try XCTUnwrap(BeautifyRenderer.render(
            source: src,
            options: BeautifyOptions(preset: .aurora, padding: 40, cornerRadius: 16, shadowRadius: 20, showWindowChrome: true, aspectRatio: .ratio16x9)
        ))
        XCTAssertGreaterThan(beautified.width, src.width)
        XCTAssertGreaterThan(beautified.height, src.height)

        let items = [
            AnnotationItem(tool: .spotlight, color: RGBAColor(r: 255, g: 255, b: 255), startPoint: CGPoint(x: 20, y: 20), endPoint: CGPoint(x: 90, y: 80)),
            AnnotationItem(tool: .ruler, color: RGBAColor(r: 10, g: 132, b: 255), startPoint: CGPoint(x: 10, y: 10), endPoint: CGPoint(x: 110, y: 10))
        ]
        let composed = AnnotationRenderer.exportCompositeImage(
            sourceImage: src,
            cropLocalRect: CGRect(x: 0, y: 0, width: 200, height: 120),
            scaleFactor: 1.0,
            items: items
        )
        XCTAssertEqual(composed?.width, 200)
        XCTAssertEqual(composed?.height, 120)
    }

    func testImageStitcherVerticalOverlap() throws {
        // 构造一张 120×300 的多色条纹长图，切片为 [0..200] 和 [80..280]（向下滚动 80px）
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 120, height: 300,
            bitsPerComponent: 8, bytesPerRow: 480,
            space: cs, bitmapInfo: bitmapInfo
        ))
        for band in 0..<30 {
            let r = CGFloat((band * 37) % 255) / 255.0
            let g = CGFloat((band * 73) % 255) / 255.0
            let b = CGFloat((band * 113) % 255) / 255.0
            ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1.0))
            ctx.fill(CGRect(x: 0, y: CGFloat(band * 10), width: 120, height: 10))
        }
        let full = try XCTUnwrap(ctx.makeImage())
        let frame1 = try XCTUnwrap(full.cropping(to: CGRect(x: 0, y: 0, width: 120, height: 200)))
        let frame2 = try XCTUnwrap(full.cropping(to: CGRect(x: 0, y: 80, width: 120, height: 200)))

        let stitched = try XCTUnwrap(ImageStitcher.appendVertically(base: frame1, nextFrame: frame2))
        // 期望拼接后总高度精准为 280px（±2px 容差）
        XCTAssertTrue(abs(stitched.image.height - 280) <= 2, "Expected ~280, got \(stitched.image.height)")
        XCTAssertTrue(abs(stitched.addedPixels - 80) <= 2)

        // 相同帧再次拼接应返回 nil（不重复增长）
        XCTAssertNil(ImageStitcher.appendVertically(base: stitched.image, nextFrame: frame2))
    }

    func testSensitiveTextDetectorAndTableExtractor() {
        let sample = "联系人：13812345678，邮箱 test@example.com，IP 192.168.1.25，Key sk-abcdef1234567890abcd"
        let matches = SensitiveTextDetector.detectMatches(in: sample)
        let categories = Set(matches.map(\.category))
        XCTAssertTrue(categories.contains(.phone))
        XCTAssertTrue(categories.contains(.email))
        XCTAssertTrue(categories.contains(.ipv4))
        XCTAssertTrue(categories.contains(.apiKey))
        XCTAssertFalse(SensitiveTextDetector.containsSensitiveInfo("这是一段完全普通的中文说明文字"))

        let boxes = [
            OCRTextBox(text: "姓名", normalizedRect: CGRect(x: 0.05, y: 0.10, width: 0.2, height: 0.06)),
            OCRTextBox(text: "城市", normalizedRect: CGRect(x: 0.40, y: 0.10, width: 0.2, height: 0.06)),
            OCRTextBox(text: "分数", normalizedRect: CGRect(x: 0.75, y: 0.10, width: 0.15, height: 0.06)),
            OCRTextBox(text: "张三", normalizedRect: CGRect(x: 0.05, y: 0.25, width: 0.2, height: 0.06)),
            OCRTextBox(text: "上海", normalizedRect: CGRect(x: 0.40, y: 0.25, width: 0.2, height: 0.06)),
            OCRTextBox(text: "98", normalizedRect: CGRect(x: 0.75, y: 0.25, width: 0.1, height: 0.06))
        ]
        let table = TableExtractor.extract(from: boxes)
        XCTAssertEqual(table.rowCount, 2)
        XCTAssertEqual(table.columnCount, 3)
        XCTAssertEqual(table.rows[0], ["姓名", "城市", "分数"])
        XCTAssertEqual(table.rows[1], ["张三", "上海", "98"])
        XCTAssertTrue(table.markdown.contains("| 姓名 | 城市 | 分数 |"))
        XCTAssertEqual(table.tsv, "姓名\t城市\t分数\n张三\t上海\t98")
    }

    func testAnnotationHitTestMoveEditDeleteAndUndo() throws {
        let doc = AnnotationDocument()
        let arrow = AnnotationItem(
            tool: .arrow,
            color: RGBAColor(r: 255, g: 0, b: 0),
            lineWidth: 4,
            startPoint: CGPoint(x: 10, y: 10),
            endPoint: CGPoint(x: 110, y: 10)
        )
        let textItem = AnnotationItem(
            tool: .text,
            color: RGBAColor(r: 255, g: 255, b: 255),
            startPoint: CGPoint(x: 20, y: 60),
            text: "旧文案",
            fontSize: 18
        )
        doc.add(arrow)
        doc.add(textItem)

        // 命中箭头中点
        XCTAssertEqual(doc.hitTestTopmost(at: CGPoint(x: 60, y: 11)), arrow.id)
        // 拖拽平移箭头
        doc.beginMutatingItem()
        doc.translateItem(id: arrow.id, dx: 20, dy: 30)
        XCTAssertEqual(doc.item(withID: arrow.id)?.startPoint, CGPoint(x: 30, y: 40))

        // 修改文字并撤销验证
        doc.updateText(id: textItem.id, text: "新文案")
        XCTAssertEqual(doc.item(withID: textItem.id)?.text, "新文案")
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.item(withID: textItem.id)?.text, "旧文案")

        // 单删箭头并撤销恢复
        XCTAssertTrue(doc.remove(id: arrow.id))
        XCTAssertNil(doc.item(withID: arrow.id))
        XCTAssertTrue(doc.undo())
        XCTAssertNotNil(doc.item(withID: arrow.id))
    }

    func testStrokeSmartSnapperFullVsPartialAndCurve() {
        let lineRect = CGRect(x: 100, y: 200, width: 400, height: 22)

        // 1. 歪斜覆盖整行 (> 72%) 的荧光笔 → 自动对齐整行起止，覆盖字的下方 3/4
        let fullWobbly = AnnotationItem(
            tool: .highlighter,
            color: RGBAColor(r: 255, g: 204, b: 0),
            lineWidth: 3.5,
            points: [
                CGPoint(x: 112, y: 207),
                CGPoint(x: 240, y: 215),
                CGPoint(x: 360, y: 210),
                CGPoint(x: 486, y: 216)
            ]
        )
        let fullRes = StrokeSmartSnapper.snapIfAppropriate(fullWobbly, textLineRects: [lineRect])
        XCTAssertTrue(fullRes.didSnapToTextLine)
        XCTAssertEqual(fullRes.item.points.count, 2)
        XCTAssertEqual(fullRes.item.startPoint.x, 100, accuracy: 0.5)
        XCTAssertEqual(fullRes.item.endPoint.x, 500, accuracy: 0.5)
        XCTAssertEqual(fullRes.item.horizontalMarker, CGRect(x: 100, y: 205.5, width: 400, height: 16.5))

        // 2. 只标前半句 (< 72%) 的荧光笔 → 同样覆盖下方 3/4，保留局部起止 X
        let partialWobbly = AnnotationItem(
            tool: .highlighter,
            color: RGBAColor(r: 255, g: 204, b: 0),
            lineWidth: 3.5,
            points: [
                CGPoint(x: 140, y: 208),
                CGPoint(x: 210, y: 214),
                CGPoint(x: 280, y: 211)
            ]
        )
        let partialRes = StrokeSmartSnapper.snapIfAppropriate(partialWobbly, textLineRects: [lineRect])
        XCTAssertTrue(partialRes.didSnapToTextLine)
        XCTAssertEqual(partialRes.item.startPoint.x, 140, accuracy: 0.5)
        XCTAssertEqual(partialRes.item.endPoint.x, 280, accuracy: 0.5)
        XCTAssertEqual(partialRes.item.horizontalMarker, CGRect(x: 140, y: 205.5, width: 140, height: 16.5))

        // 3. 明显曲线/圆弧 → 绝不误拉直
        let curve = AnnotationItem(
            tool: .pen,
            color: RGBAColor(r: 255, g: 0, b: 0),
            lineWidth: 3.5,
            points: [
                CGPoint(x: 100, y: 200),
                CGPoint(x: 150, y: 140),
                CGPoint(x: 200, y: 200),
                CGPoint(x: 150, y: 260),
                CGPoint(x: 105, y: 205)
            ]
        )
        let curveRes = StrokeSmartSnapper.snapIfAppropriate(curve, textLineRects: [lineRect])
        XCTAssertFalse(curveRes.didStraighten)
        XCTAssertEqual(curveRes.item.points.count, 5)
    }

    func testOCRTextReflowSoftWrapVsParagraphBreak() {
        // 模拟两行英文视觉折行（含连字符断词）+ 明显段落间距后的第三行新段落
        let boxes = [
            OCRTextBox(text: "This is a long sentence that wraps with trans-", normalizedRect: CGRect(x: 0.05, y: 0.10, width: 0.88, height: 0.05)),
            OCRTextBox(text: "lation seamlessly across lines.", normalizedRect: CGRect(x: 0.05, y: 0.16, width: 0.55, height: 0.05)),
            OCRTextBox(text: "1. Second paragraph item", normalizedRect: CGRect(x: 0.05, y: 0.30, width: 0.60, height: 0.05))
        ]
        let res = OCRTextReflow.reflow(boxes)
        XCTAssertEqual(res.paragraphCount, 2)
        XCTAssertEqual(
            res.text,
            "This is a long sentence that wraps with translation seamlessly across lines.\n1. Second paragraph item"
        )

        // 模拟中文软换行合并（无多余空格）
        let zhBoxes = [
            OCRTextBox(text: "这是一段因为图片宽度限制而被", normalizedRect: CGRect(x: 0.05, y: 0.10, width: 0.88, height: 0.06)),
            OCRTextBox(text: "迫折行的完整中文句子。", normalizedRect: CGRect(x: 0.05, y: 0.17, width: 0.60, height: 0.06))
        ]
        let zhRes = OCRTextReflow.reflow(zhBoxes)
        XCTAssertEqual(zhRes.paragraphCount, 1)
        XCTAssertEqual(zhRes.text, "这是一段因为图片宽度限制而被迫折行的完整中文句子。")
    }

    func testMultiBoxHighlighterSnapAndSameColorMerge() {
        // 模拟同一行被 OCR 拆成 3 个独立词框："1234" [50..130], "567" [145..215], "890" [230..300]
        let rowBoxes = [
            CGRect(x: 50, y: 100, width: 80, height: 22),
            CGRect(x: 145, y: 100, width: 70, height: 22),
            CGRect(x: 230, y: 100, width: 70, height: 22)
        ]

        // 用户手动划过 "1234 567"（54 -> 210）
        let stroke = AnnotationItem(
            tool: .highlighter,
            color: RGBAColor(r: 255, g: 220, b: 0),
            lineWidth: 4,
            startPoint: CGPoint(x: 54, y: 112),
            endPoint: CGPoint(x: 210, y: 110),
            points: [CGPoint(x: 54, y: 112), CGPoint(x: 130, y: 111), CGPoint(x: 210, y: 110)]
        )
        let snapped = StrokeSmartSnapper.snapIfAppropriate(stroke, textLineRects: rowBoxes)
        XCTAssertTrue(snapped.didSnapToTextLine)
        // 精准覆盖 1234 + 567（50..215），绝不缩成 1234（130）也不越界到 890（300）
        XCTAssertEqual(snapped.item.startPoint.x, 50, accuracy: 2.0)
        XCTAssertEqual(snapped.item.endPoint.x, 215, accuracy: 2.0)

        // 同色二次延伸标记（180..295）应自动合并为单条（50..295），防止叠黑
        let doc = AnnotationDocument()
        doc.addOrMergeSameColorHighlighter(snapped.item)
        var secondSameColor = AnnotationItem(
            tool: .highlighter,
            color: RGBAColor(r: 255, g: 220, b: 0),
            lineWidth: 4,
            startPoint: CGPoint(x: 180, y: 111),
            endPoint: CGPoint(x: 295, y: 111),
            points: [CGPoint(x: 180, y: 111), CGPoint(x: 295, y: 111)]
        )
        secondSameColor.isTextHighlight = true
        secondSameColor.setHorizontalMarker(CGRect(x: 180, y: 105.5, width: 115, height: 16.5))
        doc.addOrMergeSameColorHighlighter(secondSameColor)
        XCTAssertEqual(doc.items.count, 1)
        XCTAssertEqual(doc.items[0].startPoint.x, 50, accuracy: 2.0)
        XCTAssertEqual(doc.items[0].endPoint.x, 295, accuracy: 2.0)

        // 换不同颜色（红色）则正常叠加为第 2 条
        let diffColor = AnnotationItem(
            tool: .highlighter,
            color: RGBAColor(r: 255, g: 59, b: 48),
            lineWidth: 4,
            startPoint: CGPoint(x: 100, y: 111),
            endPoint: CGPoint(x: 200, y: 111),
            points: [CGPoint(x: 100, y: 111), CGPoint(x: 200, y: 111)]
        )
        doc.addOrMergeSameColorHighlighter(diffColor)
        XCTAssertEqual(doc.items.count, 2)
    }

    func testBeautifyWatermarkTextAndImageRendering() {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
              let src = { () -> CGImage? in
                  ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.12, blue: 0.16, alpha: 1))
                  ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 120))
                  return ctx.makeImage()
              }()
        else {
            XCTFail("Failed to create source image")
            return
        }

        var opts = BeautifyOptions(preset: .slateDark, frameStyle: .glassBorder, padding: 36, cornerRadius: 14, shadowRadius: 24)
        opts.watermark = WatermarkOptions(mode: .text, layout: .tiled, text: "@SnapPin", fontSize: 16, opacity: 0.4)
        let tiledOut = BeautifyRenderer.render(source: src, options: opts)
        XCTAssertNotNil(tiledOut)
        XCTAssertGreaterThan(tiledOut?.width ?? 0, 200)

        opts.watermark = WatermarkOptions(mode: .image, layout: .bottomRight, opacity: 0.6, imageScale: 0.2)
        let imgOut = BeautifyRenderer.render(source: src, options: opts, watermarkImage: src)
        XCTAssertNotNil(imgOut)
    }

    func testSensitiveChinesePhoneNameAddressAndAQKey() {
        let sample = "13900001234  张先生 你好  地址是：北京市海淀区中关村大街1号"
        let hits = SensitiveTextDetector.detectMatches(in: sample)
        let categories = Set(hits.map(\.category))
        XCTAssertTrue(categories.contains(.phone))
        XCTAssertTrue(categories.contains(.personName))
        XCTAssertTrue(categories.contains(.address))

        let matchedStrings = hits.map { String(sample[$0.range]) }
        XCTAssertTrue(matchedStrings.contains("13900001234"))
        XCTAssertTrue(matchedStrings.contains("张先生"))
        XCTAssertTrue(matchedStrings.contains("北京市海淀区中关村大街1号"))

        // 验证 AI Base URL、API Key、密码、网址与自定义词按开关过滤
        let configSample = "BaseURL: https://open.bigmodel.cn/api/paas/v4  密码：MySecret123  官网 https://example.com  内部代号ProjectX"
        let customHits = SensitiveTextDetector.detectMatches(
            in: configSample,
            enabledCategories: [.baseURL, .password, .websiteURL, .custom],
            customKeywords: ["ProjectX"]
        )
        let customCats = Set(customHits.map(\.category))
        XCTAssertTrue(customCats.contains(.baseURL))
        XCTAssertTrue(customCats.contains(.password))
        XCTAssertTrue(customCats.contains(.websiteURL))
        XCTAssertTrue(customCats.contains(.custom))
    }
}
