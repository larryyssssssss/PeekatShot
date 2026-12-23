import XCTest
import SnapPinCore
@testable import SnapPin

final class CaptureReviewTests: XCTestCase {
    func testLastRegionRejectsDifferentDisplayScaleAndBounds() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let region = CGRect(x: 38, y: 55, width: 460, height: 240)
        let last = LastCaptureRegion(displayID: 7, size: display.size, scale: 2, rect: region)
        XCTAssertEqual(last.restore(displayID: 7, bounds: display, scale: 2), region)
        XCTAssertNil(last.restore(displayID: 8, bounds: display, scale: 2))
        XCTAssertNil(last.restore(displayID: 7, bounds: display, scale: 1))
        XCTAssertNil(last.restore(displayID: 7, bounds: display.insetBy(dx: 3, dy: 3), scale: 2))
    }

    func testReviewBoxesStayInSelectionAndUndoTogether() throws {
        let rect = CGRect(x: 16, y: 25, width: 400, height: 200)
        let color = RGBAColor(r: 0, g: 0, b: 0)
        let first = try XCTUnwrap(RedactionMark(category: .phone, normalized: CGRect(x: 0, y: 0, width: 0.5, height: 0.1), selection: rect, color: color))
        let next = try XCTUnwrap(RedactionMark(category: .custom, normalized: CGRect(x: 0.8, y: 0.9, width: 0.21, height: 0.12), selection: rect, color: color))
        XCTAssertEqual(first.annotation.boundingRect, CGRect(x: 16, y: 25, width: 202, height: 21))
        XCTAssertTrue(rect.contains(next.annotation.boundingRect))
        XCTAssertNil(RedactionMark(category: .personName, normalized: CGRect(x: 1.1, y: 0, width: 1, height: 1), selection: rect, color: color))
        let doc = AnnotationDocument()
        let prior = AnnotationItem(tool: .arrow, color: color)
        doc.add(prior)
        doc.addBatch([first.annotation, next.annotation])
        XCTAssertEqual(doc.items.count, 3)
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.items, [prior])
        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.items.count, 3)
    }
}
