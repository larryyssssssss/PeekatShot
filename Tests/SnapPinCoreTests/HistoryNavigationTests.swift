import XCTest
@testable import SnapPin

final class HistoryNavigationTests: XCTestCase {
    private let first = HistoryItem(id: UUID(), createdAt: Date(), pixelWidth: 640, pixelHeight: 480,
                                    imageFileName: "first.png", source: .screenshot, ocrText: "Hello World")
    private let second = HistoryItem(id: UUID(), createdAt: Date(), pixelWidth: 1920, pixelHeight: 1080,
                                     imageFileName: "second.png", source: .ocr, ocrText: nil)

    func testRecentSearchMatchesTextTypeAndDimensions() {
        let items = [first, second]
        XCTAssertEqual(RecentSelection(query: "  wOrLD ").matches(items), [first])
        XCTAssertEqual(RecentSelection(query: first.source.badgeTitle).matches(items), [first])
        for query in ["oCr", "1920x1080", "1920X1080", "1920×1080"] {
            XCTAssertEqual(RecentSelection(query: query).matches(items), [second], query)
        }
        XCTAssertEqual(RecentSelection(query: "  ").matches(items), items)
        XCTAssertTrue(RecentSelection(query: "1080x1920").matches(items).isEmpty)
    }

    func testNavigationReplacesFilterAndMultiSelectionEvenForRepeatedTarget() {
        let navigation = HistoryNavigation()
        let items = [first, second]
        for _ in 0..<2 {
            var query = "Hello"
            var selection: Set<UUID> = [first.id, second.id]
            navigation.select(second.id, in: items)
            XCTAssertEqual(navigation.applyPendingSelection(searchText: &query, selectedIDs: &selection), second.id)
            XCTAssertEqual(query, "")
            XCTAssertEqual(selection, [second.id])
            XCTAssertNil(navigation.targetID)
        }
    }

    func testMissingTargetLeavesDefaultOrExistingSelectionAlone() {
        let navigation = HistoryNavigation()
        var query = "Hello"
        var selection: Set<UUID> = [first.id]
        navigation.select(nil, in: [first])
        navigation.select(second.id, in: [first])
        XCTAssertNil(navigation.applyPendingSelection(searchText: &query, selectedIDs: &selection))
        XCTAssertEqual(query, "Hello")
        XCTAssertEqual(selection, [first.id])

        selection.removeAll()
        navigation.select(first.id, in: [])
        XCTAssertNil(navigation.applyPendingSelection(searchText: &query, selectedIDs: &selection))
        XCTAssertTrue(selection.isEmpty)
    }
}
