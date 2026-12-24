import Foundation
import XCTest
import SnapPinCore

final class OCRRequestStateTests: XCTestCase {
    func testLateReflowIsRejectedEvenWithoutHistoryIDs() {
        var state = OCRRequestState()
        let a = state.beginLoad(historyItemID: nil)
        let b = state.beginLoad(historyItemID: nil)

        XCTAssertEqual(b, a + 1)
        XCTAssertFalse(state.shouldApplyReflow(for: a))
        XCTAssertTrue(state.shouldApplyReflow(for: b))
    }

    func testLateReRecognitionCannotWriteToNextImage() {
        var state = OCRRequestState()
        let a = UUID()
        let b = UUID()
        state.beginLoad(historyItemID: a)
        let captured = state.beginReRecognize()
        state.beginLoad(historyItemID: b)

        XCTAssertEqual(captured.historyItemID, a)
        XCTAssertEqual(state.historyItemID, b)
        XCTAssertFalse(state.shouldApplyReRecognize(for: captured.generation))
        XCTAssertEqual(state.beginReRecognize().historyItemID, b)
    }

    func testManualEditBlocksAutomaticReflowUntilNextLoad() {
        var state = OCRRequestState()
        let token = state.beginLoad(historyItemID: UUID())
        state.markUserEdited()

        XCTAssertTrue(state.hasUserEditedText)
        XCTAssertFalse(state.shouldApplyReflow(for: token))
        let next = state.beginLoad(historyItemID: nil)
        XCTAssertFalse(state.hasUserEditedText)
        XCTAssertNil(state.historyItemID)
        XCTAssertTrue(state.shouldApplyReflow(for: next))
    }

    func testExplicitReRecognitionCanUpdateOriginalHistoryItem() {
        var state = OCRRequestState()
        let id = UUID()
        let generation = state.beginLoad(historyItemID: id)
        state.markUserEdited()
        let captured = state.beginReRecognize()

        XCTAssertEqual(captured.generation, generation)
        XCTAssertTrue(state.shouldApplyReRecognize(for: captured.generation))
        XCTAssertEqual(captured.historyItemID, id)
    }
}
