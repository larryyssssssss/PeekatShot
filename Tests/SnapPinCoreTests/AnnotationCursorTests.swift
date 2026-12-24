import AppKit
import XCTest
import SnapPinCore
@testable import SnapPin

final class AnnotationCursorTests: XCTestCase {
    @MainActor
    func testSystemCursors() async {
        for tool in [AnnotationTool.rectangle, .ellipse, .arrow, .mosaic, .spotlight, .ruler] {
            XCTAssertTrue(AnnotationCursorProvider.cursor(for: tool, lineWidth: 5) === NSCursor.crosshair)
        }
        XCTAssertTrue(AnnotationCursorProvider.cursor(for: .text, lineWidth: 5) === NSCursor.iBeam)
        XCTAssertTrue(AnnotationCursorProvider.cursor(for: .select, lineWidth: 5) === NSCursor.arrow)
        XCTAssertTrue(AnnotationCursorProvider.cursor(for: .select, lineWidth: 5,
                                                       selectionCursor: .openHand) === NSCursor.openHand)
    }

    @MainActor
    func testCircleSizesAndHotSpots() async {
        for tool in [AnnotationTool.pen, .highlighter, .eraser, .stepNumber] {
            for width in tool.widths + [1, 13, 100] {
                let diameter = width * (tool == .stepNumber ? 2 : 1)
                let side = min(64, max(8, diameter.rounded()))
                let cursor = AnnotationCursorProvider.cursor(for: tool, lineWidth: width)
                XCTAssertFalse(cursor === NSCursor.crosshair)
                XCTAssertEqual(cursor.image.size, CGSize(width: side, height: side))
                XCTAssertEqual(cursor.hotSpot, CGPoint(x: side / 2, y: side / 2))
                XCTAssertTrue(cursor === AnnotationCursorProvider.brushCircleCursor(
                    diameter: diameter, showCenterDot: tool == .stepNumber || diameter < 8))
                for scale: CGFloat in [0.5, 1.75, 3] {
                    XCTAssertTrue(cursor === AnnotationCursorProvider.cursor(
                        for: tool, lineWidth: width * scale, viewScale: scale))
                }
            }
        }
    }

    @MainActor
    func testCacheSeparatesDotAndRoundsDiameter() async {
        let circle = AnnotationCursorProvider.brushCircleCursor(diameter: 12, showCenterDot: false)
        XCTAssertTrue(circle === AnnotationCursorProvider.brushCircleCursor(diameter: 12.4, showCenterDot: false))
        XCTAssertFalse(circle === AnnotationCursorProvider.brushCircleCursor(diameter: 12, showCenterDot: true))
    }
}
