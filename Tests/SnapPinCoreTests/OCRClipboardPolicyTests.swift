import XCTest
import SnapPinCore

final class OCRClipboardPolicyTests: XCTestCase {
    private let policy = OCRClipboardPolicy(initialChangeCount: 12)

    func testCopiesOriginalFormatting() {
        let text = "  第一行\n第二行  "
        var writes: [String] = []
        let outcome = policy.copy(text, autoCopyEnabled: true, currentChangeCount: 12) {
            writes.append($0)
            return true
        }
        XCTAssertEqual(outcome, .copied)
        XCTAssertEqual(writes, [text])
    }

    func testChangedClipboardBlocksAutomaticAndForcedCopies() {
        for force in [false, true] {
            let outcome = policy.copy("text", autoCopyEnabled: true, forceCopy: force, currentChangeCount: 13) { _ in
                XCTFail("Must preserve newer content")
                return false
            }
            XCTAssertEqual(outcome, .skippedPasteboardChanged)
        }
    }

    func testDisabledAutoCopy() {
        let outcome = policy.copy("text", autoCopyEnabled: false, currentChangeCount: 12) { _ in
            XCTFail("Automatic copy is disabled")
            return false
        }
        XCTAssertEqual(outcome, .skippedDisabled)
    }

    func testForceCopyOverridesDisabledSetting() {
        var written: String?
        let outcome = policy.copy("text", autoCopyEnabled: false, forceCopy: true, currentChangeCount: 12) {
            written = $0
            return true
        }
        XCTAssertEqual(outcome, .copied)
        XCTAssertEqual(written, "text")
    }

    func testEmptyAndWhitespaceNeverWrite() {
        for text in ["", "  ", "\t\r\n　"] {
            for force in [false, true] {
                let outcome = policy.copy(text, autoCopyEnabled: true, forceCopy: force, currentChangeCount: 12) { _ in
                    XCTFail("Empty results must leave the clipboard untouched")
                    return false
                }
                XCTAssertEqual(outcome, .skippedEmpty)
            }
        }
    }

    func testFailedWriteDoesNotReportSuccess() {
        let outcome = policy.copy("text", autoCopyEnabled: true, currentChangeCount: 12) { _ in false }
        XCTAssertEqual(outcome, .writeFailed)
    }
}
